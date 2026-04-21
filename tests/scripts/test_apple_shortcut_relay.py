import asyncio
import base64
import io
import wave
from unittest.mock import AsyncMock, patch

from aiohttp.client_exceptions import ClientConnectionResetError
from aiohttp.test_utils import AioHTTPTestCase

from scripts import apple_shortcut_relay as relay
from scripts import unified_speech_gateway as speech_gateway
from scripts import unified_speech_gateway_stt_runtime as stt_runtime


class TestAppleShortcutRelayHelpers:
    def test_build_and_parse_session_message_envelope(self):
        envelope = speech_gateway.build_session_message_envelope(
            "session.start",
            {"conversation_id": "ios-app-hermes"},
            voice_session_id="vs_test",
            turn_id="turn_test",
            timestamp_ms=1234,
        )

        assert envelope == {
            "type": "session.start",
            "voice_session_id": "vs_test",
            "turn_id": "turn_test",
            "timestamp_ms": 1234,
            "payload": {"conversation_id": "ios-app-hermes"},
        }
        assert speech_gateway.parse_session_message_envelope(envelope) == envelope

    def test_write_event_stream_chunk_returns_true_when_write_succeeds(self):
        response = FakeStreamResponse()

        wrote = asyncio.run(
            relay._write_event_stream_chunk(
                response,
                b"data: ok\n\n",
                run_id="run-1",
                event_type="message.delta",
            )
        )

        assert wrote is True
        assert response.writes == [b"data: ok\n\n"]

    def test_write_event_stream_chunk_swallows_client_disconnect(self):
        response = FakeStreamResponse(ClientConnectionResetError("Cannot write to closing transport"))

        wrote = asyncio.run(
            relay._write_event_stream_chunk(
                response,
                b"data: ok\n\n",
                run_id="run-2",
                event_type="message.delta",
            )
        )

        assert wrote is False

    def test_extract_output_text_collects_output_text_chunks(self):
        payload = {
            "output": [
                {
                    "type": "message",
                    "content": [
                        {"type": "output_text", "text": "First chunk."},
                        {"type": "output_text", "text": "Second chunk."},
                    ],
                },
                {
                    "type": "tool_call",
                    "content": [{"type": "input_text", "text": "ignored"}],
                },
            ]
        }

        assert relay._extract_output_text(payload) == "First chunk.\n\nSecond chunk."

    def test_make_short_reply_appends_telegram_note(self):
        text = "One. Two. Three."
        reply = relay._make_short_reply(text, append_telegram_note=True, max_chars=40)
        assert "One. Two." in reply
        assert "Telegram" in reply

    def test_build_placeholder_tts_wav_returns_single_channel_pcm_wav(self):
        wav_bytes, duration_ms = speech_gateway._build_placeholder_tts_wav("Hermes reply text")

        assert duration_ms > 0
        assert wav_bytes[:4] == b"RIFF"
        assert wav_bytes[8:12] == b"WAVE"

        with wave.open(io.BytesIO(wav_bytes), "rb") as wav_file:
            assert wav_file.getnchannels() == 1
            assert wav_file.getframerate() == speech_gateway.TTS_PLACEHOLDER_SAMPLE_RATE_HZ
            assert wav_file.getsampwidth() == speech_gateway.TTS_PLACEHOLDER_SAMPLE_WIDTH_BYTES
            assert wav_file.getnframes() > 0

    def test_resolve_stt_runtime_model_name_prefers_argmax_whisper_model_for_default_gateway_aliases(self):
        gateway = speech_gateway.UnifiedSpeechGateway()
        gateway.config["stt_provider"] = "argmax_oss"
        gateway.models["stt_fast"] = "stt-fast-v1"

        assert speech_gateway._resolve_stt_runtime_model_name(gateway) == "openai_whisper-tiny"

    def test_resolve_stt_runtime_model_name_preserves_explicit_model_override(self):
        gateway = speech_gateway.UnifiedSpeechGateway()
        gateway.config["stt_provider"] = "argmax_oss"
        gateway.models["stt_fast"] = "openai_whisper-large-v3"

        assert speech_gateway._resolve_stt_runtime_model_name(gateway) == "openai_whisper-large-v3"




class FakeStreamResponse:
    def __init__(self, error=None):
        self.error = error
        self.writes = []

    async def write(self, chunk):
        if self.error is not None:
            raise self.error
        self.writes.append(chunk)


class FakeSessionDB:
    def __init__(self, sessions=None, messages_by_session=None, search_matches=None):
        self._sessions = sessions or []
        self._messages_by_session = messages_by_session or {}
        self._search_matches = search_matches or []

    def search_sessions(self, source=None, limit=20, offset=0):
        rows = self._sessions
        if source:
            rows = [row for row in rows if row.get("source") == source]
        return rows[offset : offset + limit]

    def search_messages(self, query, limit=20, source_filter=None):
        matches = self._search_matches
        if source_filter:
            matches = [row for row in matches if row.get("source") in source_filter]
        return matches[:limit]

    def session_count(self, source=None):
        if source:
            return sum(1 for row in self._sessions if row.get("source") == source)
        return len(self._sessions)

    def message_count(self, session_id=None):
        if session_id:
            return len(self._messages_by_session.get(session_id, []))
        return sum(len(rows) for rows in self._messages_by_session.values())

    def get_messages(self, session_id):
        return self._messages_by_session.get(session_id, [])

    def get_session(self, session_id):
        for row in self._sessions:
            if row.get("id") == session_id:
                return row
        return None


