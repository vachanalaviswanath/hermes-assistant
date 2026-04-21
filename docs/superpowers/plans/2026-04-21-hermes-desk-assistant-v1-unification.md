# Hermes Desk Assistant V1 Unification Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Reach a `V1` desk assistant where the iPhone uses one Mac base URL on `8756`, the separate `8766` runtime is no longer required, sessions/dashboard refresh reliably, and hold-to-talk either succeeds or fails with clear assistant-readable states.

**Architecture:** Keep `apple_shortcut_relay.py` as the only phone-facing Mac service and absorb the remaining bridge/runtime responsibilities into it. Preserve bridge logic as internal modules where useful, but retire `8766` as a required runtime surface. Treat warmup and observability as part of the product contract, not as implementation leftovers.

**Tech Stack:** SwiftUI, XCTest, aiohttp, pytest, Hermes relay/gateway runtime, managed Argmax STT bootstrap, Xcode device debugging, computer-use/Xcode MCP tooling when available

---

## Current State Snapshot

Already landed in the execution worktree:

- `/assistant/*` routes are mounted on the relay service at `8756`
- the iPhone setup is converging toward one Mac base URL
- managed STT bootstrap exists behind the unified service
- stale Wi-Fi endpoint migration to `MacBook-Pro.local` exists
- Python relay/bridge tests and full iOS tests were green at the last verification point

Still not true enough for V1:

- the separate `8766` runtime is still running
- first-use STT warmup is functionally wired but not yet clearly surfaced as a user-facing desk state
- refresh/discovery and voice debugging still rely too much on inference rather than explicit logs
- no self-driven physical iPhone UI MCP is visible in this session, so real-device E2E remains log/debug assisted rather than fully autonomous

## File Structure

### Modify

- `scripts/apple_shortcut_relay.py`
  - become the sole phone-facing assistant service and own `/assistant/*` route registration, warmup logging, and assistant-facing error normalization
- `scripts/mac_session_bridge.py`
  - remain an internal helper module only; no longer treated as a separately required runtime surface
- `scripts/start_unified_speech_gateway_dev.sh`
  - remain the one Mac launch path for the phone-facing service
- `scripts/start_mac_session_bridge_dev.sh`
  - demote/remove from the normal V1 runtime path
- `scripts/bootstrap_argmax_local_stt_macos.sh`
  - keep warmup/startup fast after first bootstrap and emit useful startup evidence
- `tests/scripts/test_apple_shortcut_relay.py`
  - add regression coverage for the unified `/assistant/*` contract and assistant-readable warmup/failure states
- `tests/scripts/test_mac_session_bridge.py`
  - keep internal bridge helper behavior covered, especially STT bootstrap and normalized error mapping
- `apps/hermes-assistant-ios/HermesAssistant/RelaySettings.swift`
  - finish single-base-URL behavior and stale-config migration
- `apps/hermes-assistant-ios/HermesAssistant/ContentView.swift`
  - surface the single-URL setup story and clearer desk-mode warmup/error messaging
- `apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift`
  - ensure refresh actions and desk session reads use the same canonical Mac base URL
- `apps/hermes-assistant-ios/HermesAssistant/DeskAssistantViewModel.swift`
  - add explicit warmup/transcribing/attention state handling that matches V1 behavior
- `apps/hermes-assistant-ios/HermesAssistant/BridgeClient.swift`
  - keep bridge transport pointed at the unified `8756` service
- `apps/hermes-assistant-ios/HermesAssistantTests/ChatViewModelTests.swift`
  - cover stale endpoint migration and single-base-URL behavior
- `apps/hermes-assistant-ios/HermesAssistantTests/DeskAssistantViewModelTests.swift`
  - cover warmup and assistant-readable voice failure states
- `apps/hermes-assistant-ios/README.md`
  - document `8756` as the only required phone-facing endpoint
- `apps/hermes-assistant-ios/docs/current-state-architecture.md`
  - document the unified runtime, warmup, and observability story

## Task 1: Retire 8766 As A Required Runtime Surface

**Files:**
- Modify: `scripts/apple_shortcut_relay.py`
- Modify: `scripts/mac_session_bridge.py`
- Modify: `scripts/start_unified_speech_gateway_dev.sh`
- Modify: `scripts/start_mac_session_bridge_dev.sh`
- Test: `tests/scripts/test_apple_shortcut_relay.py`

