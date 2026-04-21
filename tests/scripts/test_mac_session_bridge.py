import asyncio
from pathlib import Path

from aiohttp.test_utils import AioHTTPTestCase

from scripts import mac_session_bridge as bridge


class FakeSessionProvider:
    def list_sessions(self):
        return [
            {"id": "sess-main", "title": "Main worker", "source": "codex", "status": "active"},
            {"id": "sess-review", "title": "Review worker", "source": "codex", "status": "idle"},
        ]


class FakeSessionDB:
    def __init__(self, rows):
        self._rows = rows

    def list_sessions_rich(self, limit=20):
        return self._rows[:limit]


class FakeVoiceRuntime:
    def __init__(self):
        self.calls = []

    async def transcribe(self, audio_chunks, *, sample_rate_hz=16_000, channels=1):
        self.calls.append(
            {
                "audio_chunks": list(audio_chunks),
                "sample_rate_hz": sample_rate_hz,
                "channels": channels,
            }
        )
        return "run the smoke test"


class FailingVoiceRuntime:
    async def transcribe(self, audio_chunks, *, sample_rate_hz=16_000, channels=1):
        raise RuntimeError("Transcription response did not include a text field")


class FakeSessionRunner:
    async def send_turn(self, session_id, text):
        return {"summary": f"Finished: {text}"}


def test_publish_needs_attention_when_session_runner_fails():
    event = bridge._compress_event(
        "sess-main",
        {
            "event": "run.failed",
            "summary": "Pinned session unavailable",
        },
    )

    assert event == {
        "type": "assistant.needs_attention",
        "payload": {"summary": "Pinned session unavailable", "session_id": "sess-main"},
    }


def test_session_db_provider_formats_recent_sessions():
    provider = bridge.SessionDBSessionProvider(
        db=FakeSessionDB(
            [
                {
                    "id": "sess-cli",
                    "title": "Current coding thread",
                    "source": "cli",
                    "last_active": 2_000_000_000,
                    "message_count": 12,
                    "preview": "investigate the relay",
                },
                {
                    "id": "sess-empty",
                    "title": None,
                    "source": "api_server",
                    "last_active": 1_999_999_000,
                    "message_count": 0,
                    "preview": "",
                },
            ]
        ),
        now=lambda: 2_000_000_100,
    )

    sessions = provider.list_sessions()

    assert sessions == [
        {
            "id": "sess-cli",
            "title": "Current coding thread",
            "source": "cli",
            "status": "active",
        }
    ]


def test_bridge_voice_runtime_bootstraps_argmax_when_runtime_is_unreachable():
    calls = []

    class FakeResult:
        def __init__(self, text):
            self.text = text

    async def fake_transcribe_impl(*args, **kwargs):
        calls.append("transcribe")
        if len([entry for entry in calls if entry == "transcribe"]) == 1:
            raise OSError("connect failed to 127.0.0.1:50060")
        return FakeResult("recovered transcript")

    def fake_bootstrap_runner():
        calls.append("bootstrap")

    async def fake_ready_check():
        calls.append("ready")

    runtime = bridge.BridgeVoiceRuntime(
        transcribe_impl=fake_transcribe_impl,
        bootstrap_runner=fake_bootstrap_runner,
        ready_check=fake_ready_check,
    )

    result = asyncio.run(runtime.transcribe(["AAAA"]))

    assert result == "recovered transcript"
    assert calls == ["transcribe", "bootstrap", "ready", "transcribe"]


def test_file_backed_pinned_session_store_persists_binding(tmp_path: Path):
    store = bridge.FileBackedPinnedSessionStore(path=tmp_path / "binding.json")

    store.set("sess-main")
    reloaded = bridge.FileBackedPinnedSessionStore(path=tmp_path / "binding.json")

    assert reloaded.get() == "sess-main"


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