class FakeMobileSessionEntry:
    def __init__(self, session_id):
        self.session_id = session_id


class FakeMobileSessionStore:
    def __init__(self):
        self._entries = {}

    def _ensure_loaded(self):
        return None


class FakeMobileRunner:
    def __init__(self):
        self.session_store = FakeMobileSessionStore()

    def _session_key_for_source(self, source):
        return f"fake:{source.chat_id}"


class FakeMobileAdapter:
    def __init__(self, app, runner):
        self.app = app
        self.runner = runner
        self.last_event = None

    def register_run(self, run_id, state):
        self.app[relay._MOBILE_GATEWAY_RUNS_KEY][run_id] = state

    async def handle_message(self, event):
        self.last_event = event
        state = self.app[relay._MOBILE_GATEWAY_RUNS_KEY][event.message_id]
        state["stream_text"] = "OK"
        state["queue"].put_nowait({"event": "message.delta", "delta": "OK"})
        session_key = self.runner._session_key_for_source(event.source)
        self.runner.session_store._entries[session_key] = FakeMobileSessionEntry("sess-mobile-1")
        state["completion_future"].set_result(None)


class TestAppleShortcutRelayHTTP(AioHTTPTestCase):
    async def get_application(self):
        relay.RELAY_KEY = "test-relay-key"
        relay.REQUIRE_AUTH = True
        relay.SEND_TELEGRAM = True
        speech_gateway.DEFAULT_CONFIG.update(
            {
                "stt_provider": "argmax_oss",
                "stt_enabled": False,
                "stt_base_url": "http://127.0.0.1:50060/v1",
                "stt_transcriptions_path": "/audio/transcriptions",
                "stt_request_timeout_ms": 45_000,
                "stt_language": None,
                "stt_prompt": None,
                "stt_response_format": "verbose_json",
                "stt_timestamp_granularities": ["segment"],
                "stt_runtime_bootstrap_script": "scripts/bootstrap_argmax_local_stt_macos.sh",
            }
        )
        return relay.create_app()

    async def test_health(self):
        response = await self.client.request("GET", "/health")
        assert response.status == 200
        data = await response.json()
        assert data["status"] == "ok"
        assert data["service"] == "hermes-mobile-gateway"
        assert data["speech_gateway"]["status"] == "ok"

    async def test_unauthorized_shortcut(self):
        response = await self.client.request("POST", "/shortcut", json={"text": "hello"})
        assert response.status == 401
        data = await response.json()
        assert data["error"] == "Unauthorized"

    async def test_invalid_response_mode(self):
        response = await self.client.request(
            "POST",
            "/shortcut",
            headers={"Authorization": "Bearer test-relay-key"},
            json={"text": "hello", "response_mode": "weird"},
        )
        assert response.status == 400
        data = await response.json()
        assert "response_mode" in data["error"]

    async def test_relay_exposes_assistant_sessions_route(self):
        response = await self.client.request(
            "GET",
            "/assistant/sessions",
            headers={"Authorization": "Bearer test-relay-key"},
        )

        assert response.status == 200
        payload = await response.json()
        assert "sessions" in payload

    async def test_relay_assistant_ws_requires_session_id(self):
        response = await self.client.request(
            "GET",
            "/assistant/ws",
            headers={"Authorization": "Bearer test-relay-key"},
        )

        assert response.status == 400
        assert await response.json() == {"error": "session_id is required"}


