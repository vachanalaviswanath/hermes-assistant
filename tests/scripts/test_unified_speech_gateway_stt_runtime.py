import asyncio
import io
import socket
from pathlib import Path

from aiohttp import web
import wave

import pytest

from scripts import unified_speech_gateway_stt_runtime as runtime


def test_default_public_stt_gateway_config_prefers_argmax_but_starts_disabled(monkeypatch):
    monkeypatch.delenv("HERMES_SPEECH_STT_PROVIDER", raising=False)
    monkeypatch.delenv("HERMES_SPEECH_STT_ENABLED", raising=False)
    defaults = runtime.default_public_stt_gateway_config()

    assert defaults["stt_provider"] == "argmax_oss"
    assert defaults["stt_enabled"] is False
    assert defaults["stt_base_url"] == "http://127.0.0.1:50060/v1"
    assert defaults["stt_transcriptions_path"] == "/audio/transcriptions"
    assert defaults["stt_timestamp_granularities"] == ["segment"]


def test_build_stt_provider_config_normalizes_openai_audio_endpoint(monkeypatch):
    monkeypatch.setenv("HERMES_SPEECH_STT_API_KEY", "test-local-key")

    config = runtime.build_stt_provider_config(
        {
            "stt_provider": "argmax",
            "stt_enabled": "true",
            "stt_base_url": "http://localhost:8000/v1/",
            "stt_transcriptions_path": "audio/transcriptions",
            "stt_request_timeout_ms": "9000",
            "stt_language": "en",
            "stt_prompt": "Prefer repo and product names verbatim.",
            "stt_response_format": "json",
            "stt_timestamp_granularities": "segment,word",
        }
    )

    assert config.provider == "argmax_oss"
    assert config.remote_enabled is True
    assert config.base_url == "http://localhost:8000/v1"
    assert config.transcriptions_path == "/audio/transcriptions"
    assert config.transcriptions_url == "http://localhost:8000/v1/audio/transcriptions"
    assert config.request_timeout_ms == 9000
    assert config.language == "en"
    assert config.prompt == "Prefer repo and product names verbatim."
    assert config.response_format == "json"
    assert config.timestamp_granularities == ("segment", "word")
    assert config.api_key == "test-local-key"


def test_pcm16le_to_wav_bytes_wraps_audio_with_expected_format():
    wav_bytes = runtime.pcm16le_to_wav_bytes(b"\x01\x02\x03\x04", sample_rate_hz=16_000, channels=1)

    with wave.open(io.BytesIO(wav_bytes), "rb") as wav_file:
        assert wav_file.getnchannels() == 1
        assert wav_file.getframerate() == 16_000
        assert wav_file.getsampwidth() == 2
        assert wav_file.readframes(wav_file.getnframes()) == b"\x01\x02\x03\x04"


def test_extract_transcript_text_accepts_text_and_segment_fallbacks():
    assert runtime.extract_transcript_text({"text": "Hello from Argmax"}) == "Hello from Argmax"
    assert runtime.extract_transcript_text(
        {"segments": [{"text": "Hello"}, {"text": "from"}, {"text": "segments"}]}
    ) == "Hello from segments"

    with pytest.raises(runtime.STTProviderError):
        runtime.extract_transcript_text({"segments": []})


def test_build_stt_runtime_status_payload_surfaces_bootstrap_and_status(monkeypatch):
    monkeypatch.setenv("HERMES_SPEECH_STT_API_KEY", "local")
    config = runtime.build_stt_provider_config(
        {
            "stt_provider": "argmax_oss",
            "stt_enabled": True,
            "stt_base_url": "http://127.0.0.1:50060/v1",
            "stt_runtime_bootstrap_script": "scripts/bootstrap_argmax_local_stt_macos.sh",
        }
    )

    payload = runtime.build_stt_runtime_status_payload(
        config,
        last_success_at_ms=None,
        last_failure_at_ms=None,
        last_error=None,
    )

    assert payload["provider"] == "argmax_oss"
    assert payload["status"] == "configured"
    assert payload["bootstrap_script"] == "scripts/bootstrap_argmax_local_stt_macos.sh"
    assert "argmax_oss" in payload["supported_providers"]


