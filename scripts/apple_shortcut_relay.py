#!/usr/bin/env python3
"""Minimal Apple Shortcut relay for Hermes, without Pushcut.

Purpose
-------
Provide a tiny Apple-facing HTTP endpoint that:
1. Accepts text from Apple Shortcuts / Siri / Apple Watch
2. Calls the local Hermes API server (/v1/responses)
3. Returns either a short or full reply to the Shortcut
4. Optionally mirrors the full reply to Telegram using Hermes' existing send_message tool

This keeps Apple UX decoupled from Telegram. Apple talks to this relay, and the
relay talks to Hermes directly. Telegram mirroring is optional.

Environment variables
---------------------
APPLE_RELAY_KEY                  Required shared secret for the Shortcut
APPLE_RELAY_HOST                 Default: 127.0.0.1
APPLE_RELAY_PORT                 Default: 8756
APPLE_RELAY_HERMES_BASE_URL      Default: http://127.0.0.1:8642/v1
APPLE_RELAY_HERMES_MODEL         Default: hermes-agent
APPLE_RELAY_HERMES_API_KEY       Optional bearer token for Hermes API server
APPLE_RELAY_CONVERSATION_PREFIX  Default: apple
APPLE_RELAY_SYNC_TIMEOUT         Default: 12
APPLE_RELAY_TELEGRAM_TARGET      Default: telegram
APPLE_RELAY_SEND_TELEGRAM        Default: false

Request JSON
------------
POST /shortcut
{
  "text": "What should I focus on today?",
  "source": "iphone",            // iphone | watch | siri
  "response_mode": "auto",       // auto | short | hybrid | full | async
  "conversation": "watch-hermes",// optional; otherwise derived from source
  "speak_full": false             // if true, returns full text when available
}

Response JSON
-------------
{
  "status": "completed",
  "reply_text": "Top priority is ...",
  "full_text": "...",            // included only for response_mode=full
  "response_id": "resp_...",
  "mirrored_to_telegram": false,
  "conversation": "apple-iphone"
}
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import re
import sys
import time
import uuid
from collections import Counter
from pathlib import Path
from typing import Any, Dict, Optional

import httpx
from aiohttp import web
from aiohttp.client_exceptions import ClientConnectionResetError
from dotenv import load_dotenv

from scripts._assistant_repo_bootstrap import ensure_sibling_hermes_agent_on_path

ensure_sibling_hermes_agent_on_path()

from gateway.config import Platform, PlatformConfig
from gateway.platforms.base import BasePlatformAdapter, MessageEvent, MessageType, SendResult
from gateway.session import SessionSource
from scripts.unified_speech_gateway import get_unified_speech_gateway, register_unified_speech_gateway_routes
from tools.send_message_tool import send_message_tool

if __name__ == "__main__":
    # When launched as a script, expose the live module under its package path too.
    # The embedded bridge helpers import `scripts.apple_shortcut_relay`, and without
    # this alias Python would create a second module object with different AppKey
    # instances, breaking shared aiohttp application state.
    sys.modules.setdefault("scripts.apple_shortcut_relay", sys.modules[__name__])

HERMES_HOME = os.path.expanduser(os.getenv("HERMES_HOME", "~/.hermes"))
load_dotenv(os.path.join(HERMES_HOME, ".env"), override=False)

LOG_LEVEL = os.getenv("APPLE_RELAY_LOG_LEVEL", "INFO").upper()
logging.basicConfig(level=LOG_LEVEL, format="%(asctime)s %(levelname)s %(message)s")
logger = logging.getLogger("apple-shortcut-relay")

HOST = os.getenv("APPLE_RELAY_HOST", "127.0.0.1")
PORT = int(os.getenv("APPLE_RELAY_PORT", "8756"))
RELAY_KEY = os.getenv("APPLE_RELAY_KEY", "")
REQUIRE_AUTH = os.getenv("APPLE_RELAY_REQUIRE_AUTH", "false").strip().lower() not in {"0", "false", "no", "off"}
HERMES_BASE_URL = os.getenv("APPLE_RELAY_HERMES_BASE_URL", "http://127.0.0.1:8642/v1").rstrip("/")
HERMES_MODEL = os.getenv("APPLE_RELAY_HERMES_MODEL", "hermes-agent")
HERMES_API_KEY = os.getenv("APPLE_RELAY_HERMES_API_KEY", "")
CONVERSATION_PREFIX = os.getenv("APPLE_RELAY_CONVERSATION_PREFIX", "apple")
SYNC_TIMEOUT = float(os.getenv("APPLE_RELAY_SYNC_TIMEOUT", "12"))
TELEGRAM_TARGET = os.getenv("APPLE_RELAY_TELEGRAM_TARGET", "telegram")
SEND_TELEGRAM = os.getenv("APPLE_RELAY_SEND_TELEGRAM", "false").strip().lower() not in {"0", "false", "no", "off"}

_SENTENCE_SPLIT_RE = re.compile(r"(?<=[.!?])\s+")
_WHITESPACE_RE = re.compile(r"\s+")
_BACKGROUND_TASKS_KEY = web.AppKey("background_tasks", set)
_CONVERSATION_STATUS_KEY = web.AppKey("conversation_status", dict)
_RUN_STATUS_KEY = web.AppKey("run_status", dict)
_MOBILE_GATEWAY_RUNS_KEY = web.AppKey("mobile_gateway_runs", dict)
_MOBILE_GATEWAY_RUNNER_KEY = web.AppKey("mobile_gateway_runner", object)
_MOBILE_GATEWAY_ADAPTER_KEY = web.AppKey("mobile_gateway_adapter", object)
_MOBILE_GATEWAY_TASKS_KEY = web.AppKey("mobile_gateway_tasks", set)
_MOBILE_GATEWAY_CURSOR = os.getenv("APPLE_RELAY_STREAM_CURSOR", " ▉")
_MAX_CONCURRENT_MOBILE_RUNS = int(os.getenv("APPLE_RELAY_MAX_CONCURRENT_RUNS", "24"))


class RelayError(RuntimeError):
    """Raised when the relay cannot satisfy a request."""


class MobileGatewayAdapter(BasePlatformAdapter):
    """Thin pseudo-platform adapter that streams Hermes gateway output over SSE."""

    SUPPORTS_MESSAGE_EDITING = True
    MAX_MESSAGE_LENGTH = 100_000

    def __init__(self, app: web.Application):
        super().__init__(
            PlatformConfig(
                enabled=True,
                extra={
                    "group_sessions_per_user": True,
                    "thread_sessions_per_user": False,
                },
            ),
            Platform.API_SERVER,
        )
        self._app = app
        self._cursor = _MOBILE_GATEWAY_CURSOR
        self._current_run_by_chat: Dict[str, str] = {}
        self._message_to_run: Dict[str, str] = {}

    async def connect(self) -> bool:
        self._mark_connected()
        return True

    async def disconnect(self) -> None:
        self._mark_disconnected()

    async def get_chat_info(self, chat_id: str) -> Dict[str, Any]:
        return {
            "name": "Hermes iPhone",
            "type": "dm",
        }

    def register_run(self, run_id: str, state: Dict[str, Any]) -> None:
        self._app[_MOBILE_GATEWAY_RUNS_KEY][run_id] = state

    def _resolve_run_id(
        self,
        *,
        chat_id: str,
        reply_to: Optional[str] = None,
        message_id: Optional[str] = None,
    ) -> Optional[str]:
        if reply_to and reply_to in self._app[_MOBILE_GATEWAY_RUNS_KEY]:
            return reply_to
        if message_id and message_id in self._message_to_run:
            return self._message_to_run[message_id]
        return self._current_run_by_chat.get(chat_id)

    def _run_state(self, run_id: Optional[str]) -> Optional[Dict[str, Any]]:
        if not run_id:
            return None
        return self._app[_MOBILE_GATEWAY_RUNS_KEY].get(run_id)

    def _emit(self, run_id: str, payload: Dict[str, Any]) -> None:
        state = self._run_state(run_id)
        if state is None:
            return
        if state.get("cancel_requested") and payload.get("event") not in {"run.cancelled", "run.failed", "run.completed"}:
            return
        payload.setdefault("run_id", run_id)
        payload.setdefault("conversation", state["conversation"])
        payload.setdefault("session_key", state["session_key"])
        session_id = state.get("session_id")
        if session_id:
            payload.setdefault("session_id", session_id)
        state["queue"].put_nowait(payload)

    def _strip_cursor(self, content: str) -> str:
        text = str(content or "")
        if self._cursor and text.endswith(self._cursor):
            return text[: -len(self._cursor)]
        return text

    def _emit_status(self, run_id: str, content: str) -> None:
        message = _normalize_text(self._strip_cursor(content))
        if not message:
            return
        if "No home channel is set for Api_Server" in message:
            return
        state = self._run_state(run_id)
        if state is None:
            return
        if message == state.get("last_status"):
            return
        if state.get("cancel_requested"):
            return
        state["last_status"] = message
        self._emit(run_id, {"event": "status", "message": message})

    def _record_stream_text(self, run_id: str, message_id: str, content: str) -> None:
        state = self._run_state(run_id)
        if state is None:
            return
        if state.get("cancel_requested"):
            return
        visible = self._strip_cursor(content)
        previous = state.get("stream_text", "")
        if visible.startswith(previous):
            delta = visible[len(previous):]
            if delta:
                self._emit(run_id, {"event": "message.delta", "delta": delta})
        elif visible and visible != previous:
            # Defensive fallback when an edit replaces rather than appends.
            self._emit_status(run_id, visible)
        state["stream_text"] = visible
        state["stream_message_id"] = message_id
        self._message_to_run[message_id] = run_id

    def _mark_run_done(self, run_id: str, error: Optional[BaseException] = None) -> None:
        state = self._run_state(run_id)
        if state is None:
            return
        future = state.get("completion_future")
        if future and not future.done():
            if error is None:
                future.set_result(None)
            else:
                future.set_exception(error)

    async def _process_message_background(self, event: MessageEvent, session_key: str) -> None:
        run_id = str(event.message_id or "")
        if run_id:
            self._current_run_by_chat[event.source.chat_id] = run_id
        try:
            await super()._process_message_background(event, session_key)
            if run_id:
                self._mark_run_done(run_id)
        except Exception as exc:
            if run_id:
                self._mark_run_done(run_id, exc)
            raise
        finally:
            if run_id and self._current_run_by_chat.get(event.source.chat_id) == run_id:
                self._current_run_by_chat.pop(event.source.chat_id, None)

    async def send(
        self,
        chat_id: str,
        content: str,
        reply_to: Optional[str] = None,
        metadata: Optional[Dict[str, Any]] = None,
    ) -> SendResult:
        run_id = self._resolve_run_id(chat_id=chat_id, reply_to=reply_to)
        message_id = f"mobmsg_{uuid.uuid4().hex}"
        if run_id:
            state = self._run_state(run_id)
            if state is not None:
                if self._cursor and str(content or "").endswith(self._cursor):
                    self._record_stream_text(run_id, message_id, content)
                elif reply_to == run_id:
                    state["final_text"] = self._strip_cursor(content).strip()
                    self._message_to_run[message_id] = run_id
                else:
                    self._message_to_run[message_id] = run_id
                    self._emit_status(run_id, content)
        return SendResult(success=True, message_id=message_id)

    async def edit_message(
        self,
        chat_id: str,
        message_id: str,
        content: str,
        *,
        finalize: bool = False,
    ) -> SendResult:
        run_id = self._resolve_run_id(chat_id=chat_id, message_id=message_id)
        if run_id:
            state = self._run_state(run_id)
            if state is not None and (
                message_id == state.get("stream_message_id")
                or finalize
                or (self._cursor and str(content or "").endswith(self._cursor))
            ):
                self._record_stream_text(run_id, message_id, content)
                if finalize:
                    state["final_text"] = self._strip_cursor(content).strip()
            else:
                self._emit_status(run_id, content)
        return SendResult(success=True, message_id=message_id)

    async def send_typing(self, chat_id: str, metadata=None) -> None:
        run_id = self._resolve_run_id(chat_id=chat_id)
        if not run_id:
            return
        state = self._run_state(run_id)
        if state is None or state.get("typing_notified"):
            return
        state["typing_notified"] = True
        self._emit(run_id, {"event": "status", "message": "Hermes is working…"})


def _normalize_text(text: str) -> str:
    return _WHITESPACE_RE.sub(" ", (text or "").strip())


def _sanitize_mobile_component(value: Any, fallback: str) -> str:
    raw = _normalize_text(str(value or ""))
    if not raw:
        return fallback
    sanitized = re.sub(r"[^A-Za-z0-9._-]+", "_", raw)
    return sanitized[:120] if sanitized else fallback


def _build_mobile_source(conversation: str, client_id: str) -> SessionSource:
    safe_conversation = _sanitize_mobile_component(conversation, "ios-app-hermes")
    safe_client = _sanitize_mobile_component(client_id, "ios-app")
    chat_id = f"{safe_client}--{safe_conversation}"
    return SessionSource(
        platform=Platform.API_SERVER,
        chat_id=chat_id,
        chat_name="Hermes iPhone",
        chat_type="dm",
        user_id=safe_client,
        user_name="Hermes iPhone",
    )


def _extract_output_text(response_payload: Dict[str, Any]) -> str:
    """Extract assistant-visible text from a Hermes /v1/responses payload."""
    chunks: list[str] = []
    for item in response_payload.get("output", []):
        if item.get("type") != "message":
            continue
        for content in item.get("content", []):
            if content.get("type") == "output_text":
                text = content.get("text", "")
                if text:
                    chunks.append(str(text))
    return "\n\n".join(chunk.strip() for chunk in chunks if chunk and chunk.strip()).strip()


def _make_short_reply(full_text: str, *, append_telegram_note: bool = False, max_chars: int = 280) -> str:
    """Create a glanceable response for Siri / Shortcuts / Apple Watch."""
    normalized = _normalize_text(full_text)
    if not normalized:
        return "I finished, but I could not extract a readable reply."

    sentences = [s.strip() for s in _SENTENCE_SPLIT_RE.split(normalized) if s.strip()]
    if sentences:
        candidate = " ".join(sentences[:2])
    else:
        candidate = normalized

    if len(candidate) > max_chars:
        candidate = candidate[: max_chars - 1].rstrip() + "…"

    if append_telegram_note and "telegram" not in candidate.lower():
        note = " Full answer sent to Telegram."
        if len(candidate) + len(note) <= max_chars + len(note):
            candidate += note
        else:
            candidate = candidate.rstrip(".…") + "." + note
    return candidate


def _relay_instructions(source: str) -> str:
    source = (source or "shortcut").strip().lower()
    base = (
        "You are answering a request originating from Apple Shortcuts / Siri / Apple Watch. "
        "Lead with the answer. Avoid markdown tables. Prefer clear, spoken-language formatting."
    )
    if source == "watch":
        return base + " The user may read or listen from Apple Watch, so keep the response compact and direct."
    if source == "siri":
        return base + " The user may listen via Siri, so write naturally for speech."
    return base


def _json_error(message: str, status: int = 400) -> web.Response:
    return web.json_response({"error": message}, status=status)


def _set_conversation_status(app: web.Application, conversation: str, payload: Dict[str, Any]) -> None:
    app[_CONVERSATION_STATUS_KEY][conversation] = {
        **payload,
        "conversation": conversation,
    }


def _set_run_status(app: web.Application, run_id: str, payload: Dict[str, Any]) -> None:
    app[_RUN_STATUS_KEY][run_id] = {
        **payload,
        "run_id": run_id,
    }


def _speech_handoff_payload(data: Dict[str, Any]) -> Dict[str, Any]:
    allowed_keys = {
        "speech_mode",
        "voice_session_id",
        "turn_id",
        "transcript_source",
        "fast_transcript",
        "vad_timing",
        "interrupted_previous_reply",
        "input_latency_ms",
        "stt_model_fast",
        "stt_model_refined",
    }
    payload: Dict[str, Any] = {}
    for key in allowed_keys:
        if key in data and data[key] not in (None, "", {}):
            payload[key] = data[key]
    return payload


def _speech_handoff_prompt(handoff: Dict[str, Any]) -> Optional[str]:
    if not handoff:
        return None
    serialized = json.dumps(handoff, ensure_ascii=False, sort_keys=True)
    return (
        "Speech handoff metadata for this turn. Use it to adapt behavior, preserve turn identity, "
        "and prefer concise spoken-language output when speech_mode is set.\n"
        f"speech_handoff={serialized}"
    )


def _is_authorized(request: web.Request) -> bool:
    if not REQUIRE_AUTH:
        return True

    if not RELAY_KEY:
        logger.warning("APPLE_RELAY_KEY is not set; refusing all requests until configured")
        return False

    auth = request.headers.get("Authorization", "")
    if auth.startswith("Bearer ") and auth.removeprefix("Bearer ").strip() == RELAY_KEY:
        return True

    shortcut_key = request.headers.get("X-Shortcut-Key", "")
    return bool(shortcut_key) and shortcut_key == RELAY_KEY


def _get_session_db():
    from hermes_state import SessionDB

    return SessionDB()


def _get_memory_entries(target: str) -> list[str]:
    from tools.memory_tool import ENTRY_DELIMITER, get_memory_dir

    filename = "USER.md" if target == "user" else "MEMORY.md"
    path = get_memory_dir() / filename
    if not path.exists():
        return []
    text = path.read_text(encoding="utf-8").strip()
    if not text:
        return []
    return [entry.strip() for entry in text.split(ENTRY_DELIMITER) if entry.strip()]


def _get_jobs():
    from cron.jobs import list_jobs

    return list_jobs(include_disabled=True)


def _session_preview_text(messages: list[Dict[str, Any]]) -> str:
    for message in reversed(messages):
        content = _normalize_text(str(message.get("content") or ""))
        if content:
            return content[:280]
    return ""


def _normalize_session_summary(session: Dict[str, Any], messages: list[Dict[str, Any]]) -> Dict[str, Any]:
    source = str(session.get("source") or "unknown")
    title = _normalize_text(str(session.get("title") or "")) or source
    return {
        "id": session.get("id"),
        "title": title,
        "source": source,
        "started_at": session.get("started_at"),
        "ended_at": session.get("ended_at"),
        "message_count": int(session.get("message_count") or len(messages)),
        "tool_call_count": int(session.get("tool_call_count") or 0),
        "estimated_cost_usd": session.get("estimated_cost_usd"),
        "preview_text": _session_preview_text(messages),
    }


def _normalize_session_message(message: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "id": message.get("id"),
        "role": message.get("role") or "unknown",
        "content": message.get("content") or "",
        "timestamp": message.get("timestamp"),
        "tool_name": message.get("tool_name"),
    }


def _build_dashboard_summary(db) -> Dict[str, Any]:
    sessions = db.search_sessions(limit=200)
    source_counts = Counter(str(session.get("source") or "unknown") for session in sessions)
    total_tool_calls = sum(int(session.get("tool_call_count") or 0) for session in sessions)
    total_cost = sum(float(session.get("estimated_cost_usd") or 0) for session in sessions)
    active_sessions = sum(1 for session in sessions if session.get("ended_at") is None)
    recent_cutoff = time.time() - 86400
    recent_sessions = sum(1 for session in sessions if float(session.get("started_at") or 0) >= recent_cutoff)
    return {
        "total_sessions": int(db.session_count()),
        "active_sessions": active_sessions,
        "recent_sessions_24h": recent_sessions,
        "total_messages": int(db.message_count()),
        "total_tool_calls": total_tool_calls,
        "estimated_cost_usd": round(total_cost, 6),
        "top_sources": [
            {"source": source, "count": count}
            for source, count in source_counts.most_common(8)
        ],
    }


def _build_dashboard_sessions(db, *, limit: int, source: Optional[str], query: Optional[str] = None) -> Dict[str, Any]:
    normalized = []
    if query:
        source_filter = [source] if source else None
        matches = db.search_messages(query=query, limit=limit * 4, source_filter=source_filter)
        seen_ids: set[str] = set()
        for match in matches:
            session_id = str(match.get("session_id") or "")
            if not session_id or session_id in seen_ids:
                continue
            seen_ids.add(session_id)
            session = db.get_session(session_id)
            if not session:
                continue
            messages = db.get_messages(session_id)
            summary = _normalize_session_summary(session, messages)
            if match.get("snippet") and not summary.get("preview_text"):
                summary["preview_text"] = _normalize_text(str(match.get("snippet")))[:280]
            normalized.append(summary)
            if len(normalized) >= limit:
                break
    else:
        sessions = db.search_sessions(source=source, limit=limit)
        for session in sessions:
            messages = db.get_messages(str(session.get("id")))
            normalized.append(_normalize_session_summary(session, messages))
    return {
        "count": len(normalized),
        "sessions": normalized,
    }


def _build_session_detail(db, session_id: str) -> Optional[Dict[str, Any]]:
    session = db.get_session(session_id)
    if not session:
        return None
    messages = db.get_messages(session_id)
    return {
        "session": _normalize_session_summary(session, messages),
        "messages": [_normalize_session_message(message) for message in messages],
    }


def _build_memory_payload() -> Dict[str, Any]:
    memory_entries = _get_memory_entries("memory")
    user_entries = _get_memory_entries("user")
    return {
        "memory_entries": [
            {"id": f"memory-{index}", "text": text}
            for index, text in enumerate(memory_entries)
        ],
        "user_entries": [
            {"id": f"user-{index}", "text": text}
            for index, text in enumerate(user_entries)
        ],
        "memory_count": len(memory_entries),
        "user_count": len(user_entries),
    }


def _build_jobs_payload() -> Dict[str, Any]:
    jobs = _get_jobs()
    normalized = []
    for job in jobs:
        normalized.append({
            "id": job.get("id"),
            "name": job.get("name") or job.get("id"),
            "enabled": bool(job.get("enabled", True)),
            "state": job.get("state") or ("scheduled" if job.get("enabled", True) else "disabled"),
            "schedule_display": job.get("schedule_display") or job.get("schedule", {}).get("display") or "",
            "next_run_at": job.get("next_run_at"),
            "last_run_at": job.get("last_run_at"),
            "last_status": job.get("last_status"),
        })
    return {
        "jobs": normalized,
        "job_count": len(normalized),
        "active_job_count": sum(1 for job in normalized if job["enabled"]),
    }


def _get_mobile_gateway(app: web.Application):
    runner = app.get(_MOBILE_GATEWAY_RUNNER_KEY)
    adapter = app.get(_MOBILE_GATEWAY_ADAPTER_KEY)
    if runner is not None and adapter is not None:
        return runner, adapter

    from gateway.run import GatewayRunner

    runner = GatewayRunner()
    adapter = MobileGatewayAdapter(app)
    adapter.set_message_handler(runner._handle_message)
    adapter.set_session_store(runner.session_store)
    adapter.set_busy_session_handler(runner._handle_active_session_busy_message)
    runner.adapters[Platform.API_SERVER] = adapter
    app[_MOBILE_GATEWAY_RUNNER_KEY] = runner
    app[_MOBILE_GATEWAY_ADAPTER_KEY] = adapter
    return runner, adapter


async def _call_hermes(*, text: str, source: str, conversation: str) -> Dict[str, Any]:
    headers = {"Content-Type": "application/json"}
    if HERMES_API_KEY:
        headers["Authorization"] = f"Bearer {HERMES_API_KEY}"

    payload = {
        "model": HERMES_MODEL,
        "input": text,
        "instructions": _relay_instructions(source),
        "conversation": conversation,
        "store": True,
    }

    async with httpx.AsyncClient(timeout=None) as client:
        response = await client.post(f"{HERMES_BASE_URL}/responses", headers=headers, json=payload)
        response.raise_for_status()
        data = response.json()

    full_text = _extract_output_text(data)
    if not full_text:
        raise RelayError("Hermes returned no assistant text")
    data["_full_text"] = full_text
    return data


def _send_full_reply_to_telegram(full_text: str, *, source: str, conversation: str) -> Dict[str, Any]:
    message = (
        f"Apple relay request ({source}, conversation={conversation})\n\n"
        f"{full_text}"
    )
    raw = send_message_tool(
        {
            "action": "send",
            "target": TELEGRAM_TARGET,
            "message": message,
        }
    )
    try:
        parsed = json.loads(raw)
        if isinstance(parsed, dict):
            return parsed
    except Exception:
        pass
    return {"success": False, "error": f"Unexpected send_message_tool response: {raw}"}


async def _finish_background(
    app: web.Application,
    *,
    text: str,
    source: str,
    conversation: str,
    mirror_to_telegram: bool,
) -> None:
    try:
        hermes_data = await _call_hermes(text=text, source=source, conversation=conversation)
        full_text = hermes_data["_full_text"]
        if mirror_to_telegram:
            telegram_result = _send_full_reply_to_telegram(full_text, source=source, conversation=conversation)
            if not telegram_result.get("success"):
                logger.warning("Telegram mirror failed for background job: %s", telegram_result)
        _set_conversation_status(
            app,
            conversation,
            {
                "status": "completed",
                "reply_text": _make_short_reply(full_text, append_telegram_note=mirror_to_telegram),
                "full_text": full_text,
                "response_id": hermes_data.get("id"),
                "mirrored_to_telegram": False,
            },
        )
        logger.info("Completed background Apple relay request for conversation=%s", conversation)
    except Exception:
        _set_conversation_status(
            app,
            conversation,
            {
                "status": "failed",
                "reply_text": "Background reply failed.",
                "mirrored_to_telegram": False,
            },
        )
        logger.exception("Background Apple relay request failed for conversation=%s", conversation)
    finally:
        task = asyncio.current_task()
        if task is not None:
            app[_BACKGROUND_TASKS_KEY].discard(task)


async def health(_request: web.Request) -> web.Response:
    speech_gateway = get_unified_speech_gateway(_request.app)
    return web.json_response(
        {
            "status": "ok",
            "service": "hermes-mobile-gateway",
            "speech_gateway": speech_gateway.health_payload(),
        }
    )


async def conversation_status(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)

    conversation = _normalize_text(str(request.query.get("conversation", "")))
    if not conversation:
        return _json_error("Query parameter 'conversation' is required", status=400)

    state = request.app[_CONVERSATION_STATUS_KEY].get(conversation)
    if state is None:
        return web.json_response({"status": "not_found", "conversation": conversation})
    return web.json_response(state)


async def mobile_gateway_run_status(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)

    run_id = _normalize_text(str(request.match_info.get("run_id", "")))
    if not run_id:
        return _json_error("Run ID is required", status=400)

    state = request.app[_RUN_STATUS_KEY].get(run_id)
    if state is None:
        return web.json_response({"status": "not_found", "run_id": run_id}, status=404)
    return web.json_response(state)


async def mobile_gateway_cancel_run(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)

    run_id = _normalize_text(str(request.match_info.get("run_id", "")))
    if not run_id:
        return _json_error("Run ID is required", status=400)

    state = request.app[_MOBILE_GATEWAY_RUNS_KEY].get(run_id)
    if state is None:
        existing = request.app[_RUN_STATUS_KEY].get(run_id)
        if existing is not None:
            return web.json_response(existing)
        return _json_error(f"Run not found: {run_id}", status=404)

    if state.get("cancel_requested"):
        return web.json_response(
            request.app[_RUN_STATUS_KEY].get(run_id, {"status": "cancelled", "run_id": run_id})
        )

    conversation = state["conversation"]
    session_key = state["session_key"]
    source = state["source"]
    state["cancel_requested"] = True

    runner, _adapter = _get_mobile_gateway(request.app)
    try:
        await runner._interrupt_and_clear_session(
            session_key,
            source,
            interrupt_reason="mobile_run_cancelled",
            invalidation_reason="mobile_run_cancel",
        )
    except Exception:
        logger.exception("Mobile gateway cancel interrupt failed run_id=%s session_key=%s", run_id, session_key)

    cancellation_payload = {
        "status": "cancelled",
        "reply_text": "Hermes run cancelled by client.",
        "full_text": None,
        "conversation": conversation,
        "session_key": session_key,
        "session_id": state.get("session_id"),
        "speech_handoff": state.get("speech_handoff") or None,
        "mirrored_to_telegram": False,
    }
    _set_run_status(request.app, run_id, cancellation_payload)
    _set_conversation_status(
        request.app,
        conversation,
        {
            "status": "cancelled",
            "reply_text": "Hermes run cancelled by client.",
            "full_text": None,
            "mirrored_to_telegram": False,
            "run_id": run_id,
        },
    )

    future = state.get("completion_future")
    if future is not None and not future.done():
        future.set_exception(RelayError("Hermes run cancelled by client."))
    queue = state.get("queue")
    if queue is not None:
        queue.put_nowait(
            {
                "event": "run.cancelled",
                "status": "cancelled",
                "run_id": run_id,
                "conversation": conversation,
                "session_key": session_key,
                "session_id": state.get("session_id"),
                "error": "Hermes run cancelled by client.",
            }
        )
    logger.info(
        "Mobile gateway run cancelled run_id=%s conversation=%s session_key=%s",
        run_id,
        conversation,
        session_key,
    )
    return web.json_response(request.app[_RUN_STATUS_KEY][run_id])


async def dashboard_summary(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)
    try:
        db = _get_session_db()
        return web.json_response(_build_dashboard_summary(db))
    except Exception:
        logger.exception("Failed to build dashboard summary")
        return _json_error("Dashboard summary unavailable", status=503)


async def dashboard_sessions(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)
    source = _normalize_text(str(request.query.get("source", ""))) or None
    query = _normalize_text(str(request.query.get("q", ""))) or None
    try:
        limit = max(1, min(int(request.query.get("limit", 20)), 100))
    except Exception:
        return _json_error("Query parameter 'limit' must be an integer", status=400)
    try:
        db = _get_session_db()
        return web.json_response(_build_dashboard_sessions(db, limit=limit, source=source, query=query))
    except Exception:
        logger.exception("Failed to build dashboard sessions list")
        return _json_error("Dashboard sessions unavailable", status=503)


async def dashboard_session_detail(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)
    session_id = _normalize_text(str(request.match_info.get("session_id", "")))
    if not session_id:
        return _json_error("Session ID is required", status=400)
    try:
        db = _get_session_db()
        payload = _build_session_detail(db, session_id)
        if payload is None:
            return _json_error("Session not found", status=404)
        return web.json_response(payload)
    except Exception:
        logger.exception("Failed to build dashboard session detail")
        return _json_error("Dashboard session unavailable", status=503)


async def dashboard_memory(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)
    try:
        return web.json_response(_build_memory_payload())
    except Exception:
        logger.exception("Failed to build dashboard memory payload")
        return _json_error("Dashboard memory unavailable", status=503)


async def dashboard_jobs(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)
    try:
        return web.json_response(_build_jobs_payload())
    except Exception:
        logger.exception("Failed to build dashboard jobs payload")
        return _json_error("Dashboard jobs unavailable", status=503)


async def api_jobs(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)
    try:
        return web.json_response(_build_jobs_payload())
    except Exception:
        logger.exception("Failed to build /api/jobs payload")
        return _json_error("Jobs unavailable", status=503)


async def mobile_gateway_run(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)

    if len(request.app[_MOBILE_GATEWAY_RUNS_KEY]) >= _MAX_CONCURRENT_MOBILE_RUNS:
        return _json_error("Too many concurrent mobile runs", status=429)

    try:
        data = await request.json()
    except Exception:
        return _json_error("Expected a JSON request body", status=400)

    text = _normalize_text(str(data.get("input", "")))
    if not text:
        return _json_error("Field 'input' is required", status=400)

    conversation = _normalize_text(str(data.get("conversation", ""))) or "ios-app-hermes"
    client_id = _normalize_text(
        str(data.get("client_id") or request.headers.get("X-Hermes-Client-Id") or "ios-app")
    ) or "ios-app"
    instructions = _normalize_text(str(data.get("instructions", ""))) or None
    speech_handoff = _speech_handoff_payload(data)
    speech_handoff_prompt = _speech_handoff_prompt(speech_handoff)
    if speech_handoff_prompt:
        instructions = ((instructions or "") + ("\n\n" if instructions else "") + speech_handoff_prompt).strip()

    runner, adapter = _get_mobile_gateway(request.app)
    source = _build_mobile_source(conversation, client_id)
    session_key = runner._session_key_for_source(source)
    run_id = f"mobrun_{uuid.uuid4().hex}"
    queue: "asyncio.Queue[Optional[Dict[str, Any]]]" = asyncio.Queue()
    completion_future: "asyncio.Future[None]" = asyncio.get_running_loop().create_future()

    state: Dict[str, Any] = {
        "queue": queue,
        "conversation": conversation,
        "session_key": session_key,
        "session_id": None,
        "source": source,
        "chat_id": source.chat_id,
        "completion_future": completion_future,
        "stream_text": "",
        "final_text": "",
        "last_status": None,
        "speech_handoff": speech_handoff,
        "typing_notified": False,
        "stream_message_id": None,
        "created_at": time.time(),
    }
    adapter.register_run(run_id, state)
    _set_conversation_status(
        request.app,
        conversation,
        {
            "status": "pending",
            "reply_text": "Hermes is working on it now.",
            "full_text": None,
            "mirrored_to_telegram": False,
            "run_id": run_id,
        },
    )
    _set_run_status(
        request.app,
        run_id,
        {
            "status": "pending",
            "reply_text": "Hermes is working on it now.",
            "full_text": None,
            "conversation": conversation,
            "session_key": session_key,
            "session_id": None,
            "speech_handoff": speech_handoff or None,
            "mirrored_to_telegram": False,
        },
    )

    async def _execute_gateway_run() -> None:
        try:
            queue.put_nowait(
                {
                    "event": "run.started",
                    "status": "started",
                    "run_id": run_id,
                    "conversation": conversation,
                    "session_key": session_key,
                }
            )
            event = MessageEvent(
                text=text,
                message_type=MessageType.TEXT,
                source=source,
                message_id=run_id,
                channel_prompt=instructions,
                internal=True,
            )
            await adapter.handle_message(event)
            await completion_future
            try:
                runner.session_store._ensure_loaded()
                entry = runner.session_store._entries.get(session_key)
                if entry:
                    state["session_id"] = entry.session_id
            except Exception:
                pass

            final_text = state.get("final_text") or state.get("stream_text")
            if not final_text:
                raise RelayError("Hermes gateway run finished without assistant text")

            _set_conversation_status(
                request.app,
                conversation,
                {
                    "status": "completed",
                    "reply_text": _make_short_reply(final_text),
                    "full_text": final_text,
                    "mirrored_to_telegram": False,
                    "run_id": run_id,
                },
            )
            _set_run_status(
                request.app,
                run_id,
                {
                    "status": "completed",
                    "reply_text": _make_short_reply(final_text),
                    "full_text": final_text,
                    "conversation": conversation,
                    "session_key": session_key,
                    "session_id": state.get("session_id"),
                    "speech_handoff": speech_handoff or None,
                    "mirrored_to_telegram": False,
                },
            )
            logger.info(
                "Mobile gateway run completed run_id=%s conversation=%s session_key=%s session_id=%s chars=%d",
                run_id,
                conversation,
                session_key,
                state.get("session_id"),
                len(final_text),
            )
            queue.put_nowait(
                {
                    "event": "run.completed",
                    "status": "completed",
                    "run_id": run_id,
                    "conversation": conversation,
                    "session_key": session_key,
                    "session_id": state.get("session_id"),
                    "output": final_text,
                }
            )
        except Exception as exc:
            status_value = "cancelled" if state.get("cancel_requested") else "failed"
            error_text = str(exc) or ("Hermes mobile gateway run cancelled." if status_value == "cancelled" else "Hermes mobile gateway run failed.")
            logger.exception(
                "Mobile gateway run failed run_id=%s conversation=%s session_key=%s",
                run_id,
                conversation,
                session_key,
            )
            _set_conversation_status(
                request.app,
                conversation,
                {
                    "status": status_value,
                    "reply_text": error_text,
                    "full_text": None,
                    "mirrored_to_telegram": False,
                    "run_id": run_id,
                },
            )
            _set_run_status(
                request.app,
                run_id,
                {
                    "status": status_value,
                    "reply_text": error_text,
                    "full_text": None,
                    "conversation": conversation,
                    "session_key": session_key,
                    "session_id": state.get("session_id"),
                    "speech_handoff": speech_handoff or None,
                    "mirrored_to_telegram": False,
                },
            )
            queue.put_nowait(
                {
                    "event": "run.cancelled" if status_value == "cancelled" else "run.failed",
                    "status": status_value,
                    "run_id": run_id,
                    "conversation": conversation,
                    "session_key": session_key,
                    "session_id": state.get("session_id"),
                    "error": error_text,
                }
            )
        finally:
            queue.put_nowait(None)

    task = asyncio.create_task(_execute_gateway_run())
    request.app[_MOBILE_GATEWAY_TASKS_KEY].add(task)
    task.add_done_callback(request.app[_MOBILE_GATEWAY_TASKS_KEY].discard)
    state["task"] = task
    logger.info(
        "Mobile gateway run accepted run_id=%s conversation=%s session_key=%s client_id=%s",
        run_id,
        conversation,
        session_key,
        client_id,
    )

    return web.json_response(
        {
            "run_id": run_id,
            "status": "started",
            "conversation": conversation,
            "session_key": session_key,
            "session_id": state.get("session_id"),
            "speech_handoff": speech_handoff or None,
        },
        status=202,
    )


async def _write_event_stream_chunk(
    response: web.StreamResponse,
    chunk: bytes,
    *,
    run_id: str,
    event_type: str,
) -> bool:
    try:
        await response.write(chunk)
        return True
    except (ClientConnectionResetError, ConnectionResetError, BrokenPipeError):
        logger.info("Mobile gateway SSE client disconnected run_id=%s event=%s", run_id, event_type)
        return False


async def mobile_gateway_run_events(request: web.Request) -> web.StreamResponse:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)

    run_id = _normalize_text(str(request.match_info.get("run_id", "")))
    if not run_id:
        return _json_error("Run ID is required", status=400)

    state = request.app[_MOBILE_GATEWAY_RUNS_KEY].get(run_id)
    if state is None:
        return _json_error(f"Run not found: {run_id}", status=404)

    response = web.StreamResponse(
        status=200,
        headers={
            "Content-Type": "text/event-stream",
            "Cache-Control": "no-cache",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )
    await response.prepare(request)

    queue: "asyncio.Queue[Optional[Dict[str, Any]]]" = state["queue"]
    try:
        while True:
            try:
                event = await asyncio.wait_for(queue.get(), timeout=30.0)
            except asyncio.TimeoutError:
                wrote_keepalive = await _write_event_stream_chunk(
                    response,
                    b": keep-alive\n\n",
                    run_id=run_id,
                    event_type="keep-alive",
                )
                if not wrote_keepalive:
                    break
                continue
            if event is None:
                break
            payload = json.dumps(event, ensure_ascii=False)
            wrote_event = await _write_event_stream_chunk(
                response,
                f"data: {payload}\n\n".encode("utf-8"),
                run_id=run_id,
                event_type=str(event.get("event", "unknown")),
            )
            if not wrote_event:
                break
    finally:
        task = state.get("task")
        if task is None or task.done():
            request.app[_MOBILE_GATEWAY_RUNS_KEY].pop(run_id, None)
    return response


async def shortcut(request: web.Request) -> web.Response:
    if not _is_authorized(request):
        return _json_error("Unauthorized", status=401)

    try:
        data = await request.json()
    except Exception:
        return _json_error("Expected a JSON request body", status=400)

    text = _normalize_text(str(data.get("text", "")))
    if not text:
        return _json_error("Field 'text' is required", status=400)

    source = _normalize_text(str(data.get("source", "iphone"))).lower() or "iphone"
    response_mode = _normalize_text(str(data.get("response_mode", "auto"))).lower() or "auto"
    speak_full = bool(data.get("speak_full", False))
    mirror_to_telegram = bool(data.get("mirror_to_telegram", SEND_TELEGRAM))
    conversation = _normalize_text(str(data.get("conversation", ""))) or f"{CONVERSATION_PREFIX}-{source}"
    sync_timeout = float(data.get("sync_timeout_seconds", SYNC_TIMEOUT))

    if response_mode not in {"auto", "short", "hybrid", "full", "async"}:
        return _json_error("response_mode must be one of: auto, short, hybrid, full, async", status=400)

    logger.info(
        "Apple relay request source=%s mode=%s conversation=%s chars=%d",
        source,
        response_mode,
        conversation,
        len(text),
    )
    _set_conversation_status(
        request.app,
        conversation,
        {
            "status": "pending",
            "reply_text": "Working on it now. Stay in the app and I will keep this conversation updated.",
            "mirrored_to_telegram": False,
        },
    )

    async def _run_and_format() -> Dict[str, Any]:
        hermes_data = await _call_hermes(text=text, source=source, conversation=conversation)
        full_text = hermes_data["_full_text"]
        mirrored = False
        telegram_result: Optional[Dict[str, Any]] = None
        if mirror_to_telegram:
            telegram_result = _send_full_reply_to_telegram(full_text, source=source, conversation=conversation)
            mirrored = bool(telegram_result.get("success"))
        if response_mode == "full" or speak_full:
            reply_text = full_text
        elif response_mode in {"short", "hybrid", "auto"}:
            reply_text = _make_short_reply(full_text, append_telegram_note=mirror_to_telegram)
        else:
            reply_text = _make_short_reply(full_text, append_telegram_note=mirror_to_telegram)
        return {
            "status": "completed",
            "reply_text": reply_text,
            "full_text": full_text if response_mode == "full" or speak_full else None,
            "response_id": hermes_data.get("id"),
            "conversation": conversation,
            "mirrored_to_telegram": mirrored,
            "telegram_result": telegram_result,
        }

    if response_mode == "async":
        task = asyncio.create_task(
            _finish_background(
                request.app,
                text=text,
                source=source,
                conversation=conversation,
                mirror_to_telegram=mirror_to_telegram,
            )
        )
        request.app[_BACKGROUND_TASKS_KEY].add(task)
        return web.json_response(
            {
                "status": "accepted",
                "reply_text": "Working on it now. Stay in the app and I will keep this conversation updated.",
                "conversation": conversation,
                "mirrored_to_telegram": False,
            },
            status=202,
        )

    try:
        result = await asyncio.wait_for(_run_and_format(), timeout=sync_timeout)
        _set_conversation_status(request.app, conversation, result)
        return web.json_response(result)
    except asyncio.TimeoutError:
        task = asyncio.create_task(
            _finish_background(
                request.app,
                text=text,
                source=source,
                conversation=conversation,
                mirror_to_telegram=mirror_to_telegram,
            )
        )
        request.app[_BACKGROUND_TASKS_KEY].add(task)
        return web.json_response(
            {
                "status": "accepted",
                "reply_text": "I am still working on that. Stay in the app and I will keep this conversation updated.",
                "conversation": conversation,
                "mirrored_to_telegram": False,
            },
            status=202,
        )
    except httpx.HTTPStatusError as exc:
        logger.exception("Hermes API returned an HTTP error")
        detail = exc.response.text[:800] if exc.response is not None else str(exc)
        return _json_error(f"Hermes API error: {detail}", status=502)
    except RelayError as exc:
        logger.exception("Relay failed to extract a usable response")
        return _json_error(str(exc), status=502)
    except Exception:
        logger.exception("Unexpected Apple relay failure")
        return _json_error("Unexpected relay error", status=500)


async def _on_cleanup(app: web.Application) -> None:
    tasks = list(app[_BACKGROUND_TASKS_KEY]) + list(app[_MOBILE_GATEWAY_TASKS_KEY])
    if tasks:
        await asyncio.gather(*tasks, return_exceptions=True)


def create_app() -> web.Application:
    from scripts.mac_session_bridge import SessionDBSessionProvider, register_bridge_routes

    app = web.Application()
    app[_BACKGROUND_TASKS_KEY] = set()
    app[_CONVERSATION_STATUS_KEY] = {}
    app[_RUN_STATUS_KEY] = {}
    app[_MOBILE_GATEWAY_RUNS_KEY] = {}
    app[_MOBILE_GATEWAY_TASKS_KEY] = set()
    app.add_routes([
        web.get("/health", health),
        web.get("/api/jobs", api_jobs),
        web.get("/shortcut/status", conversation_status),
        web.get("/gateway/mobile/runs/{run_id}/status", mobile_gateway_run_status),
        web.post("/gateway/mobile/runs/{run_id}/cancel", mobile_gateway_cancel_run),
        web.get("/dashboard/summary", dashboard_summary),
        web.get("/dashboard/sessions", dashboard_sessions),
        web.get("/dashboard/session/{session_id}", dashboard_session_detail),
        web.get("/dashboard/memory", dashboard_memory),
        web.get("/dashboard/jobs", dashboard_jobs),
        web.post("/gateway/mobile/runs", mobile_gateway_run),
        web.get("/gateway/mobile/runs/{run_id}/events", mobile_gateway_run_events),
        web.post("/shortcut", shortcut),
    ])
    register_bridge_routes(
        app,
        session_provider=SessionDBSessionProvider(),
    )
    register_unified_speech_gateway_routes(app, authorize=_is_authorized)
    app.on_cleanup.append(_on_cleanup)
    return app


def main() -> None:
    if REQUIRE_AUTH and not RELAY_KEY:
        raise SystemExit("APPLE_RELAY_KEY must be set before starting the relay when APPLE_RELAY_REQUIRE_AUTH is enabled")
    logger.info("Starting Hermes mobile gateway on http://%s:%s", HOST, PORT)
    logger.info("Gateway auth required: %s", REQUIRE_AUTH)
    logger.info("Shortcut compatibility still points at Hermes core via %s/responses", HERMES_BASE_URL)
    web.run_app(create_app(), host=HOST, port=PORT)


if __name__ == "__main__":
    main()
