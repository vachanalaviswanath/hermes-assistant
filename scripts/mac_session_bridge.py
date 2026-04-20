from __future__ import annotations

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


def create_app(
    session_provider,
    pinned_session_store: InMemoryPinnedSessionStore | None = None,
) -> web.Application:
    app = web.Application()
    app[SESSION_PROVIDER_KEY] = session_provider
    app[PINNED_SESSION_STORE_KEY] = pinned_session_store or InMemoryPinnedSessionStore()
    app.router.add_get("/assistant/sessions", list_sessions)
    app.router.add_get("/assistant/session-binding", get_binding)
    app.router.add_post("/assistant/session-binding", set_binding)
    return app
