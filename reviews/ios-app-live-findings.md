# iOS App Live Findings Tracker

Last updated: 2026-04-19 (late)
Scope: `apps/hermes-assistant-ios`
Purpose: keep one running list of live review issues as background changes land.

## Current product constraints

- Local-first for now: do not design the primary iOS experience around Tailscale / remote exposure yet.
- Broker / bearer token UI should not be a first-class user-facing control in the current product phase.
- Remote auth/exposure can stay as a deferred capability for later rollout or debug-only surfaces.

## Current build state

- `xcodebuild -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj -scheme HermesAssistant -destination 'generic/platform=iOS Simulator' build`
- Latest result: `BUILD SUCCEEDED`
- Notes:
  - the previous exhaustive-switch blocker around unified gateway `.tts*` events has been fixed in the current tree
  - one earlier test invocation was a false failure because `iPhone 16` is not an available simulator destination on this machine anymore

## Confirmed active findings

| ID | Severity | Status | Summary | Evidence |
| --- | --- | --- | --- | --- |
| IOS-002 | P0 | Narrowed | ATS is no longer globally disabled; the app now uses `NSAllowsLocalNetworking` instead of `NSAllowsArbitraryLoads`. However, relay traffic still defaults to plain `http` / `ws`, so production TLS hardening is still outstanding. | `HermesAssistant/Info.plist:25-29`, `HermesAssistant/HermesEnvironment.swift:10-20`, `HermesAssistant/RelayClient.swift:550-559`, `HermesAssistant/RelayClient.swift:1168-1182` |
| IOS-003 | P1 | Removed | Relay and speech-gateway bearer tokens now migrate into Keychain-backed storage instead of remaining in `UserDefaults`. | `HermesAssistant/RelaySettings.swift:1-282`, `HermesAssistantTests/ChatViewModelTests.swift:2177-2202` |
| IOS-004 | P1 | Removed | Conversation switches now detach live voice work before resetting local state, so capture/playback does not bleed into the next conversation. | `HermesAssistant/ChatViewModel.swift:910-990`, `HermesAssistantTests/ChatViewModelTests.swift:1540-1617` |
| IOS-005 | P1 | Removed | Cancelled playback no longer resumes listening like a normal finish path; only `.finished` restarts the next turn automatically. | `HermesAssistant/ChatViewModel.swift:1918-1938`, `HermesAssistantTests/ChatViewModelTests.swift:1885-1950` |
| IOS-006 | P1 | Removed | Both local voice assistants now key playback observers per utterance instead of storing a single mutable callback, so replacing speech no longer notifies the wrong observer. | `HermesAssistant/VoiceAssistant.swift:101-276`, `HermesAssistant/VoiceAssistant.swift:278-462` |
| IOS-007 | P1 | Narrowed | Whisper start failures still throw, but post-recording transcription / empty-transcript failures are silently swallowed. | `HermesAssistant/VoiceAssistant.swift:372-378`, `HermesAssistant/VoiceAssistant.swift:390-407` |
| IOS-008 | P1 | Removed | The smoke test now rejects incorrect reply bodies instead of treating any non-throwing response as success. | `HermesAssistant/ChatViewModel.swift:1309-1325` |
| IOS-009 | P1 | Removed | Conversation switch and history-clear paths now stop the live websocket session instead of only dropping local references. | `HermesAssistant/ChatViewModel.swift:910-990`, `HermesAssistant/ChatViewModel.swift:1825-1846`, `HermesAssistantTests/ChatViewModelTests.swift:1540-1617` |
| IOS-010 | P1 | Narrowed | Gateway-primary sessions now ignore local transcript finalization and auto-send on gateway `turn.ready`, but the hybrid fallback path still exists for degraded/local routes. | `HermesAssistant/ChatViewModel.swift:1478-1600`, `HermesAssistant/ChatViewModel.swift:1978-2055`, `HermesAssistantTests/ChatViewModelTests.swift:1570-1649` |
| IOS-012 | P1 | Narrowed | Stop/clear/switch flows now tear down local and gateway session state together, but long-lived recoverable transport drops still need broader real-device soak coverage. | `HermesAssistant/ChatViewModel.swift:910-990`, `HermesAssistant/ChatViewModel.swift:1568-1634` |
| IOS-013 | P1 | Removed | `interruptedPreviousReplyForNextTurn` is now cleared whenever voice-loop state is reset, preventing leakage across unrelated turns. | `HermesAssistant/ChatViewModel.swift:910-950`, `HermesAssistant/ChatViewModel.swift:2306-2315` |
| IOS-016 | P1 | Removed | Gateway audio chunks are now serialized through a send queue, so the silent commit marker cannot race ahead of earlier frames. | `HermesAssistant/ChatViewModel.swift:950-989`, `HermesAssistant/ChatViewModel.swift:1450-1480`, `HermesAssistantTests/ChatViewModelTests.swift:1568-1586` |
| IOS-017 | P1 | Narrowed | Gateway-primary sessions now prefer gateway `turn.ready` captures and auto-send those refined handoffs, reducing the stale local-capture overwrite window. | `HermesAssistant/ChatViewModel.swift:1540-1566`, `HermesAssistantTests/ChatViewModelTests.swift:1588-1639` |
| IOS-018 | P2 | Removed | The client phase enum now covers the extra gateway phases (`ready`, `capturing`, `processing`, `interrupted`, `debug`) so phase-driven UI can reflect the live session state accurately. | `HermesAssistant/RelayClient.swift:3-16`, `HermesAssistant/ChatViewModel.swift:1490-1510`, `HermesAssistantTests/ChatViewModelTests.swift:1235-1280` |
| IOS-019 | P3 | Active | The `Try asking` suggestions block consumes too much vertical space in the assistant hero on first-load / empty-state, pushing primary voice controls and conversation content down without enough value density. | `HermesAssistant/AssistantPresenceView.swift:79-108`, `HermesAssistant/ChatViewModel.swift:362-365` |
| IOS-020 | P2 | Active | The current home experience mixes assistant/avatar mode with typing-shell affordances instead of offering a dedicated immersive bot/desk-assistant mode. For a true assistant mode, the home surface should be able to collapse into a bot-first screen where the animation, listening/thinking/speaking states, and generated output dominate the experience while composer and typing controls move to a separate screen. | `HermesAssistant/ContentView.swift:12-123`, `HermesAssistant/ShellHomeView.swift:16-161`, `HermesAssistant/ShellComposerView.swift:11-144` |
| IOS-021 | P3 | Active | The app already has enough Hermes dashboard/session/memory/job data to justify a richer secondary product surface beyond the current operator hub. This should likely become a dedicated insights/debug/monitoring section or companion screen rather than being squeezed into the assistant-first home. | `HermesAssistant/ChatViewModel.swift:220-252`, `HermesAssistant/ChatViewModel.swift:1155-1223`, `HermesAssistant/OperatorHubView.swift:15-220`, `HermesAssistant/HermesDashboardModels.swift:1-129` |
| IOS-022 | P1 | Removed | Conversation changes now cancel pending auto-send / voice-loop state before switching, so delayed auto-send does not leak into the next session. | `HermesAssistant/ChatViewModel.swift:910-990`, `HermesAssistantTests/ChatViewModelTests.swift:1540-1617` |
| IOS-023 | P2 | Removed | Gateway playback matching now requires explicit turn-ID agreement when a pending request already has one, so late untagged events no longer bind as wildcards. | `HermesAssistant/ChatViewModel.swift:1943-1949`, `HermesAssistant/RelayClient.swift:131-136` |
| IOS-024 | P2 | Removed | Mobile relay logging now records request length instead of prompt content, avoiding prompt leakage into persistent logs. | `scripts/apple_shortcut_relay.py:1046-1052` |
| IOS-025 | P3 | Removed | Mobile-gateway lifecycle logging now consistently includes `run_id`, `conversation`, and `session_key`, making concurrent-run postmortems much easier. | `scripts/apple_shortcut_relay.py:864-930`, `scripts/apple_shortcut_relay.py:1046-1052` |
| IOS-027 | P3 | Narrowed | The unified speech gateway now logs websocket session start/stop, turn commit, interrupt ack, transport drop, and TTS request/fallback decisions. It still lacks a durable, queryable session trace store beyond process logs and `/debug/session/...`. | `scripts/unified_speech_gateway.py:595-646`, `scripts/unified_speech_gateway.py:808-1003`, `scripts/unified_speech_gateway.py:1070-1078` |
| IOS-028 | P1 | Narrowed | The mobile relay now preserves speech handoff metadata by injecting it into the Hermes-facing ephemeral prompt and exposing it on run-status records, but Hermes still does not consume those fields as first-class structured request attributes. | `HermesAssistant/RelayClient.swift:1071-1077`, `scripts/apple_shortcut_relay.py:379-413`, `scripts/apple_shortcut_relay.py:799-833` |
| IOS-029 | P1 | Narrowed | Pending-reply recovery now prefers a run-scoped `/gateway/mobile/runs/{run_id}/status` path when the app has a run ID, but the old conversation-scoped `/shortcut/status` fallback still exists for cases without run metadata. | `HermesAssistant/RelayClient.swift:1198-1229`, `HermesAssistant/ChatViewModel.swift:1111-1159`, `scripts/apple_shortcut_relay.py:391-402`, `scripts/apple_shortcut_relay.py:827-833` |
| IOS-030 | P2 | Narrowed | A voice interrupt can now cancel a known pending mobile run through `/gateway/mobile/runs/{run_id}/cancel`, but cancellation is still best-effort and not yet surfaced as a first-class Hermes-core cancellation contract. | `apps/hermes-assistant-ios/HermesAssistant/ChatViewModel.swift:1847-1873`, `apps/hermes-assistant-ios/HermesAssistant/RelayClient.swift:1234-1249`, `scripts/apple_shortcut_relay.py:706-741`, `scripts/apple_shortcut_relay.py:952-1011` |
| IOS-031 | P3 | Active | End-to-end tracing is still insufficient for production-grade incident debugging. Even with improved logs, the app, speech gateway, and mobile relay still lack one durable, queryable correlated trace across `conversation`, `voice_session_id`, `turn_id`, `run_id`, and `session_key`, so reconstructing failures across boundaries still depends on transient in-memory state plus scattered logs. | `HermesAssistant/ChatViewModel.swift:2287-2292`, `scripts/unified_speech_gateway.py:595-646`, `scripts/unified_speech_gateway.py:808-1003`, `scripts/apple_shortcut_relay.py:798-943` |