- [ ] **Step 1: Write the failing route-ownership regression**

```python
async def test_assistant_sessions_route_is_served_by_relay_app(self):
    response = await self.client.request("GET", "/assistant/sessions")
    assert response.status == 200

async def test_relay_app_exposes_assistant_binding_routes(self):
    response = await self.client.request("POST", "/assistant/session-binding", json={"session_id": "sess-main"})
    assert response.status == 200
```

- [ ] **Step 2: Run the targeted Python tests**

Run:

```bash
PYTHONPATH=. PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 /Library/Frameworks/Python.framework/Versions/3.11/bin/pytest tests/scripts/test_apple_shortcut_relay.py -q
```

Expected:

- red if route ownership regressed

- [ ] **Step 3: Remove the separate-runtime expectation from the launch path**

```bash
# scripts/start_unified_speech_gateway_dev.sh stays the normal V1 service launcher
# scripts/start_mac_session_bridge_dev.sh is no longer required by README or normal setup
```

- [ ] **Step 4: Re-run targeted Python tests**

Run:

```bash
PYTHONPATH=. PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 /Library/Frameworks/Python.framework/Versions/3.11/bin/pytest tests/scripts/test_apple_shortcut_relay.py tests/scripts/test_mac_session_bridge.py -q
```

Expected:

- pass

- [ ] **Step 5: Commit**

```bash
git add scripts/apple_shortcut_relay.py scripts/mac_session_bridge.py scripts/start_unified_speech_gateway_dev.sh scripts/start_mac_session_bridge_dev.sh tests/scripts/test_apple_shortcut_relay.py
git commit -m "Retire the separate bridge runtime from the V1 service model"
```

## Task 2: Make Warmup And Voice Failure States Product-Visible

**Files:**
- Modify: `scripts/mac_session_bridge.py`
- Modify: `apps/hermes-assistant-ios/HermesAssistant/DeskAssistantViewModel.swift`
- Modify: `apps/hermes-assistant-ios/HermesAssistantTests/DeskAssistantViewModelTests.swift`
- Test: `tests/scripts/test_mac_session_bridge.py`

- [ ] **Step 1: Write the failing tests**

```python
async def test_audio_commit_reports_assistant_readable_transcription_failure(self):
    ...
    assert attention["payload"]["summary"] == "Voice transcription unavailable"
```

```swift
func testNeedsAttentionEventSurfacesVoiceFailureAsDeskState() {
    let viewModel = DeskAssistantViewModel()
    viewModel.handle(.needsAttention(summary: "Voice transcription unavailable", sessionID: "sess-main"))
    XCTAssertEqual(viewModel.statusLabel, "Needs Attention")
    XCTAssertEqual(viewModel.liveSummaryText, "Voice transcription unavailable")
}
```

- [ ] **Step 2: Run the targeted tests**

Run:

```bash
PYTHONPATH=. PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 /Library/Frameworks/Python.framework/Versions/3.11/bin/pytest tests/scripts/test_mac_session_bridge.py -q
xcodebuild -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj -scheme HermesAssistant -destination 'platform=iOS Simulator,id=F4A70487-E8EF-4466-846E-901620A11052' -only-testing:HermesAssistantTests/DeskAssistantViewModelTests test
```

Expected:

- pass only when the desk UI and service both agree on clean assistant-readable voice states

- [ ] **Step 3: Add warmup-oriented desk states**

```swift
// DeskAssistantViewModel should distinguish:
// Ready, Listening, Working, Done, Needs Attention
// and keep transcribing/warmup text legible in liveSummaryText
```

- [ ] **Step 4: Re-run targeted tests**

Run the same commands from Step 2.

Expected:

- pass

- [ ] **Step 5: Commit**

```bash
git add scripts/mac_session_bridge.py tests/scripts/test_mac_session_bridge.py apps/hermes-assistant-ios/HermesAssistant/DeskAssistantViewModel.swift apps/hermes-assistant-ios/HermesAssistantTests/DeskAssistantViewModelTests.swift
git commit -m "Surface warmup and voice failures as assistant-readable desk states"
```

## Task 3: Finish Single-URL Setup And Recovery

**Files:**
- Modify: `apps/hermes-assistant-ios/HermesAssistant/HermesEnvironment.swift`
- Modify: `apps/hermes-assistant-ios/HermesAssistant/RelaySettings.swift`
- Modify: `apps/hermes-assistant-ios/HermesAssistant/ContentView.swift`
- Modify: `apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift`
- Modify: `apps/hermes-assistant-ios/HermesAssistantTests/ChatViewModelTests.swift`

