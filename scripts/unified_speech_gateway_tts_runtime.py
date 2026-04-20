from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile
import wave
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Optional

from scripts._assistant_repo_bootstrap import ensure_sibling_hermes_agent_on_path

ensure_sibling_hermes_agent_on_path()

from hermes_constants import get_hermes_home
from scripts.unified_speech_gateway_tts import (
    PlaceholderSpeechGatewayTTSProvider,
    SpeechGatewayTTSChunk,
    SpeechGatewayTTSResult,
    normalize_tts_text,
)

DEFAULT_TTS_PROVIDER = "argmax_cli"
DEFAULT_TTS_OUTPUT_FORMAT = "wav"
DEFAULT_TTS_MODEL = "0.6b"
DEFAULT_TTS_SPEAKER = "aiden"
DEFAULT_TTS_LANGUAGE = "english"
DEFAULT_TTS_REQUEST_TIMEOUT_MS = 90_000
DEFAULT_TTS_BOOTSTRAP_SCRIPT = "scripts/bootstrap_argmax_local_tts_macos.sh"

SUPPORTED_TTS_PROVIDERS: dict[str, dict[str, Any]] = {
    "skeleton": {
        "label": "Placeholder fallback",
        "transport": "none",
        "description": "Use the current placeholder WAV generator without calling a local runtime.",
    },
    "argmax_cli": {
        "label": "Argmax CLI local runtime",
        "transport": "local_cli",
        "description": "Invoke the local argmax-cli tts command to synthesize WAV audio on macOS.",
    },
}

PUBLIC_TTS_CONFIG_KEYS = {
    "tts_provider",
    "tts_enabled",
    "tts_cli_path",
    "tts_request_timeout_ms",
    "tts_output_format",
    "tts_model",
    "tts_default_speaker",
    "tts_default_language",
    "tts_instruction",
    "tts_temperature",
    "tts_top_k",
    "tts_max_new_tokens",
    "tts_concurrent_worker_count",
    "tts_target_chunk_size",
    "tts_min_chunk_size",
    "tts_models_path",
    "tts_model_repo",
    "tts_endpoint",
    "tts_voice_map",
    "tts_runtime_bootstrap_script",
}

_FALSEY = {"", "0", "false", "no", "off"}
_SUPPORTED_OUTPUT_FORMATS = {"wav", "m4a"}


@dataclass(frozen=True, slots=True)
class TTSVoicePreset:
    speaker: Optional[str] = None
    language: Optional[str] = None
    model: Optional[str] = None
    instruction: Optional[str] = None

    def public_payload(self) -> dict[str, Optional[str]]:
        return {
            "speaker": self.speaker,
            "language": self.language,
            "model": self.model,
            "instruction": self.instruction,
        }


@dataclass(frozen=True, slots=True)
class ResolvedTTSVoiceSettings:
    voice_profile: str
    speaker: str
    language: str
    model: str
    instruction: Optional[str]


