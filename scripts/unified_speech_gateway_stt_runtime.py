from __future__ import annotations

import io
import json
import os
import time
import wave
from collections.abc import Mapping
from dataclasses import dataclass
from typing import Any, Optional
from urllib.parse import urljoin

import aiohttp

DEFAULT_STT_PROVIDER = "argmax_oss"
DEFAULT_STT_BASE_URL = "http://127.0.0.1:50060/v1"
DEFAULT_STT_TRANSCRIPTIONS_PATH = "/audio/transcriptions"
DEFAULT_STT_RESPONSE_FORMAT = "verbose_json"
DEFAULT_STT_TIMESTAMP_GRANULARITIES = ("segment",)
DEFAULT_STT_REQUEST_TIMEOUT_MS = 45_000
DEFAULT_STT_BOOTSTRAP_SCRIPT = "scripts/bootstrap_argmax_local_stt_macos.sh"

SUPPORTED_STT_PROVIDERS: dict[str, dict[str, Any]] = {
    "skeleton": {
        "label": "Skeleton fallback",
        "transport": "none",
        "description": "Use the current placeholder transcript path without calling an external STT runtime.",
    },
    "argmax_oss": {
        "label": "Argmax OSS local server",
        "transport": "openai_audio_compatible",
        "description": "Argmax OSS local server on macOS with an OpenAI-compatible /v1/audio/transcriptions endpoint.",
    },
    "openai_audio_compatible": {
        "label": "Generic OpenAI-audio-compatible server",
        "transport": "openai_audio_compatible",
        "description": "Any local or remote runtime that accepts POST /v1/audio/transcriptions multipart uploads.",
    },
}

PUBLIC_STT_CONFIG_KEYS = {
    "stt_provider",
    "stt_enabled",
    "stt_base_url",
    "stt_transcriptions_path",
    "stt_request_timeout_ms",
    "stt_language",
    "stt_prompt",
    "stt_response_format",
    "stt_timestamp_granularities",
    "stt_runtime_bootstrap_script",
}

_FALSEY = {"", "0", "false", "no", "off"}


@dataclass(frozen=True, slots=True)
class STTProviderConfig:
    provider: str
    enabled: bool
    base_url: str
    transcriptions_path: str
    api_key: str
    request_timeout_ms: int
    language: Optional[str]
    prompt: Optional[str]
    response_format: str
    timestamp_granularities: tuple[str, ...]
    bootstrap_script: str

    @property
    def remote_enabled(self) -> bool:
        return self.enabled and self.provider != "skeleton"

    @property
    def transport(self) -> str:
        provider_meta = SUPPORTED_STT_PROVIDERS.get(self.provider, SUPPORTED_STT_PROVIDERS["openai_audio_compatible"])
        return str(provider_meta.get("transport") or "openai_audio_compatible")

    @property
    def transcriptions_url(self) -> str:
        normalized_base = self.base_url.rstrip("/") + "/"
        normalized_path = self.transcriptions_path.lstrip("/")
        return urljoin(normalized_base, normalized_path)

    def public_payload(self) -> dict[str, Any]:
        return {
            "provider": self.provider,
            "enabled": self.enabled,
            "transport": self.transport,
            "base_url": self.base_url,
            "transcriptions_path": self.transcriptions_path,
            "transcriptions_url": self.transcriptions_url,
            "request_timeout_ms": self.request_timeout_ms,
            "language": self.language,
            "prompt": self.prompt,
            "response_format": self.response_format,
            "timestamp_granularities": list(self.timestamp_granularities),
            "bootstrap_script": self.bootstrap_script,
        }


@dataclass(frozen=True, slots=True)
class STTTranscriptionResult:
    text: str
    provider: str
    model: str
    latency_ms: int
    raw_response: dict[str, Any]


class STTProviderError(RuntimeError):
    """Raised when the configured local STT runtime cannot satisfy a request."""