## Additional review suggestions

| ID | Severity | Status | Summary | Evidence |
| --- | --- | --- | --- | --- |
| IOS-026 | P3 | Investigate | iOS voice diagnostics are only kept in the in-memory `voiceDebugEvents` ring buffer. That makes live debugging convenient, but it leaves no durable structured trace after app restart/background termination and no direct correlation to gateway `voice_session_id` logs outside the UI. | `HermesAssistant/ChatViewModel.swift:2287-2292` |

## Coverage gaps

| ID | Severity | Status | Summary | Evidence |
| --- | --- | --- | --- | --- |
| TEST-002 | P2 | Removed | Tests now cover gateway-primary `turn.ready` handoff/autosend behavior, not just local-fallback capture. | `HermesAssistantTests/ChatViewModelTests.swift:1588-1639` |
| TEST-003 | P2 | Removed | Tests now assert the actual gateway session-start request wiring, including normalized conversation ID, hold-to-talk, debug VAD, audio format, and settings fallback behavior. | `HermesAssistantTests/ChatViewModelTests.swift:1467-1503`, `HermesAssistant/ChatViewModel.swift:1639-1648`, `HermesAssistant/RelaySettings.swift:177-209` |
| TEST-004 | P2 | Gap | A decode test bakes in `usingLocalFallbackCapture: true`, locking rollout-specific behavior into what should be a wire-decoding assertion. | `HermesAssistantTests/ChatViewModelTests.swift:1232-1239`, `HermesAssistant/RelayClient.swift:465-472` |
| TEST-005 | P1 | Removed | Relay tests now protect overlapping `/gateway/mobile/runs` for the same conversation by asserting independent run-scoped status records. | `tests/scripts/test_apple_shortcut_relay.py:429-466`, `scripts/apple_shortcut_relay.py:391-402`, `scripts/apple_shortcut_relay.py:827-833` |
| TEST-006 | P2 | Removed | Tests now cover switching conversations and clearing history while a live gateway session is active. | `HermesAssistantTests/ChatViewModelTests.swift:1540-1617` |
| TEST-007 | P2 | Gap | The iOS tests decode recoverable gateway errors, but they do not cover the behavioral path where a live unified-gateway session hits a recoverable transport disconnect and the app must reconcile cleanup, stale-session state, and reconnect policy. | `HermesAssistantTests/ChatViewModelTests.swift:1249-1288`, `HermesAssistant/RelayClient.swift:521-531`, `HermesAssistant/ChatViewModel.swift:1539-1545` |
| TEST-008 | P1 | Removed | Relay tests now prove speech handoff metadata survives the `/gateway/mobile/runs` boundary into the Hermes-facing ephemeral prompt and run-status payload. | `tests/scripts/test_apple_shortcut_relay.py:397-451`, `scripts/apple_shortcut_relay.py:379-413`, `scripts/apple_shortcut_relay.py:799-833` |