@dataclass(frozen=True, slots=True)
class TTSProviderConfig:
    provider: str
    enabled: bool
    cli_path: Optional[str]
    request_timeout_ms: int
    output_format: str
    model: str
    speaker: str
    language: str
    instruction: Optional[str]
    temperature: Optional[float]
    top_k: Optional[int]
    max_new_tokens: Optional[int]
    concurrent_worker_count: Optional[int]
    target_chunk_size: Optional[int]
    min_chunk_size: Optional[int]
    models_path: Optional[str]
    model_repo: Optional[str]
    hf_token: Optional[str]
    endpoint: Optional[str]
    bootstrap_script: str
    voice_map: dict[str, TTSVoicePreset]

    @property
    def runtime_enabled(self) -> bool:
        return self.enabled and self.provider != "skeleton"

    @property
    def transport(self) -> str:
        provider_meta = SUPPORTED_TTS_PROVIDERS.get(self.provider, SUPPORTED_TTS_PROVIDERS["argmax_cli"])
        return str(provider_meta.get("transport") or "local_cli")

    @property
    def resolved_cli_path(self) -> Optional[str]:
        return resolve_argmax_cli_path(self.cli_path)

    @property
    def cli_available(self) -> bool:
        return bool(self.resolved_cli_path)

    def resolve_voice_settings(self, voice_profile: str = "default") -> ResolvedTTSVoiceSettings:
        normalized_profile = normalize_voice_profile_name(voice_profile)
        preset = self.voice_map.get(normalized_profile) or TTSVoicePreset()
        model = normalize_model_name(preset.model or self.model)
        instruction = normalize_optional_text(preset.instruction or self.instruction)
        return ResolvedTTSVoiceSettings(
            voice_profile=normalized_profile,
            speaker=normalize_optional_text(preset.speaker, default=self.speaker) or DEFAULT_TTS_SPEAKER,
            language=normalize_optional_text(preset.language, default=self.language) or DEFAULT_TTS_LANGUAGE,
            model=model,
            instruction=instruction,
        )

    def public_payload(self) -> dict[str, Any]:
        return {
            "provider": self.provider,
            "enabled": self.enabled,
            "transport": self.transport,
            "cli_path": self.cli_path,
            "resolved_cli_path": self.resolved_cli_path,
            "cli_available": self.cli_available,
            "request_timeout_ms": self.request_timeout_ms,
            "output_format": self.output_format,
            "model": self.model,
            "speaker": self.speaker,
            "language": self.language,
            "instruction": self.instruction,
            "temperature": self.temperature,
            "top_k": self.top_k,
            "max_new_tokens": self.max_new_tokens,
            "concurrent_worker_count": self.concurrent_worker_count,
            "target_chunk_size": self.target_chunk_size,
            "min_chunk_size": self.min_chunk_size,
            "models_path": self.models_path,
            "model_repo": self.model_repo,
            "endpoint": self.endpoint,
            "bootstrap_script": self.bootstrap_script,
            "voice_map": {name: preset.public_payload() for name, preset in sorted(self.voice_map.items())},
        }


class TTSProviderError(RuntimeError):
    """Raised when the configured local TTS runtime cannot satisfy a request."""


class ArgmaxCLITTSProvider:
    def __init__(self, config: TTSProviderConfig) -> None:
        self.config = config

    def build_command(
        self,
        text: str,
        *,
        output_path: Path,
        voice_profile: str = "default",
    ) -> list[str]:
        return build_argmax_tts_command(
            self.config,
            text=text,
            output_path=output_path,
            voice_profile=voice_profile,
        )

    def synthesize(
        self,
        text: str,
        *,
        voice_profile: str = "default",
    ) -> SpeechGatewayTTSResult:
        if not self.config.runtime_enabled:
            raise TTSProviderError("Configured TTS runtime is disabled")
        if self.config.transport != "local_cli":
            raise TTSProviderError(f"Unsupported TTS transport: {self.config.transport}")

        resolved_cli_path = self.config.resolved_cli_path
        if not resolved_cli_path:
            raise TTSProviderError(
                "argmax-cli was not found. Set HERMES_SPEECH_TTS_CLI_PATH or run the TTS bootstrap script."
            )

        normalized_text = normalize_tts_text(text)
        with tempfile.TemporaryDirectory(prefix="hermes-tts-") as temp_dir:
            output_path = Path(temp_dir) / f"speech-turn.{self.config.output_format}"
            command = self.build_command(
                normalized_text,
                output_path=output_path,
                voice_profile=voice_profile,
            )
            try:
                completed = subprocess.run(
                    command,
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=max(1, self.config.request_timeout_ms) / 1000,
                )
            except subprocess.TimeoutExpired as exc:
                raise TTSProviderError(
                    f"argmax-cli tts timed out after {self.config.request_timeout_ms}ms"
                ) from exc

            if completed.returncode != 0:
                stderr = (completed.stderr or "").strip()
                stdout = (completed.stdout or "").strip()
                details = stderr or stdout or f"exit code {completed.returncode}"
                raise TTSProviderError(f"argmax-cli tts failed: {details}")

            if self.config.output_format != "wav":
                raise TTSProviderError(
                    "Only wav output is supported by the current Hermes TTS transport scaffold"
                )
            if not output_path.exists():
                raise TTSProviderError(f"argmax-cli did not produce the expected audio file: {output_path}")
            return load_tts_result_from_wav_file(output_path)


