from __future__ import annotations

import base64
import io
import json
import logging
import math
import os
import struct
import time
import uuid
import wave
from dataclasses import dataclass, field
from typing import Any, Callable, Dict, Optional

from aiohttp import WSMsgType, web
from scripts.unified_speech_gateway_tts import (
    PlaceholderSpeechGatewayTTSProvider,
    build_tts_transport_messages,
)
from scripts.unified_speech_gateway_tts_runtime import (
    PUBLIC_TTS_CONFIG_KEYS,
    build_tts_provider_config,
    build_tts_runtime_status_payload,
    default_public_tts_gateway_config,
    synthesize_tts_with_fallback,
)
from scripts.unified_speech_gateway_stt_runtime import (
    PUBLIC_STT_CONFIG_KEYS,
    build_stt_provider_config,
    build_stt_runtime_status_payload,
    default_public_stt_gateway_config,
    transcribe_audio_turn,
)
from scripts.unified_speech_gateway_stt_helpers import (
    SpeechTurnBuffer,
    build_debug_transcript_bundle,
)

logger = logging.getLogger("unified-speech-gateway")

_SPEECH_GATEWAY_STATE_KEY = web.AppKey("speech_gateway_state", object)
_SPEECH_GATEWAY_AUTH_KEY = web.AppKey("speech_gateway_authorize", object)

DEFAULT_MODELS = {
    "vad": os.getenv("HERMES_SPEECH_VAD_MODEL", "vad-default"),
    "stt_fast": os.getenv("HERMES_SPEECH_STT_FAST_MODEL", "stt-fast-v1"),
    "stt_refined": os.getenv("HERMES_SPEECH_STT_REFINED_MODEL", "stt-refined-v1"),
    "tts": os.getenv("HERMES_SPEECH_TTS_MODEL", "tts-default-v1"),
}

DEFAULT_MODEL_STATES = {
    "vad": os.getenv("HERMES_SPEECH_VAD_STATE", "loaded"),
    "stt_fast": os.getenv("HERMES_SPEECH_STT_FAST_STATE", "loaded"),
    "stt_refined": os.getenv("HERMES_SPEECH_STT_REFINED_STATE", "loaded"),
    "tts": os.getenv("HERMES_SPEECH_TTS_STATE", "warming"),
}

DEFAULT_STT_RUNTIME_CONFIG = default_public_stt_gateway_config()
DEFAULT_TTS_RUNTIME_CONFIG = default_public_tts_gateway_config()

DEFAULT_CONFIG = {
    "session_timeout_ms": int(os.getenv("HERMES_SPEECH_SESSION_TIMEOUT_MS", "1800000")),
    "debug_vad": os.getenv("HERMES_SPEECH_DEBUG_VAD", "true").strip().lower() not in {"0", "false", "no", "off"},
    "phone_pre_gate_enabled": os.getenv("HERMES_SPEECH_PHONE_PRE_GATE", "true").strip().lower() not in {"0", "false", "no", "off"},
    "partial_transcript_echo": os.getenv("HERMES_SPEECH_PARTIAL_TRANSCRIPT_ECHO", "false").strip().lower() not in {"0", "false", "no", "off"},
    "max_debug_events": int(os.getenv("HERMES_SPEECH_MAX_DEBUG_EVENTS", "50")),
    **DEFAULT_STT_RUNTIME_CONFIG,
    **DEFAULT_TTS_RUNTIME_CONFIG,
}

ALLOWED_CONFIG_UPDATES = {
    "debug_vad",
    "phone_pre_gate_enabled",
    "partial_transcript_echo",
    "session_timeout_ms",
    *PUBLIC_STT_CONFIG_KEYS,
    *PUBLIC_TTS_CONFIG_KEYS,
}

ACTIVE_SESSION_STATES = {
    "starting",
    "listening",
    "capturing",
    "processing",
    "ready",
    "speaking",
    "interrupted",
}

TTS_PLACEHOLDER_SAMPLE_RATE_HZ = 24000
TTS_PLACEHOLDER_CHANNELS = 1
TTS_PLACEHOLDER_SAMPLE_WIDTH_BYTES = 2
TTS_PLACEHOLDER_SEGMENT_MS = 90
TTS_PLACEHOLDER_GAP_MS = 30
TTS_PLACEHOLDER_MAX_SEGMENTS = 8
TTS_PLACEHOLDER_FREQUENCIES = (440, 554, 659, 523)


class SpeechGatewayProtocolError(ValueError):
    """Raised when a speech gateway envelope is invalid."""


