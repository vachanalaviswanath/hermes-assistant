from aiohttp.test_utils import AioHTTPTestCase

from scripts import mac_session_bridge as bridge


class FakeSessionProvider:
    def list_sessions(self):
        return [
            {"id": "sess-main", "title": "Main worker", "source": "codex", "status": "active"},
            {"id": "sess-review", "title": "Review worker", "source": "codex", "status": "idle"},
        ]


class TestMacSessionBridgeHTTP(AioHTTPTestCase):
    async def get_application(self):
        return bridge.create_app(session_provider=FakeSessionProvider())

    async def test_list_sessions_returns_live_sessions(self):
        response = await self.client.request("GET", "/assistant/sessions")
        assert response.status == 200
        data = await response.json()
        assert [row["id"] for row in data["sessions"]] == ["sess-main", "sess-review"]

    async def test_set_and_get_pinned_session_binding(self):
        response = await self.client.request("POST", "/assistant/session-binding", json={"session_id": "sess-main"})
        assert response.status == 200

        response = await self.client.request("GET", "/assistant/session-binding")
        data = await response.json()
        assert data == {"session_id": "sess-main"}

    async def test_set_binding_rejects_missing_session_id(self):
        response = await self.client.request("POST", "/assistant/session-binding", json={})
        assert response.status == 400
        data = await response.json()
        assert data == {"error": "session_id is required"}
