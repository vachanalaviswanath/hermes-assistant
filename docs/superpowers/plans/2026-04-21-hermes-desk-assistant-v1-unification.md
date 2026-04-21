# Hermes Desk Assistant V1 Unification Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the docked Hermes desk assistant work end to end with one phone-facing Mac base URL and a reliable hold-to-talk flow.

**Architecture:** Fold the current bridge routes into the existing relay/gateway service on `8756`, keep the Mac-side modules internally separated, and hide the current local STT dependency behind the unified service so the iPhone no longer depends on a second visible assistant URL or a manually started STT sidecar. On iOS, converge configuration toward one canonical Mac URL while preserving a debug override during migration.

**Tech Stack:** SwiftUI, XCTest, aiohttp, pytest, Hermes relay/gateway runtime, Mac-local Argmax STT bootstrap script, checked-in Xcode project

---

## File Structure

### Create

- `docs/superpowers/specs/2026-04-21-hermes-desk-assistant-v1-unification-design.md`
  - approved design reference for this plan

### Modify

- `scripts/apple_shortcut_relay.py`
  - host unified assistant routes on the relay service and expose session discovery/binding/voice streaming on the same Mac base URL
- `scripts/mac_session_bridge.py`
  - reduce to bridge module primitives that can be embedded inside the relay service and add managed STT bootstrap behavior
- `tests/scripts/test_apple_shortcut_relay.py`
  - add regression coverage for unified assistant routes and voice/bootstrap behavior through the relay app
- `tests/scripts/test_mac_session_bridge.py`
  - keep bridge module coverage aligned with the extracted helpers
- `apps/hermes-assistant-ios/HermesAssistant/RelaySettings.swift`
  - converge normal setup toward one Mac base URL while keeping any split bridge URL as an advanced/debug override
- `apps/hermes-assistant-ios/HermesAssistant/ContentView.swift`
  - simplify user-visible setup copy and stop presenting the bridge URL as a required normal-user field
- `apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift`
  - route desk session reads through the canonical Mac base URL by default
- `apps/hermes-assistant-ios/HermesAssistant/BridgeClient.swift`
  - default bridge operations to the canonical base URL contract
- `apps/hermes-assistant-ios/HermesAssistantTests/ChatViewModelTests.swift`
  - cover settings migration and single-base-URL behavior
- `apps/hermes-assistant-ios/README.md`
  - document the unified Mac service setup
- `apps/hermes-assistant-ios/docs/current-state-architecture.md`
  - update the runtime contract description

## Task 1: Unify Assistant Routes Onto The Relay Service

**Files:**
- Modify: `scripts/apple_shortcut_relay.py`
- Modify: `scripts/mac_session_bridge.py`
- Modify: `tests/scripts/test_apple_shortcut_relay.py`
- Modify: `tests/scripts/test_mac_session_bridge.py`

- [ ] **Step 1: Write the failing relay-route tests**

```python
# tests/scripts/test_apple_shortcut_relay.py
async def test_relay_exposes_assistant_sessions_route(self):
    response = await self.client.request("GET", "/assistant/sessions")
    assert response.status == 200

async def test_relay_assistant_ws_requires_session_id(self):
    response = await self.client.request("GET", "/assistant/ws")
    assert response.status == 400
    assert await response.json() == {"error": "session_id is required"}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run:

```bash
PYTHONPATH=. PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 /Library/Frameworks/Python.framework/Versions/3.11/bin/pytest tests/scripts/test_apple_shortcut_relay.py -q
```

Expected:

- failures because `/assistant/sessions`, `/assistant/session-binding`, and `/assistant/ws` are not yet registered on the relay app

- [ ] **Step 3: Extract reusable assistant-route registration from the bridge module**

```python
# scripts/mac_session_bridge.py
def register_bridge_routes(
    app: web.Application,
    *,
    session_provider,
    pinned_session_store=None,
    voice_runtime=None,
    session_runner=None,
) -> None:
    app[SESSION_PROVIDER_KEY] = session_provider
    app[PINNED_SESSION_STORE_KEY] = pinned_session_store or InMemoryPinnedSessionStore()
    app[VOICE_RUNTIME_KEY] = voice_runtime or BridgeVoiceRuntime()
    app[SESSION_RUNNER_KEY] = session_runner or GatewayPinnedSessionRunner(app)
    app[WS_CLIENTS_KEY] = {}
    app.router.add_get("/assistant/sessions", list_sessions)
    app.router.add_get("/assistant/session-binding", get_binding)
    app.router.add_post("/assistant/session-binding", set_binding)
    app.router.add_get("/assistant/ws", assistant_ws)
```

- [ ] **Step 4: Register the assistant routes in the relay app**

```python
# scripts/apple_shortcut_relay.py
from scripts.mac_session_bridge import SessionDBSessionProvider, register_bridge_routes