class OpenAIAudioCompatibleSTTProvider:
    def __init__(self, config: STTProviderConfig) -> None:
        self.config = config

    async def transcribe_pcm16(
        self,
        pcm16_audio_bytes: bytes,
        *,
        sample_rate_hz: int,
        channels: int,
        model: str,
    ) -> STTTranscriptionResult:
        if not pcm16_audio_bytes:
            raise STTProviderError("No audio bytes were provided for transcription")

        audio_file = pcm16le_to_wav_bytes(
            pcm16_audio_bytes,
            sample_rate_hz=sample_rate_hz,
            channels=channels,
        )
        form = aiohttp.FormData()
        form.add_field(
            "file",
            audio_file,
            filename="speech-turn.wav",
            content_type="audio/wav",
        )
        form.add_field("model", str(model))
        if self.config.language:
            form.add_field("language", self.config.language)
        if self.config.prompt:
            form.add_field("prompt", self.config.prompt)
        if self.config.response_format:
            form.add_field("response_format", self.config.response_format)
        for granularity in self.config.timestamp_granularities:
            form.add_field("timestamp_granularities[]", granularity)

        headers = {}
        if self.config.api_key:
            headers["Authorization"] = f"Bearer {self.config.api_key}"

        started_at = time.perf_counter()
        timeout = aiohttp.ClientTimeout(total=max(1, self.config.request_timeout_ms) / 1000)
        async with aiohttp.ClientSession(timeout=timeout) as session:
            async with session.post(self.config.transcriptions_url, data=form, headers=headers) as response:
                response_bytes = await response.read()
                response_text = response_bytes.decode("utf-8", errors="replace")
                if response.status >= 400:
                    raise STTProviderError(
                        f"{self.config.provider} transcription failed with {response.status}: {response_text.strip() or 'empty response'}"
                    )
                try:
                    payload = json.loads(response_text)
                except Exception as exc:  # pragma: no cover - defensive parsing guard
                    raise STTProviderError(f"{self.config.provider} returned non-JSON audio transcription output") from exc

        text = extract_transcript_text(payload)
        latency_ms = int((time.perf_counter() - started_at) * 1000)
        return STTTranscriptionResult(
            text=text,
            provider=self.config.provider,
            model=str(model),
            latency_ms=latency_ms,
            raw_response=payload,
        )


def default_public_stt_gateway_config() -> dict[str, Any]:
    provider = normalize_provider(os.getenv("HERMES_SPEECH_STT_PROVIDER", DEFAULT_STT_PROVIDER))
    default_enabled = provider != "skeleton" and _env_bool("HERMES_SPEECH_STT_ENABLED", False)
    return {
        "stt_provider": provider,
        "stt_enabled": default_enabled,
        "stt_base_url": normalize_base_url(os.getenv("HERMES_SPEECH_STT_BASE_URL", DEFAULT_STT_BASE_URL)),
        "stt_transcriptions_path": normalize_transcriptions_path(
            os.getenv("HERMES_SPEECH_STT_TRANSCRIPTIONS_PATH", DEFAULT_STT_TRANSCRIPTIONS_PATH)
        ),
        "stt_request_timeout_ms": normalize_positive_int(
            os.getenv("HERMES_SPEECH_STT_REQUEST_TIMEOUT_MS"),
            default=DEFAULT_STT_REQUEST_TIMEOUT_MS,
        ),
        "stt_language": normalize_optional_text(os.getenv("HERMES_SPEECH_STT_LANGUAGE")),
        "stt_prompt": normalize_optional_text(os.getenv("HERMES_SPEECH_STT_PROMPT")),
        "stt_response_format": normalize_optional_text(
            os.getenv("HERMES_SPEECH_STT_RESPONSE_FORMAT"),
            default=DEFAULT_STT_RESPONSE_FORMAT,
        ),
        "stt_timestamp_granularities": list(
            parse_timestamp_granularities(
                os.getenv("HERMES_SPEECH_STT_TIMESTAMP_GRANULARITIES") or list(DEFAULT_STT_TIMESTAMP_GRANULARITIES)
            )
        ),
        "stt_runtime_bootstrap_script": normalize_optional_text(
            os.getenv("HERMES_SPEECH_STT_BOOTSTRAP_SCRIPT"),
            default=DEFAULT_STT_BOOTSTRAP_SCRIPT,
        ),
    }


def build_stt_provider_config(config: Mapping[str, Any]) -> STTProviderConfig:
    defaults = default_public_stt_gateway_config()
    merged = dict(defaults)
    for key in PUBLIC_STT_CONFIG_KEYS:
        if key in config:
            merged[key] = config[key]

    provider = normalize_provider(merged.get("stt_provider"))
    return STTProviderConfig(
        provider=provider,
        enabled=normalize_bool(merged.get("stt_enabled"), default=False),
        base_url=normalize_base_url(merged.get("stt_base_url")),
        transcriptions_path=normalize_transcriptions_path(merged.get("stt_transcriptions_path")),
        api_key=normalize_optional_text(os.getenv("HERMES_SPEECH_STT_API_KEY"), default="local"),
        request_timeout_ms=normalize_positive_int(merged.get("stt_request_timeout_ms"), default=DEFAULT_STT_REQUEST_TIMEOUT_MS),
        language=normalize_optional_text(merged.get("stt_language")),
        prompt=normalize_optional_text(merged.get("stt_prompt")),
        response_format=normalize_optional_text(merged.get("stt_response_format"), default=DEFAULT_STT_RESPONSE_FORMAT),
        timestamp_granularities=parse_timestamp_granularities(merged.get("stt_timestamp_granularities")),
        bootstrap_script=normalize_optional_text(merged.get("stt_runtime_bootstrap_script"), default=DEFAULT_STT_BOOTSTRAP_SCRIPT),
    )