def default_public_tts_gateway_config() -> dict[str, Any]:
    provider = normalize_provider(os.getenv("HERMES_SPEECH_TTS_PROVIDER", DEFAULT_TTS_PROVIDER))
    default_enabled = provider != "skeleton" and _env_bool("HERMES_SPEECH_TTS_ENABLED", False)
    return {
        "tts_provider": provider,
        "tts_enabled": default_enabled,
        "tts_cli_path": normalize_optional_text(os.getenv("HERMES_SPEECH_TTS_CLI_PATH"), default=discover_default_argmax_cli_path()),
        "tts_request_timeout_ms": normalize_positive_int(
            os.getenv("HERMES_SPEECH_TTS_REQUEST_TIMEOUT_MS"),
            default=DEFAULT_TTS_REQUEST_TIMEOUT_MS,
        ),
        "tts_output_format": normalize_output_format(os.getenv("HERMES_SPEECH_TTS_OUTPUT_FORMAT", DEFAULT_TTS_OUTPUT_FORMAT)),
        "tts_model": normalize_model_name(os.getenv("HERMES_SPEECH_TTS_MODEL", DEFAULT_TTS_MODEL)),
        "tts_default_speaker": normalize_optional_text(os.getenv("HERMES_SPEECH_TTS_DEFAULT_SPEAKER"), default=DEFAULT_TTS_SPEAKER),
        "tts_default_language": normalize_optional_text(
            os.getenv("HERMES_SPEECH_TTS_DEFAULT_LANGUAGE"),
            default=DEFAULT_TTS_LANGUAGE,
        ),
        "tts_instruction": normalize_optional_text(os.getenv("HERMES_SPEECH_TTS_INSTRUCTION")),
        "tts_temperature": normalize_optional_float(os.getenv("HERMES_SPEECH_TTS_TEMPERATURE")),
        "tts_top_k": normalize_optional_int(os.getenv("HERMES_SPEECH_TTS_TOP_K")),
        "tts_max_new_tokens": normalize_optional_int(os.getenv("HERMES_SPEECH_TTS_MAX_NEW_TOKENS")),
        "tts_concurrent_worker_count": normalize_optional_int(os.getenv("HERMES_SPEECH_TTS_CONCURRENT_WORKER_COUNT")),
        "tts_target_chunk_size": normalize_optional_int(os.getenv("HERMES_SPEECH_TTS_TARGET_CHUNK_SIZE")),
        "tts_min_chunk_size": normalize_optional_int(os.getenv("HERMES_SPEECH_TTS_MIN_CHUNK_SIZE")),
        "tts_models_path": normalize_optional_text(os.getenv("HERMES_SPEECH_TTS_MODELS_PATH")),
        "tts_model_repo": normalize_optional_text(os.getenv("HERMES_SPEECH_TTS_MODEL_REPO")),
        "tts_endpoint": normalize_optional_text(os.getenv("HERMES_SPEECH_TTS_ENDPOINT")),
        "tts_voice_map": {
            name: preset.public_payload()
            for name, preset in parse_voice_map(os.getenv("HERMES_SPEECH_TTS_VOICE_MAP")).items()
        },
        "tts_runtime_bootstrap_script": normalize_optional_text(
            os.getenv("HERMES_SPEECH_TTS_BOOTSTRAP_SCRIPT"),
            default=DEFAULT_TTS_BOOTSTRAP_SCRIPT,
        ),
    }


