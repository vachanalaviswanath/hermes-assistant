from __future__ import annotations

import base64
import io
import math
import struct
import wave
from dataclasses import dataclass
from typing import Any, Protocol

TTS_CODEC = "pcm16"
TTS_CONTAINER = "wav"
TTS_MIME_TYPE = "audio/wav"

TTS_PLACEHOLDER_SAMPLE_RATE_HZ = 24000
TTS_PLACEHOLDER_CHANNELS = 1
TTS_PLACEHOLDER_SAMPLE_WIDTH_BYTES = 2
TTS_PLACEHOLDER_SEGMENT_MS = 90
TTS_PLACEHOLDER_GAP_MS = 30
TTS_PLACEHOLDER_MAX_SEGMENTS = 8
TTS_PLACEHOLDER_FREQUENCIES = (440, 554, 659, 523)


class SpeechGatewayTTSProvider(Protocol):
    """Provider contract for speech gateway TTS synthesis backends."""

    def synthesize(
        self,
        text: str,
        *,
        voice_profile: str = "default",
    ) -> "SpeechGatewayTTSResult":
        """Return audio chunks ready to map to tts.start/chunk/end messages."""


@dataclass(frozen=True)
class SpeechGatewayTTSChunk:
    audio_bytes: bytes
    duration_ms: int
    final: bool = False

    @property
    def byte_length(self) -> int:
        return len(self.audio_bytes)

    def audio_b64(self) -> str:
        return base64.b64encode(self.audio_bytes).decode("ascii")


@dataclass(frozen=True)
class SpeechGatewayTTSResult:
    sample_rate_hz: int
    channels: int
    chunks: tuple[SpeechGatewayTTSChunk, ...]
    codec: str = TTS_CODEC
    container: str = TTS_CONTAINER
    mime_type: str = TTS_MIME_TYPE
    placeholder: bool = False

    def __post_init__(self) -> None:
        if not self.chunks:
            raise ValueError("SpeechGatewayTTSResult requires at least one chunk")

    @property
    def chunk_count(self) -> int:
        return len(self.chunks)

    @property
    def total_duration_ms(self) -> int:
        return sum(max(0, chunk.duration_ms) for chunk in self.chunks)

    @property
    def total_byte_length(self) -> int:
        return sum(chunk.byte_length for chunk in self.chunks)

    def start_payload(self, *, turn_id: str, voice_profile: str) -> dict[str, Any]:
        return {
            "turn_id": turn_id,
            "voice_profile": voice_profile,
            "sample_rate_hz": self.sample_rate_hz,
            "codec": self.codec,
            "container": self.container,
            "mime_type": self.mime_type,
            "channels": self.channels,
            "chunk_count": self.chunk_count,
            "placeholder": self.placeholder,
        }

    def chunk_payloads(self, *, turn_id: str) -> list[dict[str, Any]]:
        payloads: list[dict[str, Any]] = []
        last_index = self.chunk_count - 1
        for index, chunk in enumerate(self.chunks, start=1):
            payloads.append(
                {
                    "turn_id": turn_id,
                    "seq": index,
                    "audio_b64": chunk.audio_b64(),
                    "sample_rate_hz": self.sample_rate_hz,
                    "codec": self.codec,
                    "container": self.container,
                    "mime_type": self.mime_type,
                    "channels": self.channels,
                    "duration_ms": max(0, chunk.duration_ms),
                    "byte_length": chunk.byte_length,
                    "final": chunk.final if index - 1 == last_index else False,
                    "placeholder": self.placeholder,
                }
            )
        if payloads:
            payloads[-1]["final"] = True
        return payloads

    def end_payload(self, *, turn_id: str) -> dict[str, Any]:
        return {
            "turn_id": turn_id,
            "duration_ms": self.total_duration_ms,
            "byte_length": self.total_byte_length,
            "chunk_count": self.chunk_count,
            "placeholder": self.placeholder,
        }


def build_tts_transport_messages(
    result: SpeechGatewayTTSResult,
    *,
    turn_id: str,
    voice_profile: str,
) -> list[tuple[str, dict[str, Any]]]:
    messages = [("tts.start", result.start_payload(turn_id=turn_id, voice_profile=voice_profile))]
    messages.extend(("tts.chunk", payload) for payload in result.chunk_payloads(turn_id=turn_id))
    messages.append(("tts.end", result.end_payload(turn_id=turn_id)))
    return messages