def test_build_stt_runtime_status_payload_marks_runtime_ready_after_success(monkeypatch):
    monkeypatch.setenv("HERMES_SPEECH_STT_API_KEY", "local")
    config = runtime.build_stt_provider_config(
        {
            "stt_provider": "argmax_oss",
            "stt_enabled": True,
            "stt_base_url": "http://127.0.0.1:50060/v1",
        }
    )

    payload = runtime.build_stt_runtime_status_payload(
        config,
        last_success_at_ms=1_234,
        last_failure_at_ms=1_000,
        last_error="older bootstrap error",
    )

    assert payload["status"] == "ready"
    assert payload["last_success_at_ms"] == 1_234
    assert payload["last_failure_at_ms"] == 1_000
    assert payload["last_error"] == "older bootstrap error"


def test_build_stt_runtime_status_payload_marks_runtime_degraded_after_failure(monkeypatch):
    monkeypatch.setenv("HERMES_SPEECH_STT_API_KEY", "local")
    config = runtime.build_stt_provider_config(
        {
            "stt_provider": "argmax_oss",
            "stt_enabled": True,
            "stt_base_url": "http://127.0.0.1:50060/v1",
        }
    )

    payload = runtime.build_stt_runtime_status_payload(
        config,
        last_success_at_ms=None,
        last_failure_at_ms=1_234,
        last_error="runtime unavailable",
    )

    assert payload["status"] == "degraded"
    assert payload["last_failure_at_ms"] == 1_234
    assert payload["last_error"] == "runtime unavailable"


def test_bootstrap_script_exists():
    script_path = Path("/Users/viswanathvachanala/.hermes/hermes-assistant/scripts/bootstrap_argmax_local_stt_macos.sh")
    assert script_path.exists()
    assert script_path.is_file()


def test_transcribe_audio_turn_posts_wav_to_openai_audio_compatible_server(monkeypatch):
    async def main():
        captured = {}

        async def transcriptions_handler(request: web.Request) -> web.Response:
            reader = await request.multipart()
            file_field = await reader.next()
            assert file_field.name == "file"
            assert file_field.filename == "speech-turn.wav"
            assert file_field.headers["Content-Type"] == "audio/wav"
            wav_bytes = await file_field.read(decode=False)
            captured["wav_bytes"] = wav_bytes

            model_field = await reader.next()
            captured["model"] = await model_field.text()

            language_field = await reader.next()
            captured["language"] = await language_field.text()

            prompt_field = await reader.next()
            captured["prompt"] = await prompt_field.text()

            response_format_field = await reader.next()
            captured["response_format"] = await response_format_field.text()

            granularity_field = await reader.next()
            captured["granularity"] = await granularity_field.text()

            return web.json_response({"text": "Hello from Argmax local server"})

        app = web.Application()
        app.router.add_post("/v1/audio/transcriptions", transcriptions_handler)
        runner = web.AppRunner(app)
        await runner.setup()
        sock = socket.socket()
        sock.bind(("127.0.0.1", 0))
        host, port = sock.getsockname()
        sock.close()
        site = web.TCPSite(runner, host, port)
        await site.start()

        try:
            monkeypatch.setenv("HERMES_SPEECH_STT_API_KEY", "test-local-key")
            config = runtime.build_stt_provider_config(
                {
                    "stt_provider": "argmax_oss",
                    "stt_enabled": True,
                    "stt_base_url": f"http://{host}:{port}/v1",
                    "stt_transcriptions_path": "/audio/transcriptions",
                    "stt_language": "en",
                    "stt_prompt": "Prefer repo names verbatim.",
                    "stt_response_format": "verbose_json",
                    "stt_timestamp_granularities": ["segment"],
                    "stt_request_timeout_ms": 5_000,
                }
            )

            pcm16_bytes = b"\x01\x02\x03\x04\x05\x06\x07\x08"
            result = await runtime.transcribe_audio_turn(
                config,
                pcm16_bytes,
                sample_rate_hz=16_000,
                channels=1,
                model="tiny",
            )

            assert result.text == "Hello from Argmax local server"
            assert result.provider == "argmax_oss"
            assert result.model == "tiny"
            assert result.latency_ms >= 0
            assert captured["model"] == "tiny"
            assert captured["language"] == "en"
            assert captured["prompt"] == "Prefer repo names verbatim."
            assert captured["response_format"] == "verbose_json"
            assert captured["granularity"] == "segment"

            with wave.open(io.BytesIO(captured["wav_bytes"]), "rb") as wav_file:
                assert wav_file.getnchannels() == 1
                assert wav_file.getframerate() == 16_000
                assert wav_file.getsampwidth() == 2
                assert wav_file.readframes(wav_file.getnframes()) == pcm16_bytes
        finally:
            await runner.cleanup()

    asyncio.run(main())