class TestMacSessionBridgeWS(AioHTTPTestCase):
    async def get_application(self):
        return bridge.create_app(session_provider=FakeSessionProvider())

    async def test_ws_rejects_missing_session_id(self):
        response = await self.client.request("GET", "/assistant/ws")
        assert response.status == 400
        data = await response.json()
        assert data == {"error": "session_id is required"}

    async def test_ws_starts_with_bound_event(self):
        ws = await self.client.ws_connect("/assistant/ws?session_id=sess-main")
        message = await ws.receive_json()
        assert message == {
            "type": "assistant.bound",
            "payload": {"session_id": "sess-main"},
        }

    async def test_publish_progress_event_is_compressed_for_clients(self):
        app = self.app
        ws = await self.client.ws_connect("/assistant/ws?session_id=sess-main")
        await ws.receive_json()  # consume assistant.bound

        await bridge.publish_session_event(
            app,
            "sess-main",
            {"event": "tool.started", "tool_name": "pytest", "preview": "Running tests"},
        )

        message = await ws.receive_json()
        assert message == {
            "type": "assistant.tool",
            "payload": {"summary": "pytest: Running tests", "session_id": "sess-main"},
        }

    async def test_publish_event_stays_scoped_to_matching_session(self):
        app = self.app
        ws_main = await self.client.ws_connect("/assistant/ws?session_id=sess-main")
        await ws_main.receive_json()  # consume assistant.bound
        ws_review = await self.client.ws_connect("/assistant/ws?session_id=sess-review")
        await ws_review.receive_json()  # consume assistant.bound

        await bridge.publish_session_event(
            app,
            "sess-main",
            {"event": "tool.started", "tool_name": "pytest", "preview": "Running tests"},
        )

        main_message = await ws_main.receive_json()
        assert main_message == {
            "type": "assistant.tool",
            "payload": {"summary": "pytest: Running tests", "session_id": "sess-main"},
        }
        try:
            await asyncio.wait_for(ws_review.receive(), timeout=0.1)
            assert False, "sess-review unexpectedly received a sess-main event"
        except asyncio.TimeoutError:
            pass
        await asyncio.wait_for(ws_review.close(), timeout=0.5)


class TestMacSessionBridgeVoice(AioHTTPTestCase):
    async def get_application(self):
        self.voice_runtime = FakeVoiceRuntime()
        return bridge.create_app(
            session_provider=FakeSessionProvider(),
            voice_runtime=self.voice_runtime,
            session_runner=FakeSessionRunner(),
        )

    async def test_audio_commit_emits_transcribing_and_completed_events(self):
        ws = await self.client.ws_connect("/assistant/ws?session_id=sess-main")
        await ws.receive_json()  # assistant.bound

        await ws.send_json(
            {
                "type": "audio.chunk",
                "payload": {
                    "audio_base64": "AAAA",
                    "sequence": 1,
                    "sample_rate_hz": 48_000,
                    "channel_count": 1,
                },
            }
        )
        await ws.send_json({"type": "audio.commit", "payload": {}})

        transcribing = await ws.receive_json()
        transcript = await ws.receive_json()
        progress = await ws.receive_json()
        completed = await ws.receive_json()

        assert transcribing == {
            "type": "assistant.transcribing",
            "payload": {"session_id": "sess-main"},
        }
        assert transcript == {
            "type": "assistant.transcript",
            "payload": {"text": "run the smoke test", "session_id": "sess-main"},
        }
        assert progress == {
            "type": "assistant.progress",
            "payload": {"summary": "Hermes is working on your request.", "session_id": "sess-main"},
        }
        assert completed == {
            "type": "assistant.completed",
            "payload": {"summary": "Finished: run the smoke test", "session_id": "sess-main"},
        }
        assert self.voice_runtime.calls == [
            {
                "audio_chunks": ["AAAA"],
                "sample_rate_hz": 48_000,
                "channels": 1,
            }
        ]


class TestMacSessionBridgeVoiceFailure(AioHTTPTestCase):
    async def get_application(self):
        return bridge.create_app(
            session_provider=FakeSessionProvider(),
            voice_runtime=FailingVoiceRuntime(),
            session_runner=FakeSessionRunner(),
        )

    async def test_audio_commit_maps_stt_errors_to_user_friendly_attention_copy(self):
        ws = await self.client.ws_connect("/assistant/ws?session_id=sess-main")
        await ws.receive_json()  # assistant.bound

        await ws.send_json(
            {
                "type": "audio.chunk",
                "payload": {
                    "audio_base64": "AAAA",
                    "sequence": 1,
                    "sample_rate_hz": 48_000,
                    "channel_count": 1,
                },
            }
        )
        await ws.send_json({"type": "audio.commit", "payload": {}})

        transcribing = await ws.receive_json()
        attention = await ws.receive_json()

        assert transcribing == {
            "type": "assistant.transcribing",
            "payload": {"session_id": "sess-main"},
        }
        assert attention == {
            "type": "assistant.needs_attention",
            "payload": {"summary": "Voice transcription unavailable", "session_id": "sess-main"},
        }