def create_app() -> web.Application:
    app = web.Application()
    ...
    app.add_routes([...existing relay routes...])
    register_bridge_routes(
        app,
        session_provider=SessionDBSessionProvider(),
    )
    register_unified_speech_gateway_routes(app, authorize=_is_authorized)
    app.on_cleanup.append(_on_cleanup)
    return app
```

- [ ] **Step 5: Re-run the targeted tests**

Run:

```bash
PYTHONPATH=. PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 /Library/Frameworks/Python.framework/Versions/3.11/bin/pytest tests/scripts/test_apple_shortcut_relay.py tests/scripts/test_mac_session_bridge.py -q
```

Expected:

- all assistant-route tests pass

- [ ] **Step 6: Commit**

```bash
git add scripts/apple_shortcut_relay.py scripts/mac_session_bridge.py tests/scripts/test_apple_shortcut_relay.py tests/scripts/test_mac_session_bridge.py
git commit -m "Unify desk assistant routes under the relay service"
```

## Task 2: Make STT A Managed Part Of The Unified Service

**Files:**
- Modify: `scripts/mac_session_bridge.py`
- Modify: `tests/scripts/test_mac_session_bridge.py`

- [ ] **Step 1: Write the failing bootstrap test**

```python
def test_bridge_voice_runtime_bootstraps_argmax_when_unreachable(monkeypatch):
    calls = []

    async def fake_transcribe(*args, **kwargs):
        raise OSError("connect failed")

    def fake_bootstrap():
        calls.append("bootstrapped")

    runtime = bridge.BridgeVoiceRuntime(
        transcribe_impl=fake_transcribe,
        bootstrap_runner=fake_bootstrap,
    )

    with pytest.raises(RuntimeError):
        asyncio.run(runtime.transcribe(["AAAA"]))

    assert calls == ["bootstrapped"]
```

- [ ] **Step 2: Run the tests to verify they fail**

Run:

```bash
PYTHONPATH=. PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 /Library/Frameworks/Python.framework/Versions/3.11/bin/pytest tests/scripts/test_mac_session_bridge.py -q
```

Expected:

- failure because `BridgeVoiceRuntime` cannot inject a bootstrap runner yet

- [ ] **Step 3: Add managed STT bootstrap to the bridge runtime**

```python
# scripts/mac_session_bridge.py
class BridgeVoiceRuntime:
    def __init__(self, transcribe_impl=transcribe_audio_turn, bootstrap_runner=None) -> None:
        config = default_public_stt_gateway_config()
        config["stt_enabled"] = True
        self._config = build_stt_provider_config(config)
        self._model = os.getenv("HERMES_SPEECH_STT_FAST_MODEL", "openai_whisper-tiny")
        self._transcribe_impl = transcribe_impl
        self._bootstrap_runner = bootstrap_runner or self._run_bootstrap

    async def transcribe(self, audio_chunks: list[str], *, sample_rate_hz: int = 16_000, channels: int = 1) -> str:
        pcm16_audio_bytes = ...
        try:
            result = await self._transcribe_impl(...)
        except Exception as exc:
            if self._should_bootstrap(exc):
                await asyncio.to_thread(self._bootstrap_runner)
                result = await self._transcribe_impl(...)
            else:
                raise
        return result.text.strip()

    def _run_bootstrap(self) -> None:
        script = self._config.bootstrap_script
        subprocess.run(["bash", script, "--no-update"], check=True, cwd=str(Path(__file__).resolve().parent.parent))
```

- [ ] **Step 4: Normalize the user-facing failure message**

```python
# scripts/mac_session_bridge.py
except Exception as exc:
    await ws.send_json(
        {
            "type": "assistant.needs_attention",
            "payload": {
                "summary": "Voice transcription unavailable" if "50060" in str(exc) else (str(exc) or "Pinned session unavailable"),
                "session_id": session_id,
            },
        }
    )
