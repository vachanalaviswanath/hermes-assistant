from __future__ import annotations

import base64
import uuid
from dataclasses import dataclass, field
from typing import Any, Optional


DEFAULT_FRAME_MS = 20
DEFAULT_PARTIAL_EVERY_CHUNKS = 2


@dataclass(frozen=True, slots=True)
class BufferedAudioChunk:
    """A buffered client audio frame preserved for future STT/VAD integrations."""

    audio_b64: str
    seq: Optional[int] = None

    @property
    def audio_bytes_base64(self) -> int:
        return len(self.audio_b64)

    @property
    def decoded_audio_bytes(self) -> bytes:
        if not self.audio_b64:
            return b""
        return base64.b64decode(self.audio_b64)


@dataclass(frozen=True, slots=True)
class ChunkBufferObservation:
    """Result of ingesting one websocket audio.chunk payload."""

    vad_payload: dict[str, Any]
    partial_transcript_payload: Optional[dict[str, Any]]
    should_commit_turn: bool
    audio_chunk_count: int
    buffered_audio_chunk_count: int
    audio_bytes_base64: int
    buffered_audio_bytes_base64: int
    last_client_seq: Optional[int]


@dataclass(frozen=True, slots=True)
class TurnCommitResult:
    """Normalized payloads for the gateway's final-fast/final-refined/turn-ready contract."""

    turn_id: str
    transcript_text: str
    final_fast_payload: dict[str, Any]
    final_refined_payload: dict[str, Any]
    turn_ready_payload: dict[str, Any]
    committed_audio_chunks: tuple[BufferedAudioChunk, ...]
    committed_audio_chunk_count: int
    committed_audio_bytes_base64: int
    committed_audio_duration_ms: int
    speech_started_ms: int
    speech_ended_ms: int
    commit_ms: int

    @property
    def decoded_audio_bytes(self) -> bytes:
        return b"".join(chunk.decoded_audio_bytes for chunk in self.committed_audio_chunks)


@dataclass(frozen=True, slots=True)
class DebugTranscriptBundle:
    """Transcript payload bundle for debug.inject_transcript wiring."""

    turn_id: str
    partial_payload: Optional[dict[str, Any]] = None
    final_fast_payload: Optional[dict[str, Any]] = None
    final_refined_payload: Optional[dict[str, Any]] = None
    turn_ready_payload: Optional[dict[str, Any]] = None


@dataclass(slots=True)
class SpeechTurnBuffer:
    """Tracks buffered audio chunks and emits contract-stable helper payloads.

    The main gateway can use this as a drop-in state holder today, while later lanes can
    replace the skeleton transcript text with real STT/VAD decisions without changing the
    websocket event shapes.
    """

    frame_ms: int = DEFAULT_FRAME_MS
    partial_every_chunks: int = DEFAULT_PARTIAL_EVERY_CHUNKS
    audio_chunk_count: int = 0
    audio_bytes_base64: int = 0
    buffered_audio_chunk_count: int = 0
    buffered_audio_bytes_base64: int = 0
    last_committed_audio_chunk_count: int = 0
    last_committed_audio_bytes_base64: int = 0
    last_client_seq: Optional[int] = None
    _buffered_chunks: list[BufferedAudioChunk] = field(default_factory=list)

    @property
    def buffered_chunks(self) -> tuple[BufferedAudioChunk, ...]:
        return tuple(self._buffered_chunks)

    def observe_audio_chunk(self, audio_b64: str, *, seq: Any = None) -> ChunkBufferObservation:
        normalized_audio_b64 = str(audio_b64 or "")
        normalized_seq = _normalize_optional_int(seq)
        if normalized_seq is not None:
            self.last_client_seq = normalized_seq

        self.audio_chunk_count += 1
        self.audio_bytes_base64 += len(normalized_audio_b64)

        is_speech = bool(normalized_audio_b64)
        if is_speech:
            self._buffered_chunks.append(BufferedAudioChunk(audio_b64=normalized_audio_b64, seq=self.last_client_seq))
            self.buffered_audio_chunk_count += 1
            self.buffered_audio_bytes_base64 += len(normalized_audio_b64)

        vad_payload = {
            "state": "speech" if is_speech else "silence",
            "speech_ms": self.audio_chunk_count * self.frame_ms,
            "silence_ms": 0 if is_speech else self.frame_ms,
        }

        partial_payload: Optional[dict[str, Any]] = None
        if is_speech and self.partial_every_chunks > 0 and self.buffered_audio_chunk_count % self.partial_every_chunks == 0:
            partial_payload = {
                "text": f"Buffered {self.buffered_audio_chunk_count} audio chunks…",
                "audio_chunk_count": self.buffered_audio_chunk_count,
            }

        return ChunkBufferObservation(
            vad_payload=vad_payload,
            partial_transcript_payload=partial_payload,
            should_commit_turn=not is_speech and self.buffered_audio_chunk_count > 0,
            audio_chunk_count=self.audio_chunk_count,
            buffered_audio_chunk_count=self.buffered_audio_chunk_count,
            audio_bytes_base64=self.audio_bytes_base64,
            buffered_audio_bytes_base64=self.buffered_audio_bytes_base64,
            last_client_seq=self.last_client_seq,
        )

    def commit_buffered_turn(
        self,
        *,
        started_at_ms: int,
        commit_ms: int,
        stt_fast_model: str,
        stt_refined_model: str,
        turn_id: Optional[str] = None,
        transcript_text: Optional[str] = None,
    ) -> TurnCommitResult:
        if self.buffered_audio_chunk_count <= 0:
            raise ValueError("Cannot commit a turn with no buffered audio chunks")

        resolved_turn_id = str(turn_id or _generate_turn_id())
        self.last_committed_audio_chunk_count = self.buffered_audio_chunk_count
        self.last_committed_audio_bytes_base64 = self.buffered_audio_bytes_base64
        committed_audio_chunks = tuple(self._buffered_chunks)
        transcript_text = normalized_transcript_text(
            transcript_text,
            last_committed_audio_chunk_count=self.last_committed_audio_chunk_count,
            audio_chunk_count=self.audio_chunk_count,
        )
        audio_duration_ms = committed_audio_duration_ms(
            self.last_committed_audio_chunk_count,
            frame_ms=self.frame_ms,
        )
        speech_started_ms = max(int(started_at_ms), int(commit_ms) - audio_duration_ms)

        final_fast_payload = {
            "turn_id": resolved_turn_id,
            "text": transcript_text,
            "latency_ms": 0,
            "audio_chunk_count": self.last_committed_audio_chunk_count,
        }
        final_refined_payload = {
            "turn_id": resolved_turn_id,
            "text": transcript_text,
            "latency_ms": 0,
            "stt_fast_model": str(stt_fast_model),
            "stt_refined_model": str(stt_refined_model),
            "audio_chunk_count": self.last_committed_audio_chunk_count,
        }
        turn_ready_payload = {
            "turn_id": resolved_turn_id,
            "final_text": transcript_text,
            "audio_chunk_count": self.last_committed_audio_chunk_count,
            "audio_bytes_base64": self.last_committed_audio_bytes_base64,
            "audio_duration_ms": audio_duration_ms,
            "vad_timing": {
                "speech_started_ms": speech_started_ms,
                "speech_ended_ms": int(commit_ms),
                "commit_ms": int(commit_ms),
            },
        }

        self._buffered_chunks.clear()
        self.buffered_audio_chunk_count = 0
        self.buffered_audio_bytes_base64 = 0

        return TurnCommitResult(
            turn_id=resolved_turn_id,
            transcript_text=transcript_text,
            final_fast_payload=final_fast_payload,
            final_refined_payload=final_refined_payload,
            turn_ready_payload=turn_ready_payload,
            committed_audio_chunks=committed_audio_chunks,
            committed_audio_chunk_count=self.last_committed_audio_chunk_count,
            committed_audio_bytes_base64=self.last_committed_audio_bytes_base64,
            committed_audio_duration_ms=audio_duration_ms,
            speech_started_ms=speech_started_ms,
            speech_ended_ms=int(commit_ms),
            commit_ms=int(commit_ms),
        )


