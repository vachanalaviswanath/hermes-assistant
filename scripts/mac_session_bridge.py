from __future__ import annotations

import asyncio
import base64
import logging
import os
import json
import socket
import subprocess
import time
import uuid
from pathlib import Path
from urllib.parse import urlparse

from aiohttp import WSMsgType
from aiohttp import web

from scripts._assistant_repo_bootstrap import ensure_sibling_hermes_agent_on_path

ensure_sibling_hermes_agent_on_path()

from gateway.platforms.base import MessageEvent, MessageType
from scripts import apple_shortcut_relay as relay
from scripts.unified_speech_gateway_stt_runtime import (
    build_stt_provider_config,
    default_public_stt_gateway_config,
    transcribe_audio_turn,
)

SESSION_PROVIDER_KEY = web.AppKey("session_provider", object)
PINNED_SESSION_STORE_KEY = web.AppKey("pinned_session_store", object)
VOICE_RUNTIME_KEY = web.AppKey("voice_runtime", object)
SESSION_RUNNER_KEY = web.AppKey("session_runner", object)
WS_CLIENTS_KEY = web.AppKey("ws_clients", dict)

HOST = os.getenv("HERMES_ASSISTANT_BRIDGE_HOST", os.getenv("APPLE_RELAY_HOST", "127.0.0.1"))
PORT = int(os.getenv("HERMES_ASSISTANT_BRIDGE_PORT", "8766"))
RUNNER_PROGRESS_HEARTBEAT_SECONDS = float(os.getenv("HERMES_ASSISTANT_RUNNER_PROGRESS_HEARTBEAT_SECONDS", "8"))
logger = logging.getLogger("mac-session-bridge")


class SessionDBSessionProvider:
    def __init__(
        self,
        db=None,
        *,
        limit: int = 20,
        active_window_seconds: int = 30 * 60,
        now=time.time,
    ) -> None:
        self._db = db
        self._limit = limit
        self._active_window_seconds = active_window_seconds
        self._now = now

    def list_sessions(self) -> list[dict[str, str]]:
        db = self._get_db()
        if db is None:
            return []

        rows = db.list_sessions_rich(limit=self._limit)
        cutoff = float(self._now()) - float(self._active_window_seconds)
        sessions: list[dict[str, str]] = []
        for row in rows:
            message_count = int(row.get("message_count") or 0)
            if message_count <= 0:
                continue
            title = str(row.get("title") or row.get("preview") or row.get("id") or "Untitled session").strip()
            source = str(row.get("source") or "unknown").strip() or "unknown"
            last_active = row.get("last_active") or row.get("started_at") or 0
            try:
                status = "active" if float(last_active) >= cutoff else "idle"
            except (TypeError, ValueError):
                status = "idle"
            sessions.append(
                {
                    "id": str(row.get("id") or ""),
                    "title": title,
                    "source": source,
                    "status": status,
                }
            )
        return sessions

    def _get_db(self):
        if self._db is not None:
            return self._db
        try:
            from hermes_state import SessionDB
        except Exception:
            return None

        hermes_home = Path(os.path.expanduser(os.getenv("HERMES_HOME", "~/.hermes")))
        self._db = SessionDB(db_path=hermes_home / "state.db")
        return self._db


class InMemoryPinnedSessionStore:
    def __init__(self) -> None:
        self._session_id: str | None = None

    def get(self) -> str | None:
        return self._session_id

    def set(self, session_id: str) -> None:
        self._session_id = session_id