- [ ] **Step 1: Write the failing migration/setup tests**

```swift
func testRelaySettingsMigratesStaleWifiEndpointToBonjourHost() {
    UserDefaults.standard.set("http://10.0.0.15:8756", forKey: "relayBaseURL")
    let settings = RelaySettings()
    XCTAssertEqual(settings.relayBaseURL, "http://MacBook-Pro.local:8756")
}
```

- [ ] **Step 2: Run the focused iOS tests**

Run:

```bash
xcodebuild -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj -scheme HermesAssistant -destination 'platform=iOS Simulator,id=F4A70487-E8EF-4466-846E-901620A11052' -only-testing:HermesAssistantTests/ChatViewModelTests test
```

Expected:

- green when stale-config recovery and single-base-URL behavior are stable

- [ ] **Step 3: Ensure refresh actions use the same base URL**

```swift
// OperatorHubView and DeskSessionSection should continue to derive from settings.relayBaseURL
// ContentView should only teach one Mac Base URL in the normal setup surface
```

- [ ] **Step 4: Re-run focused iOS tests**

Run the same command from Step 2.

Expected:

- pass

- [ ] **Step 5: Commit**

```bash
git add apps/hermes-assistant-ios/HermesAssistant/HermesEnvironment.swift apps/hermes-assistant-ios/HermesAssistant/RelaySettings.swift apps/hermes-assistant-ios/HermesAssistant/ContentView.swift apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift apps/hermes-assistant-ios/HermesAssistantTests/ChatViewModelTests.swift
git commit -m "Harden the single-base-URL setup and stale endpoint recovery"
```

## Task 4: Add V1 Observability And Reach MVP Evidence

**Files:**
- Modify: `scripts/apple_shortcut_relay.py`
- Modify: `apps/hermes-assistant-ios/README.md`
- Modify: `apps/hermes-assistant-ios/docs/current-state-architecture.md`

- [ ] **Step 1: Add explicit assistant-route logs**

```python
logger.info("assistant sessions requested")
logger.info("assistant session bound session_id=%s", session_id)
logger.info("assistant voice ws opened session_id=%s", session_id)
logger.info("assistant voice commit received session_id=%s buffered_chunks=%d", session_id, len(buffered_chunks))
```

- [ ] **Step 2: Run Python regression checks**

Run:

```bash
PYTHONPATH=. PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 /Library/Frameworks/Python.framework/Versions/3.11/bin/pytest tests/scripts/test_apple_shortcut_relay.py tests/scripts/test_mac_session_bridge.py -q
```

Expected:

- pass

- [ ] **Step 3: Run the full iOS test suite**

Run:

```bash
xcodebuild -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj -scheme HermesAssistant -destination 'platform=iOS Simulator,id=F4A70487-E8EF-4466-846E-901620A11052' test
```

Expected:

- `TEST SUCCEEDED`

- [ ] **Step 4: Build, install, and launch on the real phone**

Run:

```bash
xcodebuild -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj -scheme HermesAssistant -configuration Debug -destination 'id=00008101-000815001144001E' -derivedDataPath apps/hermes-assistant-ios/build-device build
xcrun devicectl device install app --device 00008101-000815001144001E apps/hermes-assistant-ios/build-device/Build/Products/Debug-iphoneos/HermesAssistant.app
xcrun devicectl device process launch --device 00008101-000815001144001E ai.hermes.assistant --terminate-existing
```

Expected:

- device build succeeds
- install succeeds
- app launches

- [ ] **Step 5: Real-device debug pass**

Use:

- Xcode debug mode for console/runtime context
- available MCP control surfaces for Mac-side inspection
- if direct iPhone-control MCP is unavailable in-session, have the user perform the physical interactions while capturing logs

Success criteria:

- refresh sessions works
- refresh remote dashboard works
- pin session works
- first voice turn enters a legible warmup/transcribing path
- subsequent voice turn is smoother than first warmup
- failures, if any, are diagnosable from logs without guessing

- [ ] **Step 6: Commit**

```bash
git add scripts/apple_shortcut_relay.py apps/hermes-assistant-ios/README.md apps/hermes-assistant-ios/docs/current-state-architecture.md
git commit -m "Add V1 observability and gather final MVP evidence"
```