```

- [ ] **Step 5: Re-run the targeted bridge tests**

Run:

```bash
PYTHONPATH=. PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 /Library/Frameworks/Python.framework/Versions/3.11/bin/pytest tests/scripts/test_mac_session_bridge.py -q
```

Expected:

- bridge tests pass, including the new bootstrap regression

- [ ] **Step 6: Commit**

```bash
git add scripts/mac_session_bridge.py tests/scripts/test_mac_session_bridge.py
git commit -m "Hide the local STT runtime behind the unified assistant service"
```

## Task 3: Converge iPhone Setup Toward One Mac Base URL

**Files:**
- Modify: `apps/hermes-assistant-ios/HermesAssistant/RelaySettings.swift`
- Modify: `apps/hermes-assistant-ios/HermesAssistant/BridgeClient.swift`
- Modify: `apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift`
- Modify: `apps/hermes-assistant-ios/HermesAssistant/ContentView.swift`
- Modify: `apps/hermes-assistant-ios/HermesAssistantTests/ChatViewModelTests.swift`

- [ ] **Step 1: Write the failing settings migration tests**

```swift
func testAssistantBridgeDefaultsToRelayBaseURLWhenUnset() {
    UserDefaults.standard.set("http://10.0.0.12:8756", forKey: "relayBaseURL")
    UserDefaults.standard.removeObject(forKey: "assistantBridgeBaseURL")

    let settings = RelaySettings()

    XCTAssertEqual(settings.assistantBridgeBaseURL, "http://10.0.0.12:8756")
}
```

- [ ] **Step 2: Run the focused iOS tests to verify they fail**

Run:

```bash
xcodebuild -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj -scheme HermesAssistant -destination 'platform=iOS Simulator,id=F4A70487-E8EF-4466-846E-901620A11052' -only-testing:HermesAssistantTests/ChatViewModelTests test
```

Expected:

- failure because bridge settings still preserve a separate default port and field behavior

- [ ] **Step 3: Make relayBaseURL the canonical user-facing base**

```swift
// apps/hermes-assistant-ios/HermesAssistant/RelaySettings.swift
@AppStorage("assistantBridgeBaseURL") private var assistantBridgeBaseURLStorage: String = ""

var assistantBridgeBaseURL: String {
    get {
        let trimmed = assistantBridgeBaseURLStorage.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? relayBaseURL : trimmed
    }
    set {
        assistantBridgeBaseURLStorage = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
```

- [ ] **Step 4: Hide the second URL from normal setup copy**

```swift
// apps/hermes-assistant-ios/HermesAssistant/ContentView.swift
Section("Hermes Mac") {
    TextField("Mac Base URL", text: $settings.relayBaseURL)
    ...
    Text("Desk mode, dashboard, and pinned-session voice all use this Mac URL in V1.")
}
```

- [ ] **Step 5: Make desk session reads use the canonical Mac URL**

```swift
// apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift
DeskSessionSection(assistantBridgeBaseURL: settings.relayBaseURL)
```

- [ ] **Step 6: Re-run the focused iOS tests**

Run:

```bash
xcodebuild -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj -scheme HermesAssistant -destination 'platform=iOS Simulator,id=F4A70487-E8EF-4466-846E-901620A11052' -only-testing:HermesAssistantTests/ChatViewModelTests test
```

Expected:

- focused settings tests pass

- [ ] **Step 7: Commit**

```bash
git add apps/hermes-assistant-ios/HermesAssistant/RelaySettings.swift apps/hermes-assistant-ios/HermesAssistant/BridgeClient.swift apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift apps/hermes-assistant-ios/HermesAssistant/ContentView.swift apps/hermes-assistant-ios/HermesAssistantTests/ChatViewModelTests.swift
git commit -m "Move the iPhone setup toward one canonical Mac URL"
```

## Task 4: Verify The V1 Path End To End

**Files:**
- Modify: `apps/hermes-assistant-ios/README.md`
- Modify: `apps/hermes-assistant-ios/docs/current-state-architecture.md`

- [ ] **Step 1: Update the docs to match the new V1 contract**

```markdown
- the iPhone now configures one Mac base URL for desk mode and operator surfaces
- the unified relay service exposes `/assistant/*` routes alongside dashboard routes
- the local STT runtime is a managed internal dependency of the unified service, not a user-configured endpoint
```

- [ ] **Step 2: Run Python regression checks**

Run:

```bash
PYTHONPATH=. PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 /Library/Frameworks/Python.framework/Versions/3.11/bin/pytest tests/scripts/test_apple_shortcut_relay.py tests/scripts/test_mac_session_bridge.py -q
```

Expected:

- all targeted Python tests pass

- [ ] **Step 3: Run the full iOS test suite**

Run:

```bash
xcodebuild -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj -scheme HermesAssistant -destination 'platform=iOS Simulator,id=F4A70487-E8EF-4466-846E-901620A11052' test
```

Expected:

- `TEST SUCCEEDED`

- [ ] **Step 4: Build for device**

Run:

```bash
xcodebuild -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj -scheme HermesAssistant -configuration Debug -destination 'id=00008101-000815001144001E' -derivedDataPath apps/hermes-assistant-ios/build-device build
```

Expected:

- `BUILD SUCCEEDED`

- [ ] **Step 5: Install and relaunch on the phone**

Run:

```bash
xcrun devicectl device install app --device 00008101-000815001144001E apps/hermes-assistant-ios/build-device/Build/Products/Debug-iphoneos/HermesAssistant.app
xcrun devicectl device process launch --device 00008101-000815001144001E ai.hermes.assistant --terminate-existing
```

Expected:

- install succeeds
- launch succeeds

- [ ] **Step 6: Commit**

```bash
git add apps/hermes-assistant-ios/README.md apps/hermes-assistant-ios/docs/current-state-architecture.md
git commit -m "Document and verify the unified desk assistant V1 path"
```