async def transcribe_audio_turn(
    config: STTProviderConfig,
    pcm16_audio_bytes: bytes,
    *,
    sample_rate_hz: int,
    channels: int,
    model: str,
) -> STTTranscriptionResult:
    if not config.remote_enabled:
        raise STTProviderError("Configured STT runtime is disabled")
    if config.transport != "openai_audio_compatible":
        raise STTProviderError(f"Unsupported STT transport: {config.transport}")
    provider = OpenAIAudioCompatibleSTTProvider(config)
    return await provider.transcribe_pcm16(
        pcm16_audio_bytes,
        sample_rate_hz=sample_rate_hz,
        channels=channels,
        model=model,
    )


def build_stt_runtime_status_payload(
    provider_config: STTProviderConfig,
    *,
    last_success_at_ms: Optional[int],
    last_failure_at_ms: Optional[int],
    last_error: Optional[str],
) -> dict[str, Any]:
    payload = provider_config.public_payload()
    payload.update(
        {
            "supported_providers": sorted(SUPPORTED_STT_PROVIDERS),
            "recommended_provider": DEFAULT_STT_PROVIDER,
            "fallback_mode": "skeleton_transcript",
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
    provider_config: STTProviderConfig,
    *,
    last_success_at_ms: Optional[int],
    last_failure_at_ms: Optional[int],
    last_error: Optional[str],
) -> str:
    if not provider_config.remote_enabled:
        return "disabled"
    if last_success_at_ms is not None:
        return "ready"
    if last_error or last_failure_at_ms is not None:
        return "degraded"
    return "configured"


def extract_transcript_text(payload: Mapping[str, Any]) -> str:
    direct_text = normalize_optional_text(payload.get("text"))
    if direct_text:
        return direct_text

    if isinstance(payload.get("segments"), list):
        segment_text = " ".join(
            normalize_optional_text(segment.get("text")) or ""
            for segment in payload["segments"]
            if isinstance(segment, Mapping)
        ).strip()
        if segment_text:
            return segment_text

    raise STTProviderError("Transcription response did not include a text field")


def pcm16le_to_wav_bytes(pcm16_audio_bytes: bytes, *, sample_rate_hz: int, channels: int) -> bytes:
    normalized_sample_rate = max(1, int(sample_rate_hz))
    normalized_channels = max(1, int(channels))
    with io.BytesIO() as wav_buffer:
        with wave.open(wav_buffer, "wb") as wav_file:
            wav_file.setnchannels(normalized_channels)
            wav_file.setsampwidth(2)
            wav_file.setframerate(normalized_sample_rate)
            wav_file.writeframes(pcm16_audio_bytes)
        return wav_buffer.getvalue()


def parse_timestamp_granularities(value: Any) -> tuple[str, ...]:
    if isinstance(value, (list, tuple)):
        raw_values = [str(item).strip() for item in value]
    else:
        raw_values = [part.strip() for part in str(value or "").split(",")]
    normalized = tuple(item for item in raw_values if item)
    return normalized or DEFAULT_STT_TIMESTAMP_GRANULARITIES


def normalize_provider(value: Any) -> str:
    normalized = str(value or DEFAULT_STT_PROVIDER).strip().lower().replace("-", "_")
    if normalized in {"argmax", "whisperkit", "whisperkit_server"}:
        return "argmax_oss"
    if normalized in {"openai", "openai_compatible", "openai_audio"}:
        return "openai_audio_compatible"
    if normalized not in SUPPORTED_STT_PROVIDERS:
        return "openai_audio_compatible"
    return normalized


def normalize_base_url(value: Any) -> str:
    normalized = str(value or DEFAULT_STT_BASE_URL).strip()
    return normalized.rstrip("/")


def normalize_transcriptions_path(value: Any) -> str:
    normalized = str(value or DEFAULT_STT_TRANSCRIPTIONS_PATH).strip() or DEFAULT_STT_TRANSCRIPTIONS_PATH
    return normalized if normalized.startswith("/") else f"/{normalized}"


def normalize_positive_int(value: Any, *, default: int) -> int:
    try:
        resolved = int(value)
    except (TypeError, ValueError):
        return int(default)
    return resolved if resolved > 0 else int(default)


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