## Removed / stale findings

| ID | Previous label | Status | Summary | Evidence |
| --- | --- | --- | --- | --- |
| STALE-001 | Old Finding 1 | Removed | The old build-break finding about `VoiceInputBackend` including `.gateway` is stale. The current enum only contains `.native` and `.whisper`; the current compile failure is a different issue (`IOS-001`). | `HermesAssistant/RelaySettings.swift:4-34`, `HermesAssistant/VoiceAssistant.swift:104-112` |
| STALE-002 | IOS-001 | Removed | The later unified-gateway exhaustive-switch build blocker was fixed in the current tree. `handleUnifiedSpeechGatewayEvent(_:)` now handles `.ttsStarted`, `.ttsChunk`, and `.ttsEnded`, and the latest simulator build succeeds. | `HermesAssistant/ChatViewModel.swift:1470-1545` |
| STALE-003 | IOS-011 | Removed | The unified-gateway reply path no longer double-speaks by default. `speakTextWithPlaybackObserver(...)` now routes gateway sessions through `requestGatewaySpeechPlayback(...)` and returns early instead of also calling local playback unconditionally. | `HermesAssistant/ChatViewModel.swift:712-732`, `HermesAssistant/ChatViewModel.swift:1737-1767` |
| STALE-004 | IOS-014 | Removed | The gateway playback protocol and controller are now both `@MainActor`, so the earlier actor-isolation warning about protocol conformance has been addressed in the current tree. | `HermesAssistant/RelayClient.swift:92-101` |
| STALE-005 | IOS-015 | Removed | The gateway playback controller is now integrated into the event flow: `.ttsStarted`, `.ttsChunk`, and `.ttsEnded` are decoded and routed into `gatewayAudioPlayback` from `ChatViewModel`. | `HermesAssistant/RelayClient.swift:626-662`, `HermesAssistant/ChatViewModel.swift:1506-1532` |
| STALE-006 | TEST-001 | Removed | The tests now cover the expanded gateway TTS event surface and playback path, so the earlier specific coverage gap is no longer accurate. | `HermesAssistantTests/ChatViewModelTests.swift:1249-1365`, `HermesAssistantTests/ChatViewModelTests.swift:1482-1535` |

## Update notes

- Treat this file as the source of truth for live iOS review issues.
- Add new findings here instead of only keeping them in chat.
- When an issue is rechecked, update `Status` to one of:
  - `Active`
  - `Narrowed`
  - `Investigate`
  - `Gap`
  - `Removed`