class FileBackedPinnedSessionStore:
    def __init__(self, path: Path | None = None) -> None:
        self._path = path or Path(os.path.expanduser(os.getenv("HERMES_HOME", "~/.hermes"))) / "desk-assistant-binding.json"
        self._session_id = self._load()

    def get(self) -> str | None:
        return self._session_id

    def set(self, session_id: str | None) -> None:
        self._session_id = session_id
        self._path.parent.mkdir(parents=True, exist_ok=True)
        if session_id is None:
            try:
                self._path.unlink()
            except FileNotFoundError:
                pass
            return
        self._path.write_text(json.dumps({"session_id": session_id}), encoding="utf-8")

    def _load(self) -> str | None:
        try:
            payload = json.loads(self._path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            return None
        except Exception:
            logger.exception("Failed to read persisted desk assistant binding from %s", self._path)
            return None
        session_id = payload.get("session_id")
        return session_id if isinstance(session_id, str) and session_id else None


class BridgeVoiceRuntime:
    def __init__(self, transcribe_impl=transcribe_audio_turn, bootstrap_runner=None, ready_check=None) -> None:
        config = default_public_stt_gateway_config()
        config["stt_enabled"] = True
        self._config = build_stt_provider_config(config)
        self._model = os.getenv("HERMES_SPEECH_STT_FAST_MODEL", "large-v3")
        self._transcribe_impl = transcribe_impl
        self._bootstrap_runner = bootstrap_runner or self._run_bootstrap_runner
        self._ready_check = ready_check or self._wait_for_runtime_ready

    async def transcribe(self, audio_chunks: list[str], *, sample_rate_hz: int = 16_000, channels: int = 1) -> str:
        pcm16_audio_bytes = b"".join(
            base64.b64decode(chunk)
            for chunk in audio_chunks
            if chunk
        )
        if not pcm16_audio_bytes:
            return ""

        try:
            result = await self._transcribe_impl(
                self._config,
                pcm16_audio_bytes,
                sample_rate_hz=sample_rate_hz,
                channels=channels,
                model=self._model,
            )
        except Exception as exc:
            if not self._should_bootstrap(exc):
                raise
            await asyncio.to_thread(self._bootstrap_runner)
            await self._ready_check()
            result = await self._transcribe_impl(
                self._config,
                pcm16_audio_bytes,
                sample_rate_hz=sample_rate_hz,
                channels=channels,
                model=self._model,
            )
        return result.text.strip()

    def _should_bootstrap(self, exc: Exception) -> bool:
        if self._config.provider != "argmax_oss":
            return False
        error_text = str(exc).lower()
        return "50060" in error_text or "connect" in error_text or "connection refused" in error_text

    def _run_bootstrap_runner(self) -> None:
        script = self._config.bootstrap_script
        repo_root = Path(__file__).resolve().parent.parent
        subprocess.run(
            ["bash", script, "--no-update"],
            check=True,
            cwd=repo_root,
            env={**os.environ, "HERMES_HOME": os.getenv("HERMES_HOME", os.path.expanduser("~/.hermes"))},
        )

    async def _wait_for_runtime_ready(self, timeout_seconds: float = 30.0) -> None:
        parsed = urlparse(self._config.base_url)
        host = parsed.hostname or "127.0.0.1"
        port = parsed.port or 80
        deadline = time.monotonic() + timeout_seconds
        while time.monotonic() < deadline:
            try:
                with socket.create_connection((host, port), timeout=1.0):
                    return
            except OSError:
                await asyncio.sleep(0.5)
        raise RuntimeError("Voice transcription unavailable")


class GatewayPinnedSessionRunner:
    def __init__(self, app: web.Application, *, client_id: str = "desk-assistant") -> None:
        self._app = app
        self._client_id = client_id

    async def send_turn(self, session_id: str, text: str) -> dict[str, str]:
        runner, adapter = relay._get_mobile_gateway(self._app)
        source = relay._build_mobile_source(session_id, self._client_id)
        session_key = runner._session_key_for_source(source)
        current_entry = runner.session_store.get_or_create_session(source)
        if current_entry.session_id != session_id:
            runner.session_store.switch_session(session_key, session_id)

        run_id = f"bridge_{uuid.uuid4().hex}"
        queue: "asyncio.Queue[dict | None]" = asyncio.Queue()
        completion_future: "asyncio.Future[None]" = asyncio.get_running_loop().create_future()
        state = {
            "queue": queue,
            "conversation": session_id,
            "session_key": session_key,
            "session_id": session_id,
            "source": source,
            "chat_id": source.chat_id,
            "completion_future": completion_future,
            "stream_text": "",
            "final_text": "",
            "last_status": None,
            "speech_handoff": None,
            "typing_notified": False,
            "stream_message_id": None,
            "created_at": time.time(),
        }
        adapter.register_run(run_id, state)

        event = MessageEvent(
            text=text,
            message_type=MessageType.TEXT,
            source=source,
            message_id=run_id,
            internal=True,
        )
        await adapter.handle_message(event)
        await completion_future

        final_text = state.get("final_text") or state.get("stream_text")
        if not final_text:
            raise RuntimeError("Pinned session run completed without assistant text")
        return {"summary": str(final_text)}


def _compress_event(session_id: str, event: dict) -> dict:
    if event["event"] == "tool.started":
        preview = event.get("preview", "")
        summary = f'{event["tool_name"]}: {preview}'.strip(": ")
        return {"type": "assistant.tool", "payload": {"summary": summary, "session_id": session_id}}
    if event["event"] == "run.failed":
        return {"type": "assistant.needs_attention", "payload": {"summary": event["summary"], "session_id": session_id}}
    if event["event"] == "run.completed":
        return {"type": "assistant.completed", "payload": {"summary": event["summary"], "session_id": session_id}}
    return {
        "type": "assistant.progress",
        "payload": {"summary": event.get("summary", "Working"), "session_id": session_id},
    }


async def list_sessions(request: web.Request) -> web.Response:
    provider = request.app[SESSION_PROVIDER_KEY]
    sessions = provider.list_sessions()
    logger.info("Assistant sessions requested count=%s", len(sessions))
    return web.json_response({"sessions": sessions})


async def get_binding(request: web.Request) -> web.Response:
    store = request.app[PINNED_SESSION_STORE_KEY]
    session_id = store.get()
    logger.info("Assistant binding requested session_id=%s", session_id)
    return web.json_response({"session_id": session_id})


async def set_binding(request: web.Request) -> web.Response:
    payload = await request.json()
    session_id = payload.get("session_id") if isinstance(payload, dict) else None
    if not isinstance(session_id, str):
        return web.json_response({"error": "session_id is required"}, status=400)
    request.app[PINNED_SESSION_STORE_KEY].set(session_id)
    logger.info("Assistant session bound session_id=%s", session_id)
    return web.json_response({"session_id": session_id})


async def publish_session_event(app: web.Application, session_id: str, event: dict) -> None:
    listeners = app[WS_CLIENTS_KEY].get(session_id, set())
    compressed = _compress_event(session_id, event)
    for ws in list(listeners):
        await ws.send_json(compressed)


async def _handle_audio_commit(
    app: web.Application,
    ws: web.WebSocketResponse,
    session_id: str,
    buffered_chunks: list[str],
    *,
    sample_rate_hz: int,
    channels: int,
) -> None:
    try:
        logger.info(
            "Assistant voice commit received session_id=%s buffered_chunks=%s sample_rate_hz=%s channels=%s",
            session_id,
            len(buffered_chunks),
            sample_rate_hz,
            channels,
        )
        await ws.send_json({"type": "assistant.transcribing", "payload": {"session_id": session_id}})
        transcript = await app[VOICE_RUNTIME_KEY].transcribe(
            buffered_chunks,
            sample_rate_hz=sample_rate_hz,
            channels=channels,
        )
        logger.info("Assistant transcription completed session_id=%s chars=%s", session_id, len(transcript))
        logger.info("Assistant transcript session_id=%s text=%r", session_id, transcript)
        await ws.send_json(
            {
                "type": "assistant.transcript",
                "payload": {"text": transcript, "session_id": session_id},
            }
        )
        runner_task = asyncio.create_task(app[SESSION_RUNNER_KEY].send_turn(session_id, transcript))
        await ws.send_json(
            {
                "type": "assistant.progress",
                "payload": {"summary": "Hermes is working on your request.", "session_id": session_id},
            }
        )
        while True:
            try:
                result = await asyncio.wait_for(
                    asyncio.shield(runner_task),
                    timeout=RUNNER_PROGRESS_HEARTBEAT_SECONDS,
                )
                break
            except asyncio.TimeoutError:
                await ws.send_json(
                    {
                        "type": "assistant.progress",
                        "payload": {"summary": "Hermes is still working...", "session_id": session_id},
                    }
                )
        logger.info("Assistant session runner completed session_id=%s", session_id)
        await ws.send_json(
            {
                "type": "assistant.completed",
                "payload": {"summary": result["summary"], "session_id": session_id},
            }
        )
    except Exception as exc:
        summary = str(exc) or "Pinned session unavailable"
        normalized_summary = summary.lower()
        if "transcription" in normalized_summary or "50060" in normalized_summary or "stt" in normalized_summary:
            summary = "Voice transcription unavailable"
        logger.exception("Assistant voice commit failed session_id=%s summary=%s", session_id, summary)
        await ws.send_json(
            {
                "type": "assistant.needs_attention",
                "payload": {"summary": summary, "session_id": session_id},
            }
        )


async def assistant_ws(request: web.Request) -> web.WebSocketResponse:
    session_id = request.query.get("session_id", "").strip()
    if not session_id:
        return web.json_response({"error": "session_id is required"}, status=400)
    ws = web.WebSocketResponse()
    await ws.prepare(request)
    buffered_chunks: list[str] = []
    sample_rate_hz = 16_000
    channel_count = 1

    listeners = request.app[WS_CLIENTS_KEY].setdefault(session_id, set())
    listeners.add(ws)
    logger.info("Assistant voice websocket opened session_id=%s", session_id)
    await ws.send_json({"type": "assistant.bound", "payload": {"session_id": session_id}})

    async for message in ws:
        if message.type != WSMsgType.TEXT:
            if message.type == WSMsgType.ERROR:
                break
            continue

        payload = message.json()
        message_type = payload.get("type")
        message_payload = payload.get("payload", {})
        if message_type == "audio.chunk":
            audio_base64 = message_payload.get("audio_base64") or ""
            sample_rate_hz = int(message_payload.get("sample_rate_hz") or sample_rate_hz)
            channel_count = int(message_payload.get("channel_count") or channel_count)
            if audio_base64:
                buffered_chunks.append(str(audio_base64))
        elif message_type == "audio.commit":
            await _handle_audio_commit(
                request.app,
                ws,
                session_id,
                buffered_chunks,
                sample_rate_hz=sample_rate_hz,
                channels=channel_count,
            )
            buffered_chunks.clear()

    listeners.discard(ws)
    logger.info("Assistant voice websocket closed session_id=%s", session_id)
    return ws


def create_app(
    session_provider,
    pinned_session_store: InMemoryPinnedSessionStore | None = None,
    voice_runtime=None,
    session_runner=None,
) -> web.Application:
    app = web.Application()
    app[relay._BACKGROUND_TASKS_KEY] = set()
    app[relay._CONVERSATION_STATUS_KEY] = {}
    app[relay._RUN_STATUS_KEY] = {}
    app[relay._MOBILE_GATEWAY_RUNS_KEY] = {}
    app[relay._MOBILE_GATEWAY_TASKS_KEY] = set()
    register_bridge_routes(
        app,
        session_provider=session_provider,
        pinned_session_store=pinned_session_store,
        voice_runtime=voice_runtime,
        session_runner=session_runner,
    )
    return app


def register_bridge_routes(
    app: web.Application,
    *,
    session_provider,
    pinned_session_store: InMemoryPinnedSessionStore | None = None,
    voice_runtime=None,
    session_runner=None,
) -> None:
    app[SESSION_PROVIDER_KEY] = session_provider
    app[PINNED_SESSION_STORE_KEY] = pinned_session_store or FileBackedPinnedSessionStore()
    app[VOICE_RUNTIME_KEY] = voice_runtime or BridgeVoiceRuntime()
    app[SESSION_RUNNER_KEY] = session_runner or GatewayPinnedSessionRunner(app)
    app[WS_CLIENTS_KEY] = {}
    app.router.add_get("/assistant/sessions", list_sessions)
    app.router.add_get("/assistant/session-binding", get_binding)
    app.router.add_post("/assistant/session-binding", set_binding)
    app.router.add_get("/assistant/ws", assistant_ws)


def main() -> None:
    web.run_app(create_app(session_provider=SessionDBSessionProvider()), host=HOST, port=PORT)


if __name__ == "__main__":
    main()
