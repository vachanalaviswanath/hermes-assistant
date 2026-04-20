import base64
import io
import wave

import pytest

from scripts.unified_speech_gateway_tts import (
    PlaceholderSpeechGatewayTTSProvider,
    SpeechGatewayTTSChunk,
    SpeechGatewayTTSResult,
    TTS_PLACEHOLDER_CHANNELS,
    TTS_PLACEHOLDER_SAMPLE_RATE_HZ,
    TTS_PLACEHOLDER_SAMPLE_WIDTH_BYTES,
    build_placeholder_tts_result,
    build_tts_transport_messages,
    normalize_tts_text,
)


def test_placeholder_tts_provider_is_deterministic_for_normalized_text():
    provider = PlaceholderSpeechGatewayTTSProvider()

    first = provider.synthesize("  Hermes   reply text  ")
    second = provider.synthesize("Hermes reply text")

    assert normalize_tts_text("  Hermes   reply text  ") == "Hermes reply text"
    assert first == second
    assert first.chunk_count == 1
    assert first.placeholder is True
    assert first.total_duration_ms > 0
    assert first.total_byte_length == first.chunks[0].byte_length


def test_build_tts_transport_messages_matches_gateway_contract():
    result = build_placeholder_tts_result("Hermes reply text")

    messages = build_tts_transport_messages(
        result,
        turn_id="turn_123",
        voice_profile="default",
    )

    assert [message_type for message_type, _ in messages] == ["tts.start", "tts.chunk", "tts.end"]

    start_payload = messages[0][1]
    chunk_payload = messages[1][1]
    end_payload = messages[2][1]

    assert start_payload == {
        "turn_id": "turn_123",
        "voice_profile": "default",
        "sample_rate_hz": TTS_PLACEHOLDER_SAMPLE_RATE_HZ,
        "codec": "pcm16",
        "container": "wav",
        "mime_type": "audio/wav",
        "channels": TTS_PLACEHOLDER_CHANNELS,
        "chunk_count": 1,
        "placeholder": True,
    }
    assert chunk_payload["turn_id"] == "turn_123"
    assert chunk_payload["seq"] == 1
    assert chunk_payload["sample_rate_hz"] == TTS_PLACEHOLDER_SAMPLE_RATE_HZ
    assert chunk_payload["codec"] == "pcm16"
    assert chunk_payload["container"] == "wav"
    assert chunk_payload["mime_type"] == "audio/wav"
    assert chunk_payload["channels"] == TTS_PLACEHOLDER_CHANNELS
    assert chunk_payload["duration_ms"] == result.total_duration_ms
    assert chunk_payload["byte_length"] == result.total_byte_length
    assert chunk_payload["final"] is True
    assert chunk_payload["placeholder"] is True

    wav_bytes = base64.b64decode(chunk_payload["audio_b64"])
    assert len(wav_bytes) == chunk_payload["byte_length"]
    with wave.open(io.BytesIO(wav_bytes), "rb") as wav_file:
        assert wav_file.getnchannels() == TTS_PLACEHOLDER_CHANNELS
        assert wav_file.getframerate() == TTS_PLACEHOLDER_SAMPLE_RATE_HZ
        assert wav_file.getsampwidth() == TTS_PLACEHOLDER_SAMPLE_WIDTH_BYTES
        assert wav_file.getnframes() > 0

    assert end_payload == {
        "turn_id": "turn_123",
        "duration_ms": result.total_duration_ms,
        "byte_length": result.total_byte_length,
        "chunk_count": 1,
        "placeholder": True,
    }


def test_transport_messages_support_multi_chunk_provider_results():
    result = SpeechGatewayTTSResult(
        sample_rate_hz=16000,
        channels=1,
        chunks=(
            SpeechGatewayTTSChunk(audio_bytes=b"chunk-1", duration_ms=120),
            SpeechGatewayTTSChunk(audio_bytes=b"chunk-2", duration_ms=80, final=True),
        ),
    )

    messages = build_tts_transport_messages(
        result,
        turn_id="turn_multi",
        voice_profile="narrator",
    )

    assert [message_type for message_type, _ in messages] == ["tts.start", "tts.chunk", "tts.chunk", "tts.end"]
    assert messages[0][1]["chunk_count"] == 2
    assert messages[1][1]["seq"] == 1
    assert messages[1][1]["final"] is False
    assert messages[2][1]["seq"] == 2
    assert messages[2][1]["final"] is True
    assert messages[3][1] == {
        "turn_id": "turn_multi",
        "duration_ms": 200,
        "byte_length": len(b"chunk-1chunk-2"),
        "chunk_count": 2,
        "placeholder": False,
    }


def test_tts_result_requires_at_least_one_chunk():
    with pytest.raises(ValueError, match="at least one chunk"):
        SpeechGatewayTTSResult(sample_rate_hz=16000, channels=1, chunks=())