@dataclass(frozen=True)
class PlaceholderSpeechGatewayTTSProvider:
    sample_rate_hz: int = TTS_PLACEHOLDER_SAMPLE_RATE_HZ
    channels: int = TTS_PLACEHOLDER_CHANNELS
    sample_width_bytes: int = TTS_PLACEHOLDER_SAMPLE_WIDTH_BYTES
    segment_ms: int = TTS_PLACEHOLDER_SEGMENT_MS
    gap_ms: int = TTS_PLACEHOLDER_GAP_MS
    max_segments: int = TTS_PLACEHOLDER_MAX_SEGMENTS
    frequencies: tuple[int, ...] = TTS_PLACEHOLDER_FREQUENCIES
    amplitude: int = 12000

    def synthesize(
        self,
        text: str,
        *,
        voice_profile: str = "default",
    ) -> SpeechGatewayTTSResult:
        del voice_profile  # Reserved for real providers.
        normalized_text = normalize_tts_text(text)
        wav_bytes, duration_ms = self._build_placeholder_wav(normalized_text)
        return SpeechGatewayTTSResult(
            sample_rate_hz=self.sample_rate_hz,
            channels=self.channels,
            chunks=(SpeechGatewayTTSChunk(audio_bytes=wav_bytes, duration_ms=duration_ms, final=True),),
            placeholder=True,
        )

    def _build_placeholder_wav(self, normalized_text: str) -> tuple[bytes, int]:
        word_count = max(1, len(normalized_text.split()))
        segment_count = min(self.max_segments, word_count)
        tone_samples = max(1, int(self.sample_rate_hz * self.segment_ms / 1000))
        gap_samples = max(0, int(self.sample_rate_hz * self.gap_ms / 1000))
        fade_samples = max(1, int(self.sample_rate_hz * 0.005))
        seed = sum(ord(char) for char in normalized_text)

        pcm_frames = bytearray()
        for segment_index in range(segment_count):
            frequency = self.frequencies[(seed + (segment_index * 17)) % len(self.frequencies)]
            pcm_frames.extend(
                _render_placeholder_tone(
                    sample_rate_hz=self.sample_rate_hz,
                    tone_samples=tone_samples,
                    fade_samples=fade_samples,
                    frequency=frequency,
                    amplitude=self.amplitude,
                )
            )
            if segment_index < segment_count - 1 and gap_samples > 0:
                pcm_frames.extend(b"\x00\x00" * gap_samples)

        wav_bytes = _pcm_to_wav_bytes(
            pcm_frames=bytes(pcm_frames),
            sample_rate_hz=self.sample_rate_hz,
            channels=self.channels,
            sample_width_bytes=self.sample_width_bytes,
        )
        duration_ms = int((len(pcm_frames) / self.sample_width_bytes) * 1000 / self.sample_rate_hz)
        return wav_bytes, duration_ms


def build_placeholder_tts_result(
    text: str,
    *,
    sample_rate_hz: int = TTS_PLACEHOLDER_SAMPLE_RATE_HZ,
) -> SpeechGatewayTTSResult:
    provider = PlaceholderSpeechGatewayTTSProvider(sample_rate_hz=sample_rate_hz)
    return provider.synthesize(text)


def normalize_tts_text(text: str) -> str:
    return " ".join(str(text or "").split()) or "placeholder"


def _render_placeholder_tone(
    *,
    sample_rate_hz: int,
    tone_samples: int,
    fade_samples: int,
    frequency: int,
    amplitude: int,
) -> bytes:
    pcm_frames = bytearray()
    for sample_index in range(tone_samples):
        phase = (2.0 * math.pi * frequency * sample_index) / sample_rate_hz
        sample_value = math.sin(phase)
        envelope = min(
            1.0,
            sample_index / fade_samples,
            (tone_samples - sample_index - 1) / fade_samples if tone_samples > 1 else 1.0,
        )
        pcm_frames.extend(struct.pack("<h", int(amplitude * envelope * sample_value)))
    return bytes(pcm_frames)


def _pcm_to_wav_bytes(
    *,
    pcm_frames: bytes,
    sample_rate_hz: int,
    channels: int,
    sample_width_bytes: int,
) -> bytes:
    with io.BytesIO() as wav_buffer:
        with wave.open(wav_buffer, "wb") as wav_file:
            wav_file.setnchannels(channels)
            wav_file.setsampwidth(sample_width_bytes)
            wav_file.setframerate(sample_rate_hz)
            wav_file.writeframes(pcm_frames)
        return wav_buffer.getvalue()


__all__ = [
    "PlaceholderSpeechGatewayTTSProvider",
    "SpeechGatewayTTSChunk",
    "SpeechGatewayTTSProvider",
    "SpeechGatewayTTSResult",
    "TTS_CODEC",
    "TTS_CONTAINER",
    "TTS_MIME_TYPE",
    "TTS_PLACEHOLDER_CHANNELS",
    "TTS_PLACEHOLDER_FREQUENCIES",
    "TTS_PLACEHOLDER_GAP_MS",
    "TTS_PLACEHOLDER_MAX_SEGMENTS",
    "TTS_PLACEHOLDER_SAMPLE_RATE_HZ",
    "TTS_PLACEHOLDER_SAMPLE_WIDTH_BYTES",
    "TTS_PLACEHOLDER_SEGMENT_MS",
    "build_placeholder_tts_result",
    "build_tts_transport_messages",
    "normalize_tts_text",
]