@dataclass
class UnifiedSpeechSession:
    voice_session_id: str
    conversation_id: str
    device_id: str
    app_version: str
    requested_modes: Dict[str, Any]
    audio: Dict[str, Any]
    started_at_ms: int = field(default_factory=lambda: int(time.time() * 1000))
    updated_at_ms: int = field(default_factory=lambda: int(time.time() * 1000))
    stopped_at_ms: Optional[int] = None
    state: str = "starting"
    state_reason: Optional[str] = None
    hold_to_talk_active: bool = False
    interrupted: bool = False
    audio_chunk_count: int = 0
    audio_bytes_base64: int = 0
    buffered_audio_chunk_count: int = 0
    buffered_audio_bytes_base64: int = 0
    last_committed_audio_chunk_count: int = 0
    last_committed_audio_bytes_base64: int = 0
    last_client_seq: Optional[int] = None
    last_turn_id: Optional[str] = None
    tts_request_count: int = 0
    tts_chunk_count: int = 0
    websocket_connection_id: Optional[str] = None
    websocket_connected_at_ms: Optional[int] = None
    websocket_disconnected_at_ms: Optional[int] = None
    turn_buffer: SpeechTurnBuffer = field(default_factory=SpeechTurnBuffer)
    event_log: list[Dict[str, Any]] = field(default_factory=list)

    def transition_state(
        self,
        state: str,
        *,
        reason: Optional[str] = None,
        timestamp_ms: Optional[int] = None,
    ) -> None:
        self.state = str(state)
        self.state_reason = str(reason) if reason else None
        self.updated_at_ms = int(timestamp_ms or time.time() * 1000)

    def attach_websocket(self, connection_id: str) -> None:
        now_ms = int(time.time() * 1000)
        self.websocket_connection_id = str(connection_id)
        self.websocket_connected_at_ms = now_ms
        self.websocket_disconnected_at_ms = None
        self.updated_at_ms = now_ms

    def detach_websocket(self, *, reason: str) -> None:
        now_ms = int(time.time() * 1000)
        self.websocket_disconnected_at_ms = now_ms
        self.updated_at_ms = now_ms
        if self.state != "stopped":
            self.transition_state("disconnected", reason=reason, timestamp_ms=now_ms)

    @property
    def websocket_connected(self) -> bool:
        return self.websocket_connected_at_ms is not None and self.websocket_disconnected_at_ms is None

    @property
    def is_active(self) -> bool:
        return self.state in ACTIVE_SESSION_STATES

    def record_event(
        self,
        *,
        direction: str,
        event_type: str,
        payload: Dict[str, Any],
        turn_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        envelope = build_session_message_envelope(
            event_type,
            payload,
            voice_session_id=self.voice_session_id,
            turn_id=turn_id,
        )
        self.updated_at_ms = envelope["timestamp_ms"]
        self.event_log.append({"direction": direction, **envelope})
        return envelope


@dataclass
class UnifiedSpeechGateway:
    models: Dict[str, str] = field(default_factory=lambda: dict(DEFAULT_MODELS))
    model_states: Dict[str, str] = field(default_factory=lambda: dict(DEFAULT_MODEL_STATES))
    config: Dict[str, Any] = field(default_factory=lambda: dict(DEFAULT_CONFIG))
    sessions: Dict[str, UnifiedSpeechSession] = field(default_factory=dict)
    warmup_requests: int = 0
    last_warmup_at_ms: Optional[int] = None
    stt_runtime_last_success_at_ms: Optional[int] = None
    stt_runtime_last_failure_at_ms: Optional[int] = None
    stt_runtime_last_error: Optional[str] = None
    tts_runtime_last_success_at_ms: Optional[int] = None
    tts_runtime_last_failure_at_ms: Optional[int] = None
    tts_runtime_last_error: Optional[str] = None

    def is_ready(self) -> bool:
        return all(str(state).lower() not in {"missing", "error", "failed"} for state in self.model_states.values())

    def stt_provider_config(self):
        return build_stt_provider_config(self.config)

    def stt_runtime_payload(self) -> Dict[str, Any]:
        return build_stt_runtime_status_payload(
            self.stt_provider_config(),
            last_success_at_ms=self.stt_runtime_last_success_at_ms,
            last_failure_at_ms=self.stt_runtime_last_failure_at_ms,
            last_error=self.stt_runtime_last_error,
        )

    def tts_provider_config(self):
        return build_tts_provider_config(self.config)

    def tts_runtime_payload(self) -> Dict[str, Any]:
        return build_tts_runtime_status_payload(
            self.tts_provider_config(),
            last_success_at_ms=self.tts_runtime_last_success_at_ms,
            last_failure_at_ms=self.tts_runtime_last_failure_at_ms,
            last_error=self.tts_runtime_last_error,
        )

    def mark_stt_runtime_success(self) -> None:
        self.stt_runtime_last_success_at_ms = _now_ms()
        self.stt_runtime_last_failure_at_ms = None
        self.stt_runtime_last_error = None

    def mark_stt_runtime_failure(self, message: str) -> None:
        self.stt_runtime_last_failure_at_ms = _now_ms()
        self.stt_runtime_last_error = str(message)

    def mark_tts_runtime_success(self) -> None:
        self.tts_runtime_last_success_at_ms = _now_ms()
        self.tts_runtime_last_failure_at_ms = None
        self.tts_runtime_last_error = None

    def mark_tts_runtime_failure(self, message: str) -> None:
        self.tts_runtime_last_failure_at_ms = _now_ms()
        self.tts_runtime_last_error = str(message)

    def health_payload(self) -> Dict[str, Any]:
        return {
            "status": "ok",
            "ready": self.is_ready(),
            "active_sessions": sum(1 for session in self.sessions.values() if session.is_active),
            "last_warmup_at_ms": self.last_warmup_at_ms,
            "stt_runtime_status": self.stt_runtime_payload()["status"],
            "tts_runtime_status": self.tts_runtime_payload()["status"],
        }

    def ready_payload(self) -> Dict[str, Any]:
        return {
            "ready": self.is_ready(),
            "models": dict(self.model_states),
            "stt_runtime": self.stt_runtime_payload(),
            "tts_runtime": self.tts_runtime_payload(),
        }

    def models_payload(self) -> Dict[str, Any]:
        return {
            "models": dict(self.models),
            "states": dict(self.model_states),
            "stt_runtime": self.stt_runtime_payload(),
            "tts_runtime": self.tts_runtime_payload(),
            "supported_features": [
                "websocket_session",
                "http_control",
                "skeleton_transcripts",
                "runtime_transcripts",
                "skeleton_tts",
                "simulated_audio_turn_commit",
                "simulated_tts_audio",
                "session_ping",
                "debug_transcript_injection",
                "stt_runtime_bootstrap",
                "tts_runtime_bootstrap",
            ],
        }

    def config_payload(self) -> Dict[str, Any]:
        return {
            "config": dict(self.config),
            "models": dict(self.models),
            "stt_runtime": self.stt_runtime_payload(),
            "tts_runtime": self.tts_runtime_payload(),
        }

    def update_config(self, updates: Dict[str, Any]) -> Dict[str, Any]:
        normalized_updates = {key: value for key, value in updates.items() if key in ALLOWED_CONFIG_UPDATES}
        self.config.update(normalized_updates)
        if any(key in PUBLIC_STT_CONFIG_KEYS for key in normalized_updates):
            self.stt_runtime_last_success_at_ms = None
            self.stt_runtime_last_failure_at_ms = None
            self.stt_runtime_last_error = None
        if any(key in PUBLIC_TTS_CONFIG_KEYS for key in normalized_updates):
            self.tts_runtime_last_success_at_ms = None
            self.tts_runtime_last_failure_at_ms = None
            self.tts_runtime_last_error = None
        return dict(self.config)

    def create_session(self, payload: Dict[str, Any]) -> UnifiedSpeechSession:
        voice_session_id = f"vs_{uuid.uuid4().hex}"
        session = UnifiedSpeechSession(
            voice_session_id=voice_session_id,
            conversation_id=str(payload.get("conversation_id") or "ios-app-hermes"),
            device_id=str(payload.get("device_id") or "unknown-device"),
            app_version=str(payload.get("app_version") or "unknown"),
            requested_modes=dict(payload.get("requested_modes") or {}),
            audio=dict(payload.get("audio") or {}),
        )
        self.sessions[voice_session_id] = session
        return session

    def get_session(self, voice_session_id: str) -> Optional[UnifiedSpeechSession]:
        return self.sessions.get(voice_session_id)

    def stop_session(self, session: UnifiedSpeechSession, *, reason: str) -> None:
        session.stopped_at_ms = int(time.time() * 1000)
        session.transition_state("stopped", reason=reason, timestamp_ms=session.stopped_at_ms)
        session.record_event(direction="outbound", event_type="session.stopped", payload={"reason": reason})

    def warmup(self) -> Dict[str, Any]:
        self.warmup_requests += 1
        self.last_warmup_at_ms = int(time.time() * 1000)
        self.model_states = {key: "loaded" for key in self.model_states}
        return {
            "status": "warming",
            "accepted": True,
            "warmup_requests": self.warmup_requests,
            "models": dict(self.model_states),
        }

    def debug_payload(self, session: UnifiedSpeechSession) -> Dict[str, Any]:
        return {
            "voice_session_id": session.voice_session_id,
            "conversation_id": session.conversation_id,
            "device_id": session.device_id,
            "app_version": session.app_version,
            "state": session.state,
            "state_reason": session.state_reason,
            "started_at_ms": session.started_at_ms,
            "updated_at_ms": session.updated_at_ms,
            "stopped_at_ms": session.stopped_at_ms,
            "requested_modes": dict(session.requested_modes),
            "audio": dict(session.audio),
            "connection": {
                "websocket_connected": session.websocket_connected,
                "websocket_connection_id": session.websocket_connection_id,
                "websocket_connected_at_ms": session.websocket_connected_at_ms,
                "websocket_disconnected_at_ms": session.websocket_disconnected_at_ms,
            },
            "metrics": {
                "audio_chunk_count": session.audio_chunk_count,
                "audio_bytes_base64": session.audio_bytes_base64,
                "buffered_audio_chunk_count": session.buffered_audio_chunk_count,
                "buffered_audio_bytes_base64": session.buffered_audio_bytes_base64,
                "last_committed_audio_chunk_count": session.last_committed_audio_chunk_count,
                "last_committed_audio_bytes_base64": session.last_committed_audio_bytes_base64,
                "last_client_seq": session.last_client_seq,
                "hold_to_talk_active": session.hold_to_talk_active,
                "interrupted": session.interrupted,
                "last_turn_id": session.last_turn_id,
                "tts_request_count": session.tts_request_count,
                "tts_chunk_count": session.tts_chunk_count,
            },
            "events": list(session.event_log),
        }


AuthorizeFn = Callable[[web.Request], bool]


def _now_ms() -> int:
    return int(time.time() * 1000)


def build_session_message_envelope(
    event_type: str,
    payload: Optional[Dict[str, Any]] = None,
    *,
    voice_session_id: Optional[str] = None,
    turn_id: Optional[str] = None,
    timestamp_ms: Optional[int] = None,
) -> Dict[str, Any]:
    if not isinstance(event_type, str) or not event_type.strip():
        raise SpeechGatewayProtocolError("Envelope field 'type' is required")
    if payload is None:
        payload = {}
    if not isinstance(payload, dict):
        raise SpeechGatewayProtocolError("Envelope field 'payload' must be an object")

    envelope: Dict[str, Any] = {
        "type": event_type.strip(),
        "timestamp_ms": int(timestamp_ms or _now_ms()),
        "payload": payload,
    }
    if voice_session_id:
        envelope["voice_session_id"] = str(voice_session_id)
    if turn_id:
        envelope["turn_id"] = str(turn_id)
    return envelope


def parse_session_message_envelope(raw: Dict[str, Any]) -> Dict[str, Any]:
    if not isinstance(raw, dict):
        raise SpeechGatewayProtocolError("WebSocket payload must be a JSON object")
    return build_session_message_envelope(
        str(raw.get("type") or ""),
        raw.get("payload") if "payload" in raw else {},
        voice_session_id=str(raw.get("voice_session_id") or "") or None,
        turn_id=str(raw.get("turn_id") or "") or None,
        timestamp_ms=int(raw.get("timestamp_ms") or _now_ms()),
    )


def get_unified_speech_gateway(app: web.Application) -> UnifiedSpeechGateway:
    gateway = app.get(_SPEECH_GATEWAY_STATE_KEY)
    if gateway is None:
        gateway = UnifiedSpeechGateway()
        app[_SPEECH_GATEWAY_STATE_KEY] = gateway
    return gateway


def _is_ws_message_authorized(request: web.Request) -> bool:
    authorize = request.app.get(_SPEECH_GATEWAY_AUTH_KEY)
    if authorize is None:
        return True
    return bool(authorize(request))


async def _ws_send(
    ws: web.WebSocketResponse,
    session: Optional[UnifiedSpeechSession],
    event_type: str,
    payload: Dict[str, Any],
    *,
    turn_id: Optional[str] = None,
) -> None:
    envelope = build_session_message_envelope(
        event_type,
        payload,
        voice_session_id=session.voice_session_id if session else None,
        turn_id=turn_id,
    )
    if session is not None:
        session.record_event(direction="outbound", event_type=event_type, payload=payload, turn_id=turn_id)
        max_debug_events = max(1, int(DEFAULT_CONFIG["max_debug_events"]))
        if len(session.event_log) > max_debug_events:
            session.event_log[:] = session.event_log[-max_debug_events:]
    await ws.send_json(envelope)


async def _ws_send_error(
    ws: web.WebSocketResponse,
    session: Optional[UnifiedSpeechSession],
    *,
    code: str,
    message: str,
    recoverable: bool,
) -> None:
    await _ws_send(
        ws,
        session,
        "error",
        {
            "code": code,
            "message": message,
            "recoverable": recoverable,
        },
    )


def _trim_session_log(session: UnifiedSpeechSession, gateway: UnifiedSpeechGateway) -> None:
    max_debug_events = max(1, int(gateway.config.get("max_debug_events", DEFAULT_CONFIG["max_debug_events"])))
    if len(session.event_log) > max_debug_events:
        session.event_log[:] = session.event_log[-max_debug_events:]


def _skeleton_transcript_text(session: UnifiedSpeechSession) -> str:
    if session.last_committed_audio_chunk_count > 0:
        return f"Skeleton transcript from {session.last_committed_audio_chunk_count} buffered audio chunks."
    if session.audio_chunk_count > 0:
        return f"Skeleton transcript pending STT integration from {session.audio_chunk_count} audio chunks."
    return "No audio buffered yet."


def _committed_audio_duration_ms(session: UnifiedSpeechSession) -> int:
    frame_ms = int(session.audio.get("frame_ms") or 20)
    return max(0, session.last_committed_audio_chunk_count * frame_ms)


def _buffered_turn_audio_bytes(session: UnifiedSpeechSession) -> bytes:
    return b"".join(chunk.decoded_audio_bytes for chunk in session.turn_buffer.buffered_chunks)


def _resolve_stt_runtime_model_name(gateway: UnifiedSpeechGateway) -> str:
    configured_model = str(gateway.models.get("stt_fast") or gateway.models.get("stt_refined") or "whisper-1")
    normalized_model = configured_model.strip()
    provider = gateway.stt_provider_config().provider
    if provider == "argmax_oss" and normalized_model in {"", "stt-fast-v1", "stt-refined-v1", "whisper-1"}:
        return "openai_whisper-tiny"
    return normalized_model or "whisper-1"


async def _resolve_runtime_transcript_text(
    session: UnifiedSpeechSession,
    gateway: UnifiedSpeechGateway,
) -> Optional[str]:
    provider_config = gateway.stt_provider_config()
    if not provider_config.remote_enabled:
        return None

    audio_bytes = _buffered_turn_audio_bytes(session)
    if not audio_bytes:
        return None

    sample_rate_hz = int(session.audio.get("sample_rate_hz") or 16000)
    channels = int(session.audio.get("channels") or 1)
    model = _resolve_stt_runtime_model_name(gateway)
    try:
        result = await transcribe_audio_turn(
            provider_config,
            audio_bytes,
            sample_rate_hz=sample_rate_hz,
            channels=channels,
            model=model,
        )
    except Exception as exc:
        gateway.mark_stt_runtime_failure(str(exc))
        session.record_event(
            direction="system",
            event_type="stt.runtime.error",
            payload={
                "provider": provider_config.provider,
                "message": str(exc),
                "fallback": "skeleton_transcript",
            },
        )
        return None

    gateway.mark_stt_runtime_success()
    session.record_event(
        direction="system",
        event_type="stt.runtime.transcription",
        payload={
            "provider": result.provider,
            "model": result.model,
            "latency_ms": result.latency_ms,
            "text_preview": result.text[:160],
        },
    )
    return result.text


def _build_placeholder_tts_wav(text: str, *, sample_rate_hz: int = TTS_PLACEHOLDER_SAMPLE_RATE_HZ) -> tuple[bytes, int]:
    normalized_text = " ".join(str(text or "").split()) or "placeholder"
    word_count = max(1, len(normalized_text.split()))
    segment_count = min(TTS_PLACEHOLDER_MAX_SEGMENTS, word_count)
    tone_samples = max(1, int(sample_rate_hz * TTS_PLACEHOLDER_SEGMENT_MS / 1000))
    gap_samples = max(0, int(sample_rate_hz * TTS_PLACEHOLDER_GAP_MS / 1000))
    fade_samples = max(1, int(sample_rate_hz * 0.005))
    seed = sum(ord(char) for char in normalized_text)

    pcm_frames = bytearray()
    amplitude = 12000

    for segment_index in range(segment_count):
        frequency_offset = (seed + (segment_index * 17)) % len(TTS_PLACEHOLDER_FREQUENCIES)
        frequency = TTS_PLACEHOLDER_FREQUENCIES[frequency_offset]
        for sample_index in range(tone_samples):
            phase = (2.0 * math.pi * frequency * sample_index) / sample_rate_hz
            sample_value = math.sin(phase)
            envelope = min(
                1.0,
                sample_index / fade_samples,
                (tone_samples - sample_index - 1) / fade_samples if tone_samples > 1 else 1.0,
            )
            pcm_frames.extend(struct.pack("<h", int(amplitude * envelope * sample_value)))
        if segment_index < segment_count - 1 and gap_samples > 0:
            pcm_frames.extend(b"\x00\x00" * gap_samples)

    with io.BytesIO() as wav_buffer:
        with wave.open(wav_buffer, "wb") as wav_file:
            wav_file.setnchannels(TTS_PLACEHOLDER_CHANNELS)
            wav_file.setsampwidth(TTS_PLACEHOLDER_SAMPLE_WIDTH_BYTES)
            wav_file.setframerate(sample_rate_hz)
            wav_file.writeframes(bytes(pcm_frames))
        wav_bytes = wav_buffer.getvalue()

    duration_ms = int((len(pcm_frames) / TTS_PLACEHOLDER_SAMPLE_WIDTH_BYTES) * 1000 / sample_rate_hz)
    return wav_bytes, duration_ms


async def _emit_buffered_turn_ready(
    ws: web.WebSocketResponse,
    session: UnifiedSpeechSession,
    gateway: UnifiedSpeechGateway,
) -> None:
    session.transition_state("processing", reason="audio_buffer_commit")
    commit_ms = _now_ms()
    session.turn_buffer.frame_ms = int(session.audio.get("frame_ms") or DEFAULT_CONFIG.get("frame_ms", 20) or 20)
    transcript_text = await _resolve_runtime_transcript_text(session, gateway)
    commit_result = session.turn_buffer.commit_buffered_turn(
        started_at_ms=session.started_at_ms,
        commit_ms=commit_ms,
        stt_fast_model=gateway.models["stt_fast"],
        stt_refined_model=gateway.models["stt_refined"],
        transcript_text=transcript_text,
    )
    session.last_turn_id = commit_result.turn_id
    session.last_committed_audio_chunk_count = commit_result.committed_audio_chunk_count
    session.last_committed_audio_bytes_base64 = commit_result.committed_audio_bytes_base64
    session.buffered_audio_chunk_count = session.turn_buffer.buffered_audio_chunk_count
    session.buffered_audio_bytes_base64 = session.turn_buffer.buffered_audio_bytes_base64
    logger.info(
        "Speech turn committed session=%s turn=%s chunks=%s bytes=%s transcript=%r",
        session.voice_session_id,
        commit_result.turn_id,
        commit_result.committed_audio_chunk_count,
        commit_result.committed_audio_bytes_base64,
        (commit_result.turn_ready_payload.get("final_text") or "")[:120],
    )

    await _ws_send(
        ws,
        session,
        "transcript.final_fast",
        commit_result.final_fast_payload,
        turn_id=commit_result.turn_id,
    )
    await _ws_send(
        ws,
        session,
        "transcript.final_refined",
        commit_result.final_refined_payload,
        turn_id=commit_result.turn_id,
    )
    await _ws_send(
        ws,
        session,
        "turn.ready",
        commit_result.turn_ready_payload,
        turn_id=commit_result.turn_id,
    )
    session.transition_state("ready", reason="turn_ready")


def _session_runtime_payload(
    session: UnifiedSpeechSession,
    *,
    gateway: UnifiedSpeechGateway,
) -> Dict[str, Any]:
    return {
        "voice_session_id": session.voice_session_id,
        "state": session.state,
        "state_reason": session.state_reason,
        "websocket_connected": session.websocket_connected,
        "gateway_session_timeout_ms": int(gateway.config.get("session_timeout_ms", DEFAULT_CONFIG["session_timeout_ms"])),
        "last_client_seq": session.last_client_seq,
        "last_turn_id": session.last_turn_id,
    }


def _validate_voice_session_id(
    session: UnifiedSpeechSession,
    envelope: Dict[str, Any],
) -> Optional[str]:
    provided_voice_session_id = str(envelope.get("voice_session_id") or "").strip()
    if provided_voice_session_id and provided_voice_session_id != session.voice_session_id:
        return provided_voice_session_id
    return None


async def _emit_debug_transcript(
    ws: web.WebSocketResponse,
    session: UnifiedSpeechSession,
    gateway: UnifiedSpeechGateway,
    *,
    text: str,
    turn_id: Optional[str] = None,
    is_final: bool = True,
) -> str:
    normalized_text = str(text or "").strip()
    if not normalized_text:
        raise SpeechGatewayProtocolError("debug.inject_transcript requires non-empty payload.text")

    resolved_turn_id = str(turn_id or session.last_turn_id or f"turn_{uuid.uuid4().hex[:12]}")
    session.last_turn_id = resolved_turn_id
    session.transition_state("processing", reason="debug_transcript_injected")

    if not is_final:
        await _ws_send(
            ws,
            session,
            "transcript.partial",
            {
                "turn_id": resolved_turn_id,
                "text": normalized_text,
                "latency_ms": 0,
                "debug_injected": True,
            },
            turn_id=resolved_turn_id,
        )
        session.transition_state("capturing", reason="partial_transcript_injected")
        return resolved_turn_id

    await _ws_send(
        ws,
        session,
        "transcript.final_fast",
        {
            "turn_id": resolved_turn_id,
            "text": normalized_text,
            "latency_ms": 0,
            "debug_injected": True,
        },
        turn_id=resolved_turn_id,
    )
    await _ws_send(
        ws,
        session,
        "transcript.final_refined",
        {
            "turn_id": resolved_turn_id,
            "text": normalized_text,
            "latency_ms": 0,
            "debug_injected": True,
            "stt_fast_model": gateway.models["stt_fast"],
            "stt_refined_model": gateway.models["stt_refined"],
        },
        turn_id=resolved_turn_id,
    )
    await _ws_send(
        ws,
        session,
        "turn.ready",
        {
            "turn_id": resolved_turn_id,
            "final_text": normalized_text,
            "debug_injected": True,
            "vad_timing": {
                "speech_started_ms": session.started_at_ms,
                "speech_ended_ms": _now_ms(),
                "commit_ms": _now_ms(),
            },
        },
        turn_id=resolved_turn_id,
    )
    session.transition_state("ready", reason="debug_turn_ready")
    return resolved_turn_id


async def speech_session_ws(request: web.Request) -> web.StreamResponse:
    if not _is_ws_message_authorized(request):
        return web.json_response({"error": "Unauthorized"}, status=401)

    gateway = get_unified_speech_gateway(request.app)
    ws = web.WebSocketResponse(heartbeat=30.0)
    await ws.prepare(request)

    session: Optional[UnifiedSpeechSession] = None
    connection_id = f"ws_{uuid.uuid4().hex[:10]}"

    try:
        async for message in ws:
            if message.type == WSMsgType.TEXT:
                try:
                    raw_payload = json.loads(message.data)
                    envelope = parse_session_message_envelope(raw_payload)
                except (json.JSONDecodeError, SpeechGatewayProtocolError, TypeError, ValueError) as exc:
                    await _ws_send_error(
                        ws,
                        session,
                        code="invalid_message",
                        message=str(exc),
                        recoverable=True,
                    )
                    continue

                message_type = envelope["type"]
                payload = envelope["payload"]

                if session is not None:
                    mismatched_voice_session_id = _validate_voice_session_id(session, envelope)
                    if mismatched_voice_session_id:
                        await _ws_send_error(
                            ws,
                            session,
                            code="voice_session_mismatch",
                            message=(
                                "Envelope voice_session_id does not match the active websocket session "
                                f"({mismatched_voice_session_id})"
                            ),
                            recoverable=True,
                        )
                        continue
                    session.record_event(direction="inbound", event_type=message_type, payload=payload, turn_id=envelope.get("turn_id"))
                    _trim_session_log(session, gateway)

                if message_type == "session.start":
                    if session is not None and session.is_active:
                        await _ws_send_error(
                            ws,
                            session,
                            code="session_already_started",
                            message="A voice session is already active on this socket",
                            recoverable=False,
                        )
                        continue
                    session = gateway.create_session(payload)
                    session.attach_websocket(connection_id)
                    session.record_event(direction="inbound", event_type=message_type, payload=payload)
                    session.transition_state("listening", reason="session_started")
                    _trim_session_log(session, gateway)
                    stt_config = gateway.stt_provider_config()
                    using_local_fallback_capture = not bool(stt_config.remote_enabled)
                    await _ws_send(
                        ws,
                        session,
                        "session.started",
                        {
                            "voice_session_id": session.voice_session_id,
                            "conversation_id": session.conversation_id,
                            "gateway_session_timeout_ms": int(gateway.config.get("session_timeout_ms", DEFAULT_CONFIG["session_timeout_ms"])),
                            "models": dict(gateway.models),
                            "connection": {
                                "websocket_connection_id": connection_id,
                                "websocket_connected_at_ms": session.websocket_connected_at_ms,
                            },
                            "using_local_fallback_capture": using_local_fallback_capture,
                            "speech_runtime_ready": {
                                "stt": bool(stt_config.remote_enabled),
                                "tts": bool(gateway.tts_provider_config().runtime_enabled),
                            },
                        },
                    )
                    logger.info(
                        "Speech session started session=%s conversation=%s local_fallback=%s",
                        session.voice_session_id,
                        session.conversation_id,
                        using_local_fallback_capture,
                    )
                    await _ws_send(
                        ws,
                        session,
                        "gateway.status",
                        {
                            "phase": "listening",
                            "message": "Unified Speech Gateway skeleton session active",
                            "session": _session_runtime_payload(session, gateway=gateway),
                        },
                    )
                    continue

                if session is None:
                    await _ws_send_error(
                        ws,
                        None,
                        code="session_required",
                        message="Send session.start before other websocket messages",
                        recoverable=True,
                    )
                    continue

                if message_type == "session.stop":
                    reason = str(payload.get("reason") or "user_stop")
                    gateway.stop_session(session, reason=reason)
                    _trim_session_log(session, gateway)
                    logger.info(
                        "Speech session stopped session=%s reason=%s",
                        session.voice_session_id,
                        reason,
                    )
                    await ws.send_json(build_session_message_envelope(
                        "session.stopped",
                        {
                            "reason": reason,
                            "session": _session_runtime_payload(session, gateway=gateway),
                        },
                        voice_session_id=session.voice_session_id,
                    ))
                    await ws.close()
                    break

                elif message_type == "session.ping":
                    await _ws_send(
                        ws,
                        session,
                        "session.pong",
                        {
                            "session": _session_runtime_payload(session, gateway=gateway),
                        },
                        turn_id=envelope.get("turn_id"),
                    )

                elif message_type == "audio.chunk":
                    audio_b64 = str(payload.get("audio_b64") or "")
                    seq = payload.get("seq")
                    session.turn_buffer.frame_ms = int(session.audio.get("frame_ms") or 20)
                    observation = session.turn_buffer.observe_audio_chunk(audio_b64, seq=seq)
                    session.last_client_seq = observation.last_client_seq
                    session.audio_chunk_count = observation.audio_chunk_count
                    session.audio_bytes_base64 = observation.audio_bytes_base64
                    session.buffered_audio_chunk_count = observation.buffered_audio_chunk_count
                    session.buffered_audio_bytes_base64 = observation.buffered_audio_bytes_base64
                    session.transition_state(
                        "capturing" if audio_b64 else "listening",
                        reason="audio_chunk_received" if audio_b64 else "silence_chunk_received",
                    )
                    await _ws_send(
                        ws,
                        session,
                        "vad.state",
                        observation.vad_payload,
                    )
                    if observation.partial_transcript_payload:
                        await _ws_send(
                            ws,
                            session,
                            "transcript.partial",
                            observation.partial_transcript_payload,
                        )
                    if observation.should_commit_turn:
                        await _emit_buffered_turn_ready(ws, session, gateway)

                elif message_type == "hold_to_talk.start":
                    session.hold_to_talk_active = True
                    session.transition_state("capturing", reason="hold_to_talk_active")
                    await _ws_send(
                        ws,
                        session,
                        "gateway.status",
                        {
                            "phase": "listening",
                            "message": "Hold-to-talk override active",
                            "session": _session_runtime_payload(session, gateway=gateway),
                        },
                    )

                elif message_type == "hold_to_talk.stop":
                    session.hold_to_talk_active = False
                    if session.buffered_audio_chunk_count > 0:
                        await _emit_buffered_turn_ready(ws, session, gateway)
                    else:
                        session.transition_state("ready", reason="hold_to_talk_no_audio")
                        await _ws_send(
                            ws,
                            session,
                            "gateway.status",
                            {
                                "phase": "ready",
                                "message": "Hold-to-talk released with no buffered audio",
                                "session": _session_runtime_payload(session, gateway=gateway),
                            },
                        )

                elif message_type == "interrupt":
                    session.interrupted = True
                    session.transition_state("interrupted", reason=str(payload.get("reason") or "interrupt_requested"))
                    logger.info(
                        "Speech interrupt acknowledged session=%s turn=%s",
                        session.voice_session_id,
                        session.last_turn_id,
                    )
                    await _ws_send(
                        ws,
                        session,
                        "interrupt.ack",
                        {
                            "turn_id": session.last_turn_id,
                            "tts_cancelled": True,
                            "llm_cancel_attempted": False,
                            "session": _session_runtime_payload(session, gateway=gateway),
                        },
                        turn_id=session.last_turn_id,
                    )

                elif message_type == "tts.request":
                    text = str(payload.get("text") or "").strip()
                    if not text:
                        await _ws_send_error(
                            ws,
                            session,
                            code="tts_text_required",
                            message="tts.request requires non-empty payload.text",
                            recoverable=True,
                        )
                        continue
                    turn_id = str(payload.get("turn_id") or session.last_turn_id or f"turn_{uuid.uuid4().hex[:12]}")
                    voice_profile = str(payload.get("voice_profile") or "default")
                    tts_config = gateway.tts_provider_config()
                    used_placeholder_tts = False
                    try:
                        tts_result = synthesize_tts_with_fallback(
                            tts_config,
                            text,
                            voice_profile=voice_profile,
                            fallback_provider=PlaceholderSpeechGatewayTTSProvider(),
                        )
                        gateway.mark_tts_runtime_success()
                    except Exception as exc:
                        gateway.mark_tts_runtime_failure(str(exc))
                        used_placeholder_tts = True
                        tts_result = PlaceholderSpeechGatewayTTSProvider().synthesize(
                            text,
                            voice_profile=voice_profile,
                        )
                    tts_messages = build_tts_transport_messages(
                        tts_result,
                        turn_id=turn_id,
                        voice_profile=voice_profile,
                    )
                    session.tts_request_count += 1
                    session.tts_chunk_count += max(0, tts_result.chunk_count)
                    session.last_turn_id = turn_id
                    session.transition_state("speaking", reason="tts_requested")
                    logger.info(
                        "Speech TTS request session=%s turn=%s placeholder=%s chunks=%s chars=%s",
                        session.voice_session_id,
                        turn_id,
                        used_placeholder_tts or getattr(tts_result, "placeholder", False),
                        tts_result.chunk_count,
                        len(text),
                    )
                    for event_type, event_payload in tts_messages:
                        await _ws_send(ws, session, event_type, event_payload, turn_id=turn_id)
                    session.transition_state("ready", reason="tts_completed")

                elif message_type == "debug.vad_sample":
                    session.transition_state("capturing", reason="debug_vad_sample")
                    await _ws_send(
                        ws,
                        session,
                        "gateway.status",
                        {
                            "phase": "listening",
                            "message": "Debug VAD sample recorded",
                            "session": _session_runtime_payload(session, gateway=gateway),
                        },
                    )

                elif message_type == "debug.inject_transcript":
                    try:
                        bundle = build_debug_transcript_bundle(
                            str(payload.get("text") or ""),
                            started_at_ms=session.started_at_ms,
                            commit_ms=_now_ms(),
                            stt_fast_model=gateway.models["stt_fast"],
                            stt_refined_model=gateway.models["stt_refined"],
                            turn_id=payload.get("turn_id"),
                            is_final=bool(payload.get("final", True)),
                        )
                    except ValueError as exc:
                        await _ws_send_error(
                            ws,
                            session,
                            code="debug_transcript_invalid",
                            message=str(exc),
                            recoverable=True,
                        )
                        continue
                    resolved_turn_id = bundle.turn_id
                    if bundle.partial_payload is not None:
                        session.last_turn_id = bundle.turn_id
                        session.transition_state("capturing", reason="partial_transcript_injected")
                        await _ws_send(ws, session, "transcript.partial", bundle.partial_payload, turn_id=bundle.turn_id)
                    else:
                        session.last_turn_id = bundle.turn_id
                        session.transition_state("processing", reason="debug_transcript_injected")
                        if bundle.final_fast_payload is not None:
                            await _ws_send(ws, session, "transcript.final_fast", bundle.final_fast_payload, turn_id=bundle.turn_id)
                        if bundle.final_refined_payload is not None:
                            await _ws_send(ws, session, "transcript.final_refined", bundle.final_refined_payload, turn_id=bundle.turn_id)
                        if bundle.turn_ready_payload is not None:
                            await _ws_send(ws, session, "turn.ready", bundle.turn_ready_payload, turn_id=bundle.turn_id)
                            session.transition_state("ready", reason="debug_turn_ready")
                    await _ws_send(
                        ws,
                        session,
                        "gateway.status",
                        {
                            "phase": "debug",
                            "message": "Debug transcript injected",
                            "session": _session_runtime_payload(session, gateway=gateway),
                            "turn_id": resolved_turn_id,
                        },
                        turn_id=resolved_turn_id,
                    )

                else:
                    await _ws_send_error(
                        ws,
                        session,
                        code="unsupported_message_type",
                        message=f"Unsupported websocket message type: {message_type}",
                        recoverable=True,
                    )

                _trim_session_log(session, gateway)

            elif message.type == WSMsgType.ERROR:
                break
    finally:
        if session is not None and session.websocket_connected:
            session.detach_websocket(reason="socket_closed")
            session.record_event(
                direction="system",
                event_type="session.disconnected",
                payload={"reason": "socket_closed", "connection_id": connection_id},
            )
            _trim_session_log(session, gateway)
            logger.warning(
                "Speech websocket disconnected session=%s state=%s reason=%s",
                session.voice_session_id,
                session.state,
                session.state_reason,
            )

    return ws


async def ready(_request: web.Request) -> web.Response:
    gateway = get_unified_speech_gateway(_request.app)
    return web.json_response(gateway.ready_payload())


async def models(_request: web.Request) -> web.Response:
    gateway = get_unified_speech_gateway(_request.app)
    return web.json_response(gateway.models_payload())


async def config_get(_request: web.Request) -> web.Response:
    gateway = get_unified_speech_gateway(_request.app)
    return web.json_response(gateway.config_payload())


async def config_post(request: web.Request) -> web.Response:
    authorize = request.app.get(_SPEECH_GATEWAY_AUTH_KEY)
    if authorize is not None and not authorize(request):
        return web.json_response({"error": "Unauthorized"}, status=401)
    try:
        payload = await request.json()
    except Exception:
        return web.json_response({"error": "Expected a JSON request body"}, status=400)
    if not isinstance(payload, dict):
        return web.json_response({"error": "Expected a JSON object"}, status=400)
    gateway = get_unified_speech_gateway(request.app)
    return web.json_response({"config": gateway.update_config(payload)})


async def warmup(request: web.Request) -> web.Response:
    authorize = request.app.get(_SPEECH_GATEWAY_AUTH_KEY)
    if authorize is not None and not authorize(request):
        return web.json_response({"error": "Unauthorized"}, status=401)
    gateway = get_unified_speech_gateway(request.app)
    return web.json_response(gateway.warmup(), status=202)


async def debug_session(request: web.Request) -> web.Response:
    authorize = request.app.get(_SPEECH_GATEWAY_AUTH_KEY)
    if authorize is not None and not authorize(request):
        return web.json_response({"error": "Unauthorized"}, status=401)
    voice_session_id = str(request.match_info.get("voice_session_id") or "").strip()
    if not voice_session_id:
        return web.json_response({"error": "voice_session_id is required"}, status=400)
    gateway = get_unified_speech_gateway(request.app)
    session = gateway.get_session(voice_session_id)
    if session is None:
        return web.json_response({"error": "Voice session not found"}, status=404)
    return web.json_response(gateway.debug_payload(session))


def register_unified_speech_gateway_routes(app: web.Application, *, authorize: Optional[AuthorizeFn] = None) -> UnifiedSpeechGateway:
    if authorize is not None:
        app[_SPEECH_GATEWAY_AUTH_KEY] = authorize
    gateway = get_unified_speech_gateway(app)
    app.add_routes([
        web.get("/ready", ready),
        web.get("/models", models),
        web.get("/config", config_get),
        web.post("/config", config_post),
        web.post("/warmup", warmup),
        web.get("/debug/session/{voice_session_id}", debug_session),
        web.get("/speech/session/ws", speech_session_ws),
    ])
    return gateway