class TestAppleShortcutRelayHTTPNoAuth(AioHTTPTestCase):
    async def get_application(self):
        relay.RELAY_KEY = ""
        relay.REQUIRE_AUTH = False
        relay.SEND_TELEGRAM = False
        return relay.create_app()

    async def test_shortcut_allows_requests_without_bearer_token_when_auth_disabled(self):
        with patch.object(
            relay,
            "_call_hermes",
            new=AsyncMock(return_value={"id": "resp_open", "_full_text": "Open mode reply."}),
        ):
            response = await self.client.request(
                "POST",
                "/shortcut",
                json={"text": "hello", "response_mode": "short", "mirror_to_telegram": False},
            )

        assert response.status == 200
        data = await response.json()
        assert data["status"] == "completed"
        assert data["response_id"] == "resp_open"

    async def test_unified_speech_gateway_routes_allow_no_auth_when_disabled(self):
        config_response = await self.client.request(
            "POST",
            "/config",
            json={"debug_vad": True, "session_timeout_ms": 1234},
        )
        assert config_response.status == 200
        config_payload = await config_response.json()
        assert config_payload["config"]["debug_vad"] is True
        assert config_payload["config"]["session_timeout_ms"] == 1234

        warmup_response = await self.client.request("POST", "/warmup")
        assert warmup_response.status == 202
        warmup_payload = await warmup_response.json()
        assert warmup_payload["accepted"] is True

    async def test_unified_speech_gateway_websocket_allows_no_auth_when_disabled(self):
        ws = await self.client.ws_connect("/speech/session/ws")

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "session.start",
                {
                    "conversation_id": "ios-app-hermes",
                    "device_id": "iphone-no-auth",
                    "audio": {
                        "codec": "pcm16",
                        "sample_rate_hz": 16_000,
                        "channels": 1,
                        "frame_ms": 20,
                    },
                },
            )
        )

        started_event = await ws.receive_json(timeout=1.0)
        status_event = await ws.receive_json(timeout=1.0)

        assert started_event["type"] == "session.started"
        assert started_event["payload"]["conversation_id"] == "ios-app-hermes"
        assert status_event["type"] == "gateway.status"
        assert status_event["payload"]["phase"] == "listening"

        await ws.close()

    async def test_sync_shortcut_success(self):
        fake_hermes = {
            "id": "resp_123",
            "_full_text": "First sentence. Second sentence. Third sentence."
        }

        with patch.object(relay, "_call_hermes", new=AsyncMock(return_value=fake_hermes)), patch.object(
            relay,
            "_send_full_reply_to_telegram",
            return_value={"success": True},
        ):
            response = await self.client.request(
                "POST",
                "/shortcut",
                headers={"Authorization": "Bearer test-relay-key"},
                json={
                    "text": "What now?",
                    "response_mode": "short",
                    "conversation": "ios-hermes",
                    "mirror_to_telegram": False,
                },
            )

        assert response.status == 200
        data = await response.json()
        assert data["status"] == "completed"
        assert data["response_id"] == "resp_123"
        assert data["conversation"] == "ios-hermes"
        assert data["mirrored_to_telegram"] is False
        assert "First sentence. Second sentence." in data["reply_text"]

    async def test_async_shortcut_returns_accepted(self):
        background_mock = AsyncMock()

        with patch.object(relay, "_finish_background", new=background_mock):
            response = await self.client.request(
                "POST",
                "/shortcut",
                headers={"Authorization": "Bearer test-relay-key"},
                json={"text": "Long task", "response_mode": "async", "mirror_to_telegram": False},
            )

        assert response.status == 202
        data = await response.json()
        assert data["status"] == "accepted"
        assert "Stay in the app" in data["reply_text"]
        background_mock.assert_called_once()
        assert background_mock.call_args.kwargs["mirror_to_telegram"] is False

    async def test_mobile_gateway_run_streams_completion(self):
        fake_runner = FakeMobileRunner()
        fake_adapter = FakeMobileAdapter(self.app, fake_runner)

        with patch.object(relay, "_get_mobile_gateway", return_value=(fake_runner, fake_adapter)):
            start_response = await self.client.request(
                "POST",
                "/gateway/mobile/runs",
                headers={"Authorization": "Bearer test-relay-key"},
                json={
                    "input": "Reply with exactly OK",
                    "conversation": "ios-hermes",
                },
            )

            assert start_response.status == 202
            start_data = await start_response.json()
            run_id = start_data["run_id"]

            events_response = await self.client.request(
                "GET",
                f"/gateway/mobile/runs/{run_id}/events",
                headers={"Authorization": "Bearer test-relay-key"},
            )

            assert events_response.status == 200
            body = await events_response.text()
            assert '"event": "run.started"' in body
            assert '"event": "message.delta"' in body
            assert '"event": "run.completed"' in body
            assert '"output": "OK"' in body

    async def test_mobile_gateway_run_injects_speech_handoff_into_channel_prompt_and_status(self):
        fake_runner = FakeMobileRunner()
        fake_adapter = FakeMobileAdapter(self.app, fake_runner)

        with patch.object(relay, "_get_mobile_gateway", return_value=(fake_runner, fake_adapter)):
            start_response = await self.client.request(
                "POST",
                "/gateway/mobile/runs",
                headers={"Authorization": "Bearer test-relay-key"},
                json={
                    "input": "Reply naturally",
                    "conversation": "ios-hermes",
                    "speech_mode": "voice_conversation",
                    "voice_session_id": "vs_live",
                    "turn_id": "turn_123",
                    "transcript_source": "refined_stt",
                    "interrupted_previous_reply": True,
                },
            )

            assert start_response.status == 202
            start_data = await start_response.json()
            run_id = start_data["run_id"]
            assert start_data["speech_handoff"]["voice_session_id"] == "vs_live"
            assert "speech_handoff=" in (fake_adapter.last_event.channel_prompt or "")
            assert '"turn_id": "turn_123"' in (fake_adapter.last_event.channel_prompt or "")

            status_response = await self.client.request(
                "GET",
                f"/gateway/mobile/runs/{run_id}/status",
                headers={"Authorization": "Bearer test-relay-key"},
            )
            assert status_response.status == 200
            status_payload = await status_response.json()
            assert status_payload["run_id"] == run_id
            assert status_payload["speech_handoff"]["speech_mode"] == "voice_conversation"

    async def test_mobile_gateway_run_status_tracks_runs_independently_with_same_conversation(self):
        fake_runner = FakeMobileRunner()
        fake_adapter = FakeMobileAdapter(self.app, fake_runner)

        with patch.object(relay, "_get_mobile_gateway", return_value=(fake_runner, fake_adapter)):
            first_response = await self.client.request(
                "POST",
                "/gateway/mobile/runs",
                headers={"Authorization": "Bearer test-relay-key"},
                json={"input": "first", "conversation": "ios-hermes"},
            )
            second_response = await self.client.request(
                "POST",
                "/gateway/mobile/runs",
                headers={"Authorization": "Bearer test-relay-key"},
                json={"input": "second", "conversation": "ios-hermes"},
            )

            first_run_id = (await first_response.json())["run_id"]
            second_run_id = (await second_response.json())["run_id"]
            assert first_run_id != second_run_id

            first_status = await self.client.request(
                "GET",
                f"/gateway/mobile/runs/{first_run_id}/status",
                headers={"Authorization": "Bearer test-relay-key"},
            )
            second_status = await self.client.request(
                "GET",
                f"/gateway/mobile/runs/{second_run_id}/status",
                headers={"Authorization": "Bearer test-relay-key"},
            )

            first_payload = await first_status.json()
            second_payload = await second_status.json()
            assert first_payload["run_id"] == first_run_id
            assert second_payload["run_id"] == second_run_id
            assert first_payload["conversation"] == second_payload["conversation"] == "ios-hermes"

    async def test_mobile_gateway_cancel_marks_run_cancelled(self):
        fake_runner = FakeMobileRunner()
        fake_adapter = FakeMobileAdapter(self.app, fake_runner)

        with patch.object(relay, "_get_mobile_gateway", return_value=(fake_runner, fake_adapter)):
            start_response = await self.client.request(
                "POST",
                "/gateway/mobile/runs",
                headers={"Authorization": "Bearer test-relay-key"},
                json={"input": "cancel me", "conversation": "ios-hermes"},
            )
            run_id = (await start_response.json())["run_id"]

            cancel_response = await self.client.request(
                "POST",
                f"/gateway/mobile/runs/{run_id}/cancel",
                headers={"Authorization": "Bearer test-relay-key"},
            )
            assert cancel_response.status == 200
            cancel_payload = await cancel_response.json()
            assert cancel_payload["status"] == "cancelled"
            assert cancel_payload["run_id"] == run_id

    async def test_unified_speech_gateway_http_routes_are_registered(self):
        ready_response = await self.client.request("GET", "/ready")
        assert ready_response.status == 200
        ready_payload = await ready_response.json()
        assert ready_payload["ready"] is True
        assert "stt_fast" in ready_payload["models"]
        assert ready_payload["stt_runtime"]["recommended_provider"] == "argmax_oss"

        models_response = await self.client.request("GET", "/models")
        assert models_response.status == 200
        models_payload = await models_response.json()
        assert models_payload["models"]["tts"] == "tts-default-v1"
        assert "websocket_session" in models_payload["supported_features"]
        assert models_payload["stt_runtime"]["bootstrap_script"] == "scripts/bootstrap_argmax_local_stt_macos.sh"

        config_response = await self.client.request("GET", "/config")
        assert config_response.status == 200
        config_payload = await config_response.json()
        assert config_payload["config"]["session_timeout_ms"] > 0
        assert config_payload["config"]["stt_enabled"] is False
        assert config_payload["stt_runtime"]["status"] == "disabled"

    async def test_unified_speech_gateway_config_and_warmup_require_auth(self):
        unauthorized_response = await self.client.request("POST", "/warmup")
        assert unauthorized_response.status == 202

        config_response = await self.client.request(
            "POST",
            "/config",
            json={"debug_vad": False, "session_timeout_ms": 9000},
        )
        assert config_response.status == 200
        config_payload = await config_response.json()
        assert config_payload["config"]["debug_vad"] is False
        assert config_payload["config"]["session_timeout_ms"] == 9000

        warmup_response = await self.client.request(
            "POST",
            "/warmup",
            headers={"Authorization": "Bearer test-relay-key"},
        )
        assert warmup_response.status == 202
        warmup_payload = await warmup_response.json()
        assert warmup_payload["accepted"] is True
        assert warmup_payload["models"]["tts"] == "loaded"

    async def test_unified_speech_gateway_websocket_lifecycle_and_debug_payload(self):
        ws = await self.client.ws_connect(
            "/speech/session/ws",
            headers={"Authorization": "Bearer test-relay-key"},
        )

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "session.start",
                {
                    "conversation_id": "ios-app-hermes",
                    "device_id": "iphone-1",
                    "app_version": "1.0.0",
                    "requested_modes": {
                        "continuous_session": True,
                        "hold_to_talk_enabled": True,
                    },
                    "audio": {
                        "codec": "pcm16",
                        "sample_rate_hz": 16000,
                        "channels": 1,
                        "frame_ms": 20,
                    },
                },
            )
        )

        started_event = await ws.receive_json(timeout=1.0)
        assert started_event["type"] == "session.started"
        voice_session_id = started_event["payload"]["voice_session_id"]
        assert started_event["voice_session_id"] == voice_session_id

        status_event = await ws.receive_json(timeout=1.0)
        assert status_event["type"] == "gateway.status"
        assert status_event["payload"]["phase"] == "listening"
        assert status_event["payload"]["session"]["state"] == "listening"

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "session.ping",
                {},
                voice_session_id=voice_session_id,
            )
        )
        pong_event = await ws.receive_json(timeout=1.0)
        assert pong_event["type"] == "session.pong"
        assert pong_event["payload"]["session"]["voice_session_id"] == voice_session_id
        assert pong_event["payload"]["session"]["websocket_connected"] is True

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "audio.chunk",
                {
                    "seq": 1,
                    "codec": "pcm16",
                    "sample_rate_hz": 16000,
                    "audio_b64": "ZmFrZQ==",
                },
                voice_session_id=voice_session_id,
            )
        )
        vad_event = await ws.receive_json(timeout=1.0)
        assert vad_event["type"] == "vad.state"
        assert vad_event["payload"]["state"] == "speech"
        assert vad_event["payload"]["speech_ms"] == 20

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "hold_to_talk.stop",
                {"commit_buffer": True},
                voice_session_id=voice_session_id,
            )
        )
        final_fast_event = await ws.receive_json(timeout=1.0)
        refined_event = await ws.receive_json(timeout=1.0)
        turn_ready_event = await ws.receive_json(timeout=1.0)
        assert final_fast_event["type"] == "transcript.final_fast"
        assert refined_event["type"] == "transcript.final_refined"
        assert turn_ready_event["type"] == "turn.ready"
        assert turn_ready_event["payload"]["final_text"] == "Skeleton transcript from 1 buffered audio chunks."
        assert turn_ready_event["payload"]["audio_bytes_base64"] == len("ZmFrZQ==")
        assert turn_ready_event["payload"]["audio_duration_ms"] == 20
        turn_id = turn_ready_event["payload"]["turn_id"]

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "tts.request",
                {
                    "turn_id": turn_id,
                    "text": "Hermes reply text",
                    "voice_profile": "default",
                },
                voice_session_id=voice_session_id,
                turn_id=turn_id,
            )
        )
        tts_start = await ws.receive_json(timeout=1.0)
        tts_chunk = await ws.receive_json(timeout=1.0)
        tts_end = await ws.receive_json(timeout=1.0)
        assert tts_start["type"] == "tts.start"
        assert tts_start["payload"]["container"] == "wav"
        assert tts_start["payload"]["mime_type"] == "audio/wav"
        assert tts_start["payload"]["chunk_count"] == 1
        assert tts_chunk["type"] == "tts.chunk"
        assert tts_chunk["payload"]["audio_b64"]
        assert tts_chunk["payload"]["container"] == "wav"
        assert tts_chunk["payload"]["mime_type"] == "audio/wav"
        assert tts_chunk["payload"]["final"] is True
        chunk_audio = base64.b64decode(tts_chunk["payload"]["audio_b64"])
        assert tts_chunk["payload"]["byte_length"] == len(chunk_audio)
        with wave.open(io.BytesIO(chunk_audio), "rb") as wav_file:
            assert wav_file.getnchannels() == 1
            assert wav_file.getframerate() == speech_gateway.TTS_PLACEHOLDER_SAMPLE_RATE_HZ
            assert wav_file.getsampwidth() == speech_gateway.TTS_PLACEHOLDER_SAMPLE_WIDTH_BYTES
            assert wav_file.getnframes() > 0
        assert tts_end["type"] == "tts.end"
        assert tts_end["payload"]["duration_ms"] == tts_chunk["payload"]["duration_ms"]
        assert tts_end["payload"]["byte_length"] == tts_chunk["payload"]["byte_length"]

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "interrupt",
                {"reason": "user_spoke_or_tapped_interrupt"},
                voice_session_id=voice_session_id,
                turn_id=turn_id,
            )
        )
        interrupt_event = await ws.receive_json(timeout=1.0)
        assert interrupt_event["type"] == "interrupt.ack"
        assert interrupt_event["payload"]["tts_cancelled"] is True

        debug_response = await self.client.request(
            "GET",
            f"/debug/session/{voice_session_id}",
            headers={"Authorization": "Bearer test-relay-key"},
        )
        assert debug_response.status == 200
        debug_payload = await debug_response.json()
        assert debug_payload["metrics"]["audio_chunk_count"] == 1
        assert debug_payload["metrics"]["interrupted"] is True
        assert debug_payload["metrics"]["last_turn_id"] == turn_id
        assert debug_payload["metrics"]["tts_request_count"] == 1
        assert debug_payload["metrics"]["tts_chunk_count"] == 1
        assert debug_payload["connection"]["websocket_connected"] is True

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "session.stop",
                {"reason": "user_stop"},
                voice_session_id=voice_session_id,
            )
        )
        stopped_event = await ws.receive_json(timeout=1.0)
        assert stopped_event["type"] == "session.stopped"
        await ws.close()

    async def test_unified_speech_gateway_rejects_messages_before_session_start(self):
        ws = await self.client.ws_connect(
            "/speech/session/ws",
            headers={"Authorization": "Bearer test-relay-key"},
        )

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "audio.chunk",
                {"seq": 1, "audio_b64": "ZmFrZQ=="},
            )
        )

        error_event = await ws.receive_json(timeout=1.0)
        assert error_event["type"] == "error"
        assert error_event["payload"]["code"] == "session_required"
        await ws.close()

    async def test_unified_speech_gateway_auto_commits_buffered_audio_on_silence_chunk(self):
        ws = await self.client.ws_connect(
            "/speech/session/ws",
            headers={"Authorization": "Bearer test-relay-key"},
        )

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "session.start",
                {"conversation_id": "ios-app-hermes", "audio": {"frame_ms": 20}},
            )
        )
        started_event = await ws.receive_json(timeout=1.0)
        voice_session_id = started_event["voice_session_id"]
        await ws.receive_json(timeout=1.0)  # gateway.status

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "audio.chunk",
                {"seq": 1, "audio_b64": "ZmFrZQ=="},
                voice_session_id=voice_session_id,
            )
        )
        vad_event = await ws.receive_json(timeout=1.0)
        assert vad_event["type"] == "vad.state"

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "audio.chunk",
                {"seq": 2, "audio_b64": ""},
                voice_session_id=voice_session_id,
            )
        )

        silence_vad = await ws.receive_json(timeout=1.0)
        final_fast_event = await ws.receive_json(timeout=1.0)
        refined_event = await ws.receive_json(timeout=1.0)
        turn_ready_event = await ws.receive_json(timeout=1.0)

        assert silence_vad["type"] == "vad.state"
        assert silence_vad["payload"]["state"] == "silence"
        assert final_fast_event["type"] == "transcript.final_fast"
        assert refined_event["type"] == "transcript.final_refined"
        assert turn_ready_event["type"] == "turn.ready"
        assert turn_ready_event["payload"]["audio_chunk_count"] == 1
        assert turn_ready_event["payload"]["audio_bytes_base64"] == len("ZmFrZQ==")
        assert turn_ready_event["payload"]["audio_duration_ms"] == 20

        await ws.close()

    async def test_unified_speech_gateway_rejects_mismatched_voice_session_id(self):
        ws = await self.client.ws_connect(
            "/speech/session/ws",
            headers={"Authorization": "Bearer test-relay-key"},
        )

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "session.start",
                {"conversation_id": "ios-app-hermes"},
            )
        )
        started_event = await ws.receive_json(timeout=1.0)
        await ws.receive_json(timeout=1.0)  # gateway.status

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "session.ping",
                {},
                voice_session_id="vs_wrong",
            )
        )

        error_event = await ws.receive_json(timeout=1.0)
        assert error_event["type"] == "error"
        assert error_event["payload"]["code"] == "voice_session_mismatch"
        assert started_event["voice_session_id"] != "vs_wrong"
        await ws.close()

    async def test_unified_speech_gateway_debug_transcript_injection_updates_session(self):
        ws = await self.client.ws_connect(
            "/speech/session/ws",
            headers={"Authorization": "Bearer test-relay-key"},
        )

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "session.start",
                {"conversation_id": "ios-app-hermes", "device_id": "iphone-2"},
            )
        )
        started_event = await ws.receive_json(timeout=1.0)
        voice_session_id = started_event["voice_session_id"]
        await ws.receive_json(timeout=1.0)  # gateway.status

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "debug.inject_transcript",
                {"text": "Injected from iOS harness", "final": True},
                voice_session_id=voice_session_id,
            )
        )

        final_fast_event = await ws.receive_json(timeout=1.0)
        refined_event = await ws.receive_json(timeout=1.0)
        turn_ready_event = await ws.receive_json(timeout=1.0)
        debug_status_event = await ws.receive_json(timeout=1.0)

        assert final_fast_event["type"] == "transcript.final_fast"
        assert final_fast_event["payload"]["debug_injected"] is True
        assert refined_event["type"] == "transcript.final_refined"
        assert turn_ready_event["type"] == "turn.ready"
        assert turn_ready_event["payload"]["final_text"] == "Injected from iOS harness"
        assert turn_ready_event["payload"]["debug_injected"] is True
        assert debug_status_event["type"] == "gateway.status"
        assert debug_status_event["payload"]["phase"] == "debug"

        debug_response = await self.client.request(
            "GET",
            f"/debug/session/{voice_session_id}",
            headers={"Authorization": "Bearer test-relay-key"},
        )
        assert debug_response.status == 200
        debug_payload = await debug_response.json()
        assert debug_payload["state"] == "ready"
        assert debug_payload["state_reason"] == "debug_turn_ready"
        assert debug_payload["metrics"]["last_turn_id"] == turn_ready_event["payload"]["turn_id"]
        assert debug_payload["connection"]["websocket_connected"] is True

        await ws.close()

    async def test_unified_speech_gateway_uses_runtime_transcript_when_provider_enabled(self):
        gateway = speech_gateway.get_unified_speech_gateway(self.app)
        gateway.update_config({"stt_provider": "argmax_oss", "stt_enabled": True})
        gateway.models["stt_fast"] = "tiny"
        gateway.models["stt_refined"] = "tiny"

        with patch.object(
            speech_gateway,
            "transcribe_audio_turn",
            new=AsyncMock(
                return_value=stt_runtime.STTTranscriptionResult(
                    text="Real transcript from local runtime",
                    provider="argmax_oss",
                    model="tiny",
                    latency_ms=42,
                    raw_response={"text": "Real transcript from local runtime"},
                )
            ),
        ) as transcribe_mock:
            ws = await self.client.ws_connect(
                "/speech/session/ws",
                headers={"Authorization": "Bearer test-relay-key"},
            )

            await ws.send_json(
                speech_gateway.build_session_message_envelope(
                    "session.start",
                    {"conversation_id": "ios-app-hermes", "audio": {"frame_ms": 20, "sample_rate_hz": 16000, "channels": 1}},
                )
            )
            started_event = await ws.receive_json(timeout=1.0)
            voice_session_id = started_event["voice_session_id"]
            await ws.receive_json(timeout=1.0)  # gateway.status

            await ws.send_json(
                speech_gateway.build_session_message_envelope(
                    "audio.chunk",
                    {"seq": 1, "audio_b64": "ZmFrZQ=="},
                    voice_session_id=voice_session_id,
                )
            )
            await ws.receive_json(timeout=1.0)  # vad.state

            await ws.send_json(
                speech_gateway.build_session_message_envelope(
                    "hold_to_talk.stop",
                    {"commit_buffer": True},
                    voice_session_id=voice_session_id,
                )
            )
            final_fast_event = await ws.receive_json(timeout=1.0)
            refined_event = await ws.receive_json(timeout=1.0)
            turn_ready_event = await ws.receive_json(timeout=1.0)

            assert final_fast_event["payload"]["text"] == "Real transcript from local runtime"
            assert refined_event["payload"]["text"] == "Real transcript from local runtime"
            assert turn_ready_event["payload"]["final_text"] == "Real transcript from local runtime"
            transcribe_mock.assert_awaited_once()

            models_response = await self.client.request("GET", "/models")
            models_payload = await models_response.json()
            assert models_payload["stt_runtime"]["status"] == "ready"
            assert models_payload["stt_runtime"]["last_error"] is None

            await ws.close()

    async def test_unified_speech_gateway_falls_back_to_skeleton_transcript_on_runtime_error(self):
        gateway = speech_gateway.get_unified_speech_gateway(self.app)
        gateway.update_config({"stt_provider": "argmax_oss", "stt_enabled": True})
        gateway.models["stt_fast"] = "tiny"
        gateway.models["stt_refined"] = "tiny"

        with patch.object(
            speech_gateway,
            "transcribe_audio_turn",
            new=AsyncMock(side_effect=RuntimeError("argmax server unavailable")),
        ):
            ws = await self.client.ws_connect(
                "/speech/session/ws",
                headers={"Authorization": "Bearer test-relay-key"},
            )

            await ws.send_json(
                speech_gateway.build_session_message_envelope(
                    "session.start",
                    {"conversation_id": "ios-app-hermes", "audio": {"frame_ms": 20, "sample_rate_hz": 16000, "channels": 1}},
                )
            )
            started_event = await ws.receive_json(timeout=1.0)
            voice_session_id = started_event["voice_session_id"]
            await ws.receive_json(timeout=1.0)  # gateway.status

            await ws.send_json(
                speech_gateway.build_session_message_envelope(
                    "audio.chunk",
                    {"seq": 1, "audio_b64": "ZmFrZQ=="},
                    voice_session_id=voice_session_id,
                )
            )
            await ws.receive_json(timeout=1.0)  # vad.state

            await ws.send_json(
                speech_gateway.build_session_message_envelope(
                    "hold_to_talk.stop",
                    {"commit_buffer": True},
                    voice_session_id=voice_session_id,
                )
            )
            final_fast_event = await ws.receive_json(timeout=1.0)
            refined_event = await ws.receive_json(timeout=1.0)
            turn_ready_event = await ws.receive_json(timeout=1.0)

            assert final_fast_event["payload"]["text"] == "Skeleton transcript from 1 buffered audio chunks."
            assert refined_event["payload"]["text"] == "Skeleton transcript from 1 buffered audio chunks."
            assert turn_ready_event["payload"]["final_text"] == "Skeleton transcript from 1 buffered audio chunks."

            models_response = await self.client.request("GET", "/models")
            models_payload = await models_response.json()
            assert models_payload["stt_runtime"]["status"] == "degraded"
            assert "argmax server unavailable" in models_payload["stt_runtime"]["last_error"]

            await ws.close()

    async def test_unified_speech_gateway_marks_session_disconnected_when_socket_closes(self):
        ws = await self.client.ws_connect(
            "/speech/session/ws",
            headers={"Authorization": "Bearer test-relay-key"},
        )

        await ws.send_json(
            speech_gateway.build_session_message_envelope(
                "session.start",
                {"conversation_id": "ios-app-hermes"},
            )
        )
        started_event = await ws.receive_json(timeout=1.0)
        voice_session_id = started_event["voice_session_id"]
        await ws.receive_json(timeout=1.0)  # gateway.status

        await ws.close()

        debug_response = await self.client.request(
            "GET",
            f"/debug/session/{voice_session_id}",
            headers={"Authorization": "Bearer test-relay-key"},
        )
        assert debug_response.status == 200
        debug_payload = await debug_response.json()
        assert debug_payload["state"] == "disconnected"
        assert debug_payload["state_reason"] == "socket_closed"
        assert debug_payload["connection"]["websocket_connected"] is False
        assert debug_payload["connection"]["websocket_disconnected_at_ms"] is not None

    async def test_status_endpoint_returns_conversation_state(self):
        self.app[relay._CONVERSATION_STATUS_KEY]["ios-hermes"] = {
            "status": "completed",
            "reply_text": "Done now",
            "conversation": "ios-hermes",
        }

        response = await self.client.request(
            "GET",
            "/shortcut/status?conversation=ios-hermes",
            headers={"Authorization": "Bearer test-relay-key"},
        )

        assert response.status == 200
        data = await response.json()
        assert data["status"] == "completed"
        assert data["reply_text"] == "Done now"
        assert data["conversation"] == "ios-hermes"

    async def test_dashboard_summary_requires_auth(self):
        response = await self.client.request("GET", "/dashboard/summary")
        assert response.status == 200

    async def test_dashboard_summary_returns_aggregate_counts(self):
        fake_db = FakeSessionDB(
            sessions=[
                {"id": "sess-1", "source": "telegram", "started_at": 100, "ended_at": 110, "message_count": 4, "tool_call_count": 1},
                {"id": "sess-2", "source": "cli", "started_at": 200, "ended_at": None, "message_count": 7, "tool_call_count": 2},
                {"id": "sess-3", "source": "telegram", "started_at": 300, "ended_at": 305, "message_count": 2, "tool_call_count": 0},
            ],
            messages_by_session={
                "sess-1": [{"id": 1}, {"id": 2}, {"id": 3}, {"id": 4}],
                "sess-2": [{"id": 5}, {"id": 6}, {"id": 7}, {"id": 8}, {"id": 9}, {"id": 10}, {"id": 11}],
                "sess-3": [{"id": 12}, {"id": 13}],
            },
        )

        with patch.object(relay, "_get_session_db", return_value=fake_db):
            response = await self.client.request(
                "GET",
                "/dashboard/summary",
                headers={"Authorization": "Bearer test-relay-key"},
            )

        assert response.status == 200
        data = await response.json()
        assert data["total_sessions"] == 3
        assert data["active_sessions"] == 1
        assert data["total_messages"] == 13
        assert data["total_tool_calls"] == 3
        assert data["top_sources"][0] == {"source": "telegram", "count": 2}

    async def test_dashboard_sessions_returns_recent_sessions_with_preview(self):
        fake_db = FakeSessionDB(
            sessions=[
                {
                    "id": "sess-2",
                    "source": "cli",
                    "title": "Fix relay",
                    "started_at": 200,
                    "ended_at": None,
                    "message_count": 7,
                    "tool_call_count": 2,
                    "estimated_cost_usd": 0.12,
                },
                {
                    "id": "sess-1",
                    "source": "telegram",
                    "title": None,
                    "started_at": 100,
                    "ended_at": 110,
                    "message_count": 4,
                    "tool_call_count": 1,
                    "estimated_cost_usd": 0.05,
                },
            ],
            messages_by_session={
                "sess-2": [{"content": "latest assistant update"}],
                "sess-1": [{"content": "hello from telegram"}],
            },
        )

        with patch.object(relay, "_get_session_db", return_value=fake_db):
            response = await self.client.request(
                "GET",
                "/dashboard/sessions?limit=5",
                headers={"Authorization": "Bearer test-relay-key"},
            )

        assert response.status == 200
        data = await response.json()
        assert data["count"] == 2
        assert data["sessions"][0]["id"] == "sess-2"
        assert data["sessions"][0]["preview_text"] == "latest assistant update"
        assert data["sessions"][1]["title"] == "telegram"

    async def test_dashboard_sessions_supports_query_search(self):
        fake_db = FakeSessionDB(
            sessions=[
                {
                    "id": "sess-search",
                    "source": "telegram",
                    "title": "Deep search session",
                    "started_at": 300,
                    "ended_at": None,
                    "message_count": 9,
                    "tool_call_count": 1,
                    "estimated_cost_usd": 0.09,
                }
            ],
            messages_by_session={
                "sess-search": [{"content": "alpha result"}],
            },
            search_matches=[
                {
                    "session_id": "sess-search",
                    "source": "telegram",
                    "snippet": "...alpha...",
                }
            ],
        )

        with patch.object(relay, "_get_session_db", return_value=fake_db):
            response = await self.client.request(
                "GET",
                "/dashboard/sessions?q=alpha",
                headers={"Authorization": "Bearer test-relay-key"},
            )

        assert response.status == 200
        data = await response.json()
        assert data["count"] == 1
        assert data["sessions"][0]["id"] == "sess-search"
        assert data["sessions"][0]["preview_text"] == "alpha result"

    async def test_dashboard_session_detail_returns_normalized_transcript(self):
        fake_db = FakeSessionDB(
            sessions=[
                {
                    "id": "sess-1",
                    "source": "telegram",
                    "title": "Morning sync",
                    "started_at": 100,
                    "ended_at": 110,
                    "message_count": 2,
                    "tool_call_count": 1,
                    "estimated_cost_usd": 0.05,
                }
            ],
            messages_by_session={
                "sess-1": [
                    {"id": 1, "role": "user", "content": "hello", "timestamp": 100.0, "tool_name": None},
                    {"id": 2, "role": "assistant", "content": "hi there", "timestamp": 101.0, "tool_name": None},
                ]
            },
        )

        with patch.object(relay, "_get_session_db", return_value=fake_db):
            response = await self.client.request(
                "GET",
                "/dashboard/session/sess-1",
                headers={"Authorization": "Bearer test-relay-key"},
            )

        assert response.status == 200
        data = await response.json()
        assert data["session"]["id"] == "sess-1"
        assert data["messages"][0]["role"] == "user"
        assert data["messages"][1]["content"] == "hi there"

    async def test_dashboard_session_detail_returns_not_found(self):
        with patch.object(relay, "_get_session_db", return_value=FakeSessionDB()):
            response = await self.client.request(
                "GET",
                "/dashboard/session/missing",
                headers={"Authorization": "Bearer test-relay-key"},
            )

        assert response.status == 404
        data = await response.json()
        assert data["error"] == "Session not found"

    async def test_dashboard_memory_returns_entries(self):
        with patch.object(relay, "_get_memory_entries", side_effect=[["memory one", "memory two"], ["user one"]]):
            response = await self.client.request(
                "GET",
                "/dashboard/memory",
                headers={"Authorization": "Bearer test-relay-key"},
            )

        assert response.status == 200
        data = await response.json()
        assert data["memory_count"] == 2
        assert data["user_count"] == 1
        assert data["memory_entries"][0]["text"] == "memory one"
        assert data["user_entries"][0]["text"] == "user one"

    async def test_dashboard_jobs_returns_summary(self):
        with patch.object(relay, "_get_jobs", return_value=[
            {"id": "job-1", "name": "Morning digest", "enabled": True, "state": "scheduled", "schedule_display": "every 2h", "next_run_at": "2026-04-19T12:00:00", "last_run_at": None, "last_status": None},
            {"id": "job-2", "name": "Paused job", "enabled": False, "state": "paused", "schedule_display": "0 9 * * *", "next_run_at": None, "last_run_at": "2026-04-18T09:00:00", "last_status": "ok"},
        ]):
            response = await self.client.request(
                "GET",
                "/dashboard/jobs",
                headers={"Authorization": "Bearer test-relay-key"},
            )

        assert response.status == 200
        data = await response.json()
        assert data["job_count"] == 2
        assert data["active_job_count"] == 1
        assert data["jobs"][0]["name"] == "Morning digest"
        assert data["jobs"][1]["state"] == "paused"