def build_tts_provider_config(config: Mapping[str, Any]) -> TTSProviderConfig:
    defaults = default_public_tts_gateway_config()
    merged = dict(defaults)
    for key in PUBLIC_TTS_CONFIG_KEYS:
        if key in config:
            merged[key] = config[key]

    return TTSProviderConfig(
        provider=normalize_provider(merged.get("tts_provider")),
        enabled=normalize_bool(merged.get("tts_enabled"), default=False),
        cli_path=normalize_optional_text(merged.get("tts_cli_path"), default=discover_default_argmax_cli_path()),
        request_timeout_ms=normalize_positive_int(
            merged.get("tts_request_timeout_ms"),
            default=DEFAULT_TTS_REQUEST_TIMEOUT_MS,
        ),
        output_format=normalize_output_format(merged.get("tts_output_format")),
        model=normalize_model_name(merged.get("tts_model")),
        speaker=normalize_optional_text(merged.get("tts_default_speaker"), default=DEFAULT_TTS_SPEAKER) or DEFAULT_TTS_SPEAKER,
        language=normalize_optional_text(merged.get("tts_default_language"), default=DEFAULT_TTS_LANGUAGE) or DEFAULT_TTS_LANGUAGE,
        instruction=normalize_optional_text(merged.get("tts_instruction")),
        temperature=normalize_optional_float(merged.get("tts_temperature")),
        top_k=normalize_optional_int(merged.get("tts_top_k")),
        max_new_tokens=normalize_optional_int(merged.get("tts_max_new_tokens")),
        concurrent_worker_count=normalize_optional_int(merged.get("tts_concurrent_worker_count")),
        target_chunk_size=normalize_optional_int(merged.get("tts_target_chunk_size")),
        min_chunk_size=normalize_optional_int(merged.get("tts_min_chunk_size")),
        models_path=normalize_optional_text(merged.get("tts_models_path")),
        model_repo=normalize_optional_text(merged.get("tts_model_repo")),
        hf_token=normalize_optional_text(os.getenv("HERMES_SPEECH_TTS_HF_TOKEN") or os.getenv("HF_TOKEN")),
        endpoint=normalize_optional_text(merged.get("tts_endpoint")),
        bootstrap_script=normalize_optional_text(
            merged.get("tts_runtime_bootstrap_script"),
            default=DEFAULT_TTS_BOOTSTRAP_SCRIPT,
        )
        or DEFAULT_TTS_BOOTSTRAP_SCRIPT,
        voice_map=parse_voice_map(merged.get("tts_voice_map")),
    )


def build_tts_runtime_status_payload(
    provider_config: TTSProviderConfig,
    *,
    last_success_at_ms: Optional[int],
    last_failure_at_ms: Optional[int],
    last_error: Optional[str],
) -> dict[str, Any]:
    payload = provider_config.public_payload()
    payload.update(
        {
            "supported_providers": sorted(SUPPORTED_TTS_PROVIDERS),
            "recommended_provider": DEFAULT_TTS_PROVIDER,
            "fallback_mode": "placeholder_wav",
            "status": resolve_runtime_status(
                provider_config,
                last_success_at_ms=last_success_at_ms,
                last_failure_at_ms=last_failure_at_ms,
                last_error=last_error,
            ),
            "last_success_at_ms": last_success_at_ms,
            "last_failure_at_ms": last_failure_at_ms,
            "last_error": last_error,
        }
    )
    return payload


def resolve_runtime_status(
    provider_config: TTSProviderConfig,
    *,
    last_success_at_ms: Optional[int],
    last_failure_at_ms: Optional[int],
    last_error: Optional[str],
) -> str:
    if not provider_config.runtime_enabled:
        return "disabled"
    if not provider_config.cli_available:
        return "degraded"
    if last_success_at_ms is not None:
        return "ready"
    if last_error or last_failure_at_ms is not None:
        return "degraded"
    return "configured"


def build_argmax_tts_command(
    config: TTSProviderConfig,
    *,
    text: str,
    output_path: Path,
    voice_profile: str = "default",
) -> list[str]:
    resolved_cli_path = config.resolved_cli_path or config.cli_path
    if not resolved_cli_path:
        raise TTSProviderError("No argmax-cli path was configured")

    resolved_voice = config.resolve_voice_settings(voice_profile)
    command = [
        str(resolved_cli_path),
        "tts",
        "--text",
        normalize_tts_text(text),
        "--output-path",
        str(output_path),
        "--output-format",
        config.output_format,
        "--speaker",
        resolved_voice.speaker,
        "--language",
        resolved_voice.language,
        "--model",
        resolved_voice.model,
    ]

    if resolved_voice.instruction and resolved_voice.model == "1.7b":
        command.extend(["--instruction", resolved_voice.instruction])
    if config.temperature is not None:
        command.extend(["--temperature", format(config.temperature, "g")])
    if config.top_k is not None:
        command.extend(["--top-k", str(config.top_k)])
    if config.max_new_tokens is not None:
        command.extend(["--max-new-tokens", str(config.max_new_tokens)])
    if config.concurrent_worker_count is not None:
        command.extend(["--concurrent-worker-count", str(config.concurrent_worker_count)])
    if config.target_chunk_size is not None:
        command.extend(["--target-chunk-size", str(config.target_chunk_size)])
    if config.min_chunk_size is not None:
        command.extend(["--min-chunk-size", str(config.min_chunk_size)])
    if config.models_path:
        command.extend(["--models-path", config.models_path])
    if config.model_repo:
        command.extend(["--model-repo", config.model_repo])
    if config.hf_token:
        command.extend(["--token", config.hf_token])
    if config.endpoint:
        command.extend(["--endpoint", config.endpoint])

    return command


