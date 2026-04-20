import json
import stat
from pathlib import Path

from scripts import unified_speech_gateway_tts_runtime as runtime


def test_default_public_tts_gateway_config_prefers_argmax_and_starts_disabled(monkeypatch, tmp_path):
    hermes_home = tmp_path / ".hermes"
    cli_path = hermes_home / "bin" / "argmax-cli"
    cli_path.parent.mkdir(parents=True)
    cli_path.write_text("#!/bin/sh\nexit 0\n")
    cli_path.chmod(cli_path.stat().st_mode | stat.S_IXUSR)

    monkeypatch.setenv("HERMES_HOME", str(hermes_home))
    monkeypatch.delenv("HERMES_SPEECH_TTS_PROVIDER", raising=False)
    monkeypatch.delenv("HERMES_SPEECH_TTS_ENABLED", raising=False)

    defaults = runtime.default_public_tts_gateway_config()

    assert defaults["tts_provider"] == "argmax_cli"
    assert defaults["tts_enabled"] is False
    assert defaults["tts_cli_path"] == str(cli_path)
    assert defaults["tts_output_format"] == "wav"
    assert defaults["tts_model"] == "0.6b"
    assert defaults["tts_default_speaker"] == "aiden"
    assert defaults["tts_default_language"] == "english"


def test_build_tts_provider_config_normalizes_voice_map_and_status(monkeypatch):
    monkeypatch.setenv("HERMES_SPEECH_TTS_HF_TOKEN", "hf-test-token")

    config = runtime.build_tts_provider_config(
        {
            "tts_provider": "argmax",
            "tts_enabled": "true",
            "tts_cli_path": "/tmp/argmax-cli",
            "tts_request_timeout_ms": "45000",
            "tts_output_format": "wav",
            "tts_model": "1.7B",
            "tts_default_speaker": "ryan",
            "tts_default_language": "german",
            "tts_instruction": "Speak clearly.",
            "tts_temperature": "0.2",
            "tts_top_k": "12",
            "tts_max_new_tokens": "300",
            "tts_concurrent_worker_count": "2",
            "tts_target_chunk_size": "48",
            "tts_min_chunk_size": "9",
            "tts_models_path": "/tmp/models",
            "tts_model_repo": "argmaxinc/ttskit-coreml",
            "tts_endpoint": "https://hf.example.test",
            "tts_voice_map": json.dumps(
                {
                    "narrator": {
                        "speaker": "serena",
                        "language": "japanese",
                        "model": "1.7B",
                        "instruction": "Read gently.",
                    }
                }
            ),
        }
    )

    assert config.provider == "argmax_cli"
    assert config.runtime_enabled is True
    assert config.request_timeout_ms == 45000
    assert config.temperature == 0.2
    assert config.top_k == 12
    assert config.max_new_tokens == 300
    assert config.concurrent_worker_count == 2
    assert config.target_chunk_size == 48
    assert config.min_chunk_size == 9
    assert config.hf_token == "hf-test-token"

    narrator = config.resolve_voice_settings("Narrator")
    assert narrator.voice_profile == "narrator"
    assert narrator.speaker == "serena"
    assert narrator.language == "japanese"
    assert narrator.model == "1.7b"
    assert narrator.instruction == "Read gently."

    payload = runtime.build_tts_runtime_status_payload(
        config,
        last_success_at_ms=None,
        last_failure_at_ms=None,
        last_error=None,
    )
    assert payload["provider"] == "argmax_cli"
    assert payload["status"] == "degraded"
    assert payload["fallback_mode"] == "placeholder_wav"
    assert payload["voice_map"]["narrator"]["speaker"] == "serena"


def test_build_argmax_tts_command_applies_voice_profile_overrides(tmp_path):
    cli_path = tmp_path / "argmax-cli"
    cli_path.write_text("#!/bin/sh\nexit 0\n")
    cli_path.chmod(cli_path.stat().st_mode | stat.S_IXUSR)

    config = runtime.build_tts_provider_config(
        {
            "tts_provider": "argmax_cli",
            "tts_enabled": True,
            "tts_cli_path": str(cli_path),
            "tts_model": "0.6b",
            "tts_default_speaker": "aiden",
            "tts_default_language": "english",
            "tts_temperature": 0.15,
            "tts_top_k": 40,
            "tts_voice_map": {
                "narrator": {
                    "speaker": "serena",
                    "language": "japanese",
                    "model": "1.7b",
                    "instruction": "Read gently.",
                }
            },
        }
    )

    command = runtime.build_argmax_tts_command(
        config,
        text="  Hello   Hermes  ",
        output_path=tmp_path / "output.wav",
        voice_profile="narrator",
    )

    assert command[0] == str(cli_path)
    assert command[1] == "tts"
    assert "--text" in command and "Hello Hermes" in command
    assert "--output-format" in command and "wav" in command
    assert "--speaker" in command and "serena" in command
    assert "--language" in command and "japanese" in command
    assert "--model" in command and "1.7b" in command
    assert "--instruction" in command and "Read gently." in command
    assert "--temperature" in command and "0.15" in command
    assert "--top-k" in command and "40" in command


def test_argmax_cli_provider_executes_local_command_and_reads_wav(tmp_path):
    cli_path = tmp_path / "argmax-cli"
    cli_path.write_text(
        """#!/usr/bin/env python3
import pathlib
import struct
import sys
import wave

args = sys.argv[1:]
output_path = pathlib.Path(args[args.index("--output-path") + 1])
output_path.parent.mkdir(parents=True, exist_ok=True)
with wave.open(str(output_path), "wb") as wav_file:
    wav_file.setnchannels(1)
    wav_file.setsampwidth(2)
    wav_file.setframerate(16000)
    wav_file.writeframes(struct.pack("<hhhh", 100, 200, -100, -200))
"""
    )
    cli_path.chmod(cli_path.stat().st_mode | stat.S_IXUSR)

    config = runtime.build_tts_provider_config(
        {
            "tts_provider": "argmax_cli",
            "tts_enabled": True,
            "tts_cli_path": str(cli_path),
            "tts_output_format": "wav",
        }
    )

    result = runtime.ArgmaxCLITTSProvider(config).synthesize("Hello from Hermes")

    assert result.placeholder is False
    assert result.sample_rate_hz == 16000
    assert result.channels == 1
    assert result.chunk_count == 1
    assert result.total_byte_length > 0
    assert result.total_duration_ms >= 0


def test_synthesize_tts_with_fallback_keeps_placeholder_path_when_runtime_unavailable():
    config = runtime.build_tts_provider_config(
        {
            "tts_provider": "argmax_cli",
            "tts_enabled": True,
            "tts_cli_path": "/tmp/does-not-exist/argmax-cli",
        }
    )

    result = runtime.synthesize_tts_with_fallback(config, "Fallback please")

    assert result.placeholder is True
    assert result.chunk_count == 1


def test_tts_bootstrap_script_exists():
    script_path = Path("/Users/viswanathvachanala/.hermes/hermes-assistant/scripts/bootstrap_argmax_local_tts_macos.sh")
    assert script_path.exists()
    assert script_path.is_file()