def skeleton_transcript_text(
    last_committed_audio_chunk_count: int,
    audio_chunk_count: int,
) -> str:
    if int(last_committed_audio_chunk_count) > 0:
        return f"Skeleton transcript from {int(last_committed_audio_chunk_count)} buffered audio chunks."
    if int(audio_chunk_count) > 0:
        return f"Skeleton transcript pending STT integration from {int(audio_chunk_count)} audio chunks."
    return "No audio buffered yet."


def normalized_transcript_text(
    transcript_text: Optional[str],
    *,
    last_committed_audio_chunk_count: int,
    audio_chunk_count: int,
) -> str:
    normalized = str(transcript_text or "").strip()
    if normalized:
        return normalized
    return skeleton_transcript_text(last_committed_audio_chunk_count, audio_chunk_count)


def committed_audio_duration_ms(last_committed_audio_chunk_count: int, *, frame_ms: int) -> int:
    return max(0, int(last_committed_audio_chunk_count) * max(0, int(frame_ms)))


def build_debug_transcript_bundle(
    text: str,
    *,
    started_at_ms: int,
    commit_ms: int,
    stt_fast_model: str,
    stt_refined_model: str,
    turn_id: Optional[str] = None,
    is_final: bool = True,
) -> DebugTranscriptBundle:
    normalized_text = str(text or "").strip()
    if not normalized_text:
        raise ValueError("debug.inject_transcript requires non-empty payload.text")

    resolved_turn_id = str(turn_id or _generate_turn_id())
    if not is_final:
        return DebugTranscriptBundle(
            turn_id=resolved_turn_id,
            partial_payload={
                "turn_id": resolved_turn_id,
                "text": normalized_text,
                "latency_ms": 0,
                "debug_injected": True,
            },
        )

    final_fast_payload = {
        "turn_id": resolved_turn_id,
        "text": normalized_text,
        "latency_ms": 0,
        "debug_injected": True,
    }
    final_refined_payload = {
        "turn_id": resolved_turn_id,
        "text": normalized_text,
        "latency_ms": 0,
        "debug_injected": True,
        "stt_fast_model": str(stt_fast_model),
        "stt_refined_model": str(stt_refined_model),
    }
    turn_ready_payload = {
        "turn_id": resolved_turn_id,
        "final_text": normalized_text,
        "debug_injected": True,
        "vad_timing": {
            "speech_started_ms": int(started_at_ms),
            "speech_ended_ms": int(commit_ms),
            "commit_ms": int(commit_ms),
        },
    }
    return DebugTranscriptBundle(
        turn_id=resolved_turn_id,
        final_fast_payload=final_fast_payload,
        final_refined_payload=final_refined_payload,
        turn_ready_payload=turn_ready_payload,
    )


def _generate_turn_id() -> str:
    return f"turn_{uuid.uuid4().hex[:12]}"


def _normalize_optional_int(value: Any) -> Optional[int]:
    if value is None:
        return None
    try:
        return int(value)
    except (TypeError, ValueError):
        return None