def synthesize_tts_with_fallback(
    config: TTSProviderConfig,
    text: str,
    *,
    voice_profile: str = "default",
    fallback_provider: Optional[PlaceholderSpeechGatewayTTSProvider] = None,
) -> SpeechGatewayTTSResult:
    provider = fallback_provider or PlaceholderSpeechGatewayTTSProvider()
    if not config.runtime_enabled or not config.cli_available:
        return provider.synthesize(text, voice_profile=voice_profile)
    try:
        return ArgmaxCLITTSProvider(config).synthesize(text, voice_profile=voice_profile)
    except TTSProviderError:
        return provider.synthesize(text, voice_profile=voice_profile)


def load_tts_result_from_wav_file(path: Path) -> SpeechGatewayTTSResult:
    try:
        wav_bytes = path.read_bytes()
    except OSError as exc:
        raise TTSProviderError(f"Unable to read generated WAV file: {path}") from exc

    try:
        with wave.open(str(path), "rb") as wav_file:
            sample_rate_hz = wav_file.getframerate()
            channels = wav_file.getnchannels()
            frame_count = wav_file.getnframes()
    except wave.Error as exc:
        normalized = normalize_wav_with_ffmpeg(path)
        if normalized is None:
            raise TTSProviderError(f"Generated audio file is not a readable WAV: {path}") from exc
        wav_bytes = normalized.read_bytes()
        try:
            with wave.open(str(normalized), "rb") as wav_file:
                sample_rate_hz = wav_file.getframerate()
                channels = wav_file.getnchannels()
                frame_count = wav_file.getnframes()
        except wave.Error as normalized_exc:
            raise TTSProviderError(f"Generated audio file could not be normalized to a readable WAV: {path}") from normalized_exc

    duration_ms = int(frame_count * 1000 / max(1, sample_rate_hz))
    return SpeechGatewayTTSResult(
        sample_rate_hz=sample_rate_hz,
        channels=channels,
        chunks=(SpeechGatewayTTSChunk(audio_bytes=wav_bytes, duration_ms=duration_ms, final=True),),
        placeholder=False,
    )


def normalize_wav_with_ffmpeg(path: Path) -> Optional[Path]:
    ffmpeg_path = shutil.which("ffmpeg")
    if not ffmpeg_path:
        return None
    normalized_path = path.with_name(path.stem + "-pcm16.wav")
    command = [
        ffmpeg_path,
        "-y",
        "-i",
        str(path),
        "-acodec",
        "pcm_s16le",
        str(normalized_path),
    ]
    completed = subprocess.run(command, capture_output=True, text=True, check=False)
    if completed.returncode != 0 or not normalized_path.exists():
        return None
    return normalized_path


def parse_voice_map(value: Any) -> dict[str, TTSVoicePreset]:
    if value in (None, "", {}):
        return {}

    source: Any = value
    if isinstance(value, str):
        try:
            source = json.loads(value)
        except json.JSONDecodeError as exc:
            raise TTSProviderError("tts_voice_map must be valid JSON when provided as a string") from exc

    if not isinstance(source, Mapping):
        raise TTSProviderError("tts_voice_map must be a mapping of voice profile names to options")

    voice_map: dict[str, TTSVoicePreset] = {}
    for raw_name, raw_preset in source.items():
        normalized_name = normalize_voice_profile_name(raw_name)
        if not isinstance(raw_preset, Mapping):
            raise TTSProviderError(f"Voice preset '{raw_name}' must be a mapping")
        voice_map[normalized_name] = TTSVoicePreset(
            speaker=normalize_optional_text(raw_preset.get("speaker")),
            language=normalize_optional_text(raw_preset.get("language")),
            model=normalize_model_name(raw_preset.get("model")) if raw_preset.get("model") else None,
            instruction=normalize_optional_text(raw_preset.get("instruction")),
        )
    return voice_map


