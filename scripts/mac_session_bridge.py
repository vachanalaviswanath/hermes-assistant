from __future__ import annotations

import asyncio

from aiohttp import WSMsgType
from aiohttp import web

SESSION_PROVIDER_KEY = web.AppKey("session_provider", object)
PINNED_SESSION_STORE_KEY = web.AppKey("pinned_session_store", object)


class InMemoryPinnedSessionStore:
    def __init__(self) -> None:
        self._session_id: str | None = None

    def get(self) -> str | None:
        return self._session_id

    def set(self, session_id: str) -> None:
        self._session_id = session_id


def _compress_event(session_id: str, event: dict) -> dict:
    if event["event"] == "tool.started":
        preview = event.get("preview", "")
        summary = f'{event["tool_name"]}: {preview}'.strip(": ")
        return {"type": "assistant.tool", "payload": {"summary": summary, "session_id": session_id}}
    if event["event"] == "run.completed":
        return {"type": "assistant.completed", "payload": {"summary": event["summary"], "session_id": session_id}}
    return {
        "type": "assistant.progress",
        "payload": {"summary": event.get("summary", "Working"), "session_id": session_id},
    }


async def list_sessions(request: web.Request) -> web.Response:
    provider = request.app[SESSION_PROVIDER_KEY]
    return web.json_response({"sessions": provider.list_sessions()})


async def get_binding(request: web.Request) -> web.Response:
    store = request.app[PINNED_SESSION_STORE_KEY]
    return web.json_response({"session_id": store.get()})


async def set_binding(request: web.Request) -> web.Response:
    payload = await request.json()
    session_id = payload.get("session_id") if isinstance(payload, dict) else None
    if not isinstance(session_id, str):
        return web.json_response({"error": "session_id is required"}, status=400)
    request.app[PINNED_SESSION_STORE_KEY].set(session_id)
    return web.json_response({"session_id": session_id})


async def publish_session_event(app: web.Application, session_id: str, event: dict) -> None:
    listeners = app["ws_clients"].get(session_id, set())
    compressed = _compress_event(session_id, event)
    for ws in list(listeners):
        await ws.send_json(compressed)


async def assistant_ws(request: web.Request) -> web.WebSocketResponse:
    session_id = request.query.get("session_id", "").strip()
    if not session_id:
        return web.json_response({"error": "session_id is required"}, status=400)
    ws = web.WebSocketResponse()
    await ws.prepare(request)

    listeners = request.app["ws_clients"].setdefault(session_id, set())
    listeners.add(ws)
    await ws.send_json({"type": "assistant.bound", "payload": {"session_id": session_id}})

    async for message in ws:
        if message.type == WSMsgType.ERROR:
            break

    listeners.discard(ws)
    return ws


def create_app(
    session_provider,
    pinned_session_store: InMemoryPinnedSessionStore | None = None,
) -> web.Application:
    app = web.Application()
    app[SESSION_PROVIDER_KEY] = session_provider
    app[PINNED_SESSION_STORE_KEY] = pinned_session_store or InMemoryPinnedSessionStore()
    app["ws_clients"] = {}
    app.router.add_get("/assistant/sessions", list_sessions)
    app.router.add_get("/assistant/session-binding", get_binding)
    app.router.add_post("/assistant/session-binding", set_binding)
    app.router.add_get("/assistant/ws", assistant_ws)
    return app