def discover_default_argmax_cli_path() -> Optional[str]:
    cli_on_path = shutil.which("argmax-cli")
    if cli_on_path:
        return cli_on_path

    hermes_home = get_hermes_home()
    candidates = [
        hermes_home / "bin" / "argmax-cli",
        hermes_home / "argmax-oss-swift" / ".build" / "arm64-apple-macosx" / "release" / "argmax-cli",
        hermes_home / "argmax-oss-swift" / ".build" / "arm64-apple-macosx" / "debug" / "argmax-cli",
    ]
    build_dir = hermes_home / "argmax-oss-swift" / ".build"
    if build_dir.exists():
        candidates.extend(sorted(build_dir.glob("*/release/argmax-cli")))
        candidates.extend(sorted(build_dir.glob("*/debug/argmax-cli")))

    for candidate in candidates:
        if candidate and Path(candidate).exists():
            return str(candidate)
    return None


def resolve_argmax_cli_path(value: Optional[str]) -> Optional[str]:
    normalized = normalize_optional_text(value)
    if normalized:
        candidate = Path(normalized).expanduser()
        if candidate.exists():
            return str(candidate)
        on_path = shutil.which(normalized)
        if on_path:
            return on_path
        return None
    return discover_default_argmax_cli_path()


def normalize_provider(value: Any) -> str:
    normalized = str(value or DEFAULT_TTS_PROVIDER).strip().lower().replace("-", "_")
    if normalized in {"argmax", "argmax_local", "argmax_tts"}:
        return "argmax_cli"
    if normalized not in SUPPORTED_TTS_PROVIDERS:
        return "argmax_cli"
    return normalized


def normalize_output_format(value: Any) -> str:
    normalized = str(value or DEFAULT_TTS_OUTPUT_FORMAT).strip().lower()
    return normalized if normalized in _SUPPORTED_OUTPUT_FORMATS else DEFAULT_TTS_OUTPUT_FORMAT


def normalize_model_name(value: Any) -> str:
    normalized = str(value or DEFAULT_TTS_MODEL).strip().lower()
    return normalized or DEFAULT_TTS_MODEL


def normalize_voice_profile_name(value: Any) -> str:
    return str(value or "default").strip().lower().replace(" ", "_") or "default"


def normalize_positive_int(value: Any, *, default: int) -> int:
    try:
        resolved = int(value)
    except (TypeError, ValueError):
        return int(default)
    return resolved if resolved > 0 else int(default)


def normalize_optional_int(value: Any) -> Optional[int]:
    if value in (None, ""):
        return None
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


def normalize_optional_float(value: Any) -> Optional[float]:
    if value in (None, ""):
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def normalize_optional_text(value: Any, default: Optional[str] = None) -> Optional[str]:
    normalized = str(value).strip() if value is not None else ""
    if normalized:
        return normalized
    return default


def normalize_bool(value: Any, *, default: bool) -> bool:
    if value is None:
        return default
    if isinstance(value, bool):
        return value
    return str(value).strip().lower() not in _FALSEY


def _env_bool(name: str, default: bool) -> bool:
    return normalize_bool(os.getenv(name), default=default)


__all__ = [
    "ArgmaxCLITTSProvider",
    "DEFAULT_TTS_BOOTSTRAP_SCRIPT",
    "DEFAULT_TTS_LANGUAGE",
    "DEFAULT_TTS_MODEL",
    "DEFAULT_TTS_OUTPUT_FORMAT",
    "DEFAULT_TTS_PROVIDER",
    "DEFAULT_TTS_REQUEST_TIMEOUT_MS",
    "DEFAULT_TTS_SPEAKER",
    "PUBLIC_TTS_CONFIG_KEYS",
    "ResolvedTTSVoiceSettings",
    "SUPPORTED_TTS_PROVIDERS",
    "TTSProviderConfig",
    "TTSProviderError",
    "TTSVoicePreset",
    "build_argmax_tts_command",
    "build_tts_provider_config",
    "build_tts_runtime_status_payload",
    "default_public_tts_gateway_config",
    "discover_default_argmax_cli_path",
    "load_tts_result_from_wav_file",
    "normalize_wav_with_ffmpeg",
    "parse_voice_map",
    "resolve_argmax_cli_path",
    "resolve_runtime_status",
    "synthesize_tts_with_fallback",
]
