# HermesAssistant iOS

HermesAssistant is the native iPhone companion for Hermes.

Repo home for assistant tracking:

- `~/.hermes/hermes-assistant`

It is no longer a thin Shortcut-only shell. The app now presents Hermes as an assistant-first mobile surface backed by the Hermes mobile gateway on port `8756`, with streaming chat, operator-hub browsing, memory snapshots, cron-job visibility, and a growing voice stack that can run either on-device or through the Unified Speech Gateway rollout path.

## What this app is now

Think of the app as three products layered together:

- **Hermes shell** — the assistant-first home screen with presence, voice state, suggested prompts, and a compact transcript/composer
- **Operator hub** — the secondary control surface for local sessions, remote Hermes sessions, memory, and jobs
- **Voice front end** — a voice loop that can use local iPhone capture/playback or the emerging Unified Speech Gateway path while still using Hermes as the reasoning/tool backend

## What exists today

- assistant-first SwiftUI home screen with a presence card, suggested prompts, transcript, and composer
- streaming chat via `POST /gateway/mobile/runs` plus Server-Sent Events from `GET /gateway/mobile/runs/{run_id}/events`
- local per-conversation history persisted in `UserDefaults`
- remote Hermes dashboard summary, recent sessions, transcript drill-down, memory snapshot, and cron jobs
- voice input through native iOS speech recognition or WhisperKit
- text-to-speech playback for Hermes replies, plus an in-progress Unified Speech Gateway route
- three interaction modes: **Conversation**, **Quick Dictate**, and **Command Draft**
- voice debug event log and voice capture history inside Settings
- compatibility fallback polling through `GET /shortcut/status`
- settings migration that rewrites older `:8642` or endpoint-specific URLs into the current `:8756` mobile gateway base URL

## Primary flows

| Flow | What happens | Main code |
| --- | --- | --- |
| Streaming chat | The app starts a mobile run, opens SSE, renders deltas, and finalizes the assistant bubble | `ChatViewModel.send`, `RelayClient.streamReply` |
| Operator browsing | The app reads dashboard/session/memory/jobs routes from the same gateway base URL | `OperatorHubView`, `ChatViewModel.refreshRemoteDashboard`, `RelayClient.dashboardSummary/recentSessions/memoryPayload/jobsPayload` |
| Voice | The app captures speech locally or through the Unified Speech Gateway, then hands text turns to Hermes and speaks replies back | `VoiceAssistant.swift`, `ChatViewModel` voice session methods, `UnifiedSpeechGatewayClient` |

## Quick start

### 1. Open the checked-in Xcode project

```bash
cd ~/.hermes/hermes-assistant/apps/hermes-assistant-ios
open HermesAssistant.xcodeproj
```

The project file is already checked in. You do **not** need XcodeGen for the current app.

### Server/runtime note

The assistant repo now tracks the iOS app plus assistant-focused relay/gateway scripts.
Those scripts still reuse some shared runtime modules from the sibling Hermes monorepo checkout:

- `~/.hermes/hermes-agent`

### 2. Point the app at Hermes

In **Settings** inside the app, configure:

- **Hermes Gateway URL** — usually a Tailscale or Wi-Fi URL that reaches the Mac running Hermes, for example `http://100.x.y.z:8756`
- **Bearer Token** — optional in the UI, but required when the gateway is protected by `APPLE_RELAY_KEY`
- **Conversation** — the app-specific conversation/session name stored on the phone and sent to the gateway

For a real iPhone, do not use `127.0.0.1`; use the Mac's LAN or Tailscale address.

### 3. Quick verification

Run the iOS test target:

```bash
xcodebuild \
  -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj \
  -scheme HermesAssistant \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  test
```

If your machine does not have an `iPhone 17` simulator installed, pick any available iPhone simulator from `xcodebuild -showdestinations`.

Optional device-oriented checks used in recent validation work:

```bash
xcodebuild \
  -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj \
  -scheme HermesAssistant \
  -configuration Debug \
  -destination 'generic/platform=iOS' \
  -derivedDataPath apps/hermes-assistant-ios/build-device \
  build
```

## Architecture at a glance

### Main app path

1. `RelaySettings` stores the Hermes mobile gateway base URL, bearer token, and current voice route preferences.
2. `ChatViewModel.send(...)` asks `RelayClient` to start a mobile run.
3. `RelayClient` sends `POST /gateway/mobile/runs`.
4. `RelayClient` opens `GET /gateway/mobile/runs/{run_id}/events` and feeds streamed events back into `ChatViewModel`.
5. `ContentView` / `ShellHomeView` render those events as presence changes, banners, assistant text, and pending/completed transcript state.

### Compatibility path that still exists

The older Apple Shortcut compatibility routes are still present:

- `POST /shortcut`
- `GET /shortcut/status`

The iOS app no longer uses `/shortcut` as its primary send path, but it still uses `/shortcut/status` to refresh accepted/background replies when needed.

### Remote dashboard reads

The same gateway base URL also powers read surfaces for:

- `GET /dashboard/summary`
- `GET /dashboard/sessions`
- `GET /dashboard/session/{session_id}`
- `GET /dashboard/memory`
- `GET /api/jobs`

## App surfaces

### Home screen

The home screen is intentionally assistant-first:

- assistant presence card with semantic state (`idle`, `listening`, `thinking`, `speaking`, `degraded`)
- conversation-stage feedback for the active voice loop
- suggested prompts when the conversation is effectively empty
- recent transcript with grouped bubbles and date separators
- bottom composer with send, mic, speech-route controls, and keyboard dismissal affordance

### Operator hub

The secondary sheet is now the **Operator Hub**, not just a session browser:

- phone-local sessions
- remote Hermes dashboard summary
- remote session search and source filters
- favorite remote sessions
- remote transcript drill-down
- memory browser
- cron jobs browser

### Settings screen

Settings currently exposes:

- gateway URL
- bearer token
- conversation name
- quick-setup endpoint presets
- response mode (`auto`, `short`, `hybrid`, `full`, `async`)
- **Speech Primary Path** (`Local Device` or `Unified Gateway`)
- **Voice Interaction** (`Conversation`, `Quick Dictate`, `Command Draft`)
- voice backend (`Native iOS` or `Whisper`)
- auto-speak toggle
- auto-send-after-dictation toggle
- Unified Gateway fallback/debug toggles when that route is selected
- connection test and end-to-end smoke test
- local history clearing
- voice capture history
- voice debug event log

## Voice pipeline

### Speech routes

The app now supports two top-level speech routes:

- **Local Device** — keep speech capture and playback on the iPhone using the selected local backend
- **Unified Gateway** — favor the Mac-hosted Unified Speech Gateway route, while keeping the current text path and local voice backend available as fallback during rollout

### Input backends

For the local-device route, the app supports:

- **Native iOS speech recognition** via `Speech` + `AVAudioEngine`
- **WhisperKit** via on-device recording + transcription

### Interaction modes

The current interaction modes are:

- **Conversation** — keep a foreground voice session alive across turns
- **Quick Dictate** — capture one turn and send it quickly
- **Command Draft** — capture one turn and leave it in the composer for editing/sending

### Voice tooling in the app

The app already includes:

- voice debug event logging
- voice capture history with replay/load-to-composer actions
- session pause/recover UI
- local and gateway-aware playback handling in the shared view model

## Permissions and device behavior

`HermesAssistant/Info.plist` currently requests:

- microphone access
- speech recognition access
- local network access

The current ATS posture is narrowed for local development:

- local networking is allowed (`NSAllowsLocalNetworking`)
- the app is no longer blanket-ATS-disabled

## Key source files

| Area | Files |
| --- | --- |
| App entry + routing | `HermesAssistant/HermesAssistantApp.swift`, `HermesAssistant/ContentView.swift` |
| Shell UI | `HermesAssistant/ShellHomeView.swift`, `HermesAssistant/AssistantPresenceView.swift`, `HermesAssistant/ShellComposerView.swift`, `HermesAssistant/CompactConversationPreview.swift` |
| Operator surfaces | `HermesAssistant/OperatorHubView.swift` |
| State + orchestration | `HermesAssistant/ChatViewModel.swift` |
| Gateway + networking | `HermesAssistant/RelayClient.swift`, `HermesAssistant/RelaySettings.swift`, `HermesAssistant/HermesEnvironment.swift` |
| Voice capture/playback | `HermesAssistant/VoiceAssistant.swift` |
| Remote models | `HermesAssistant/HermesDashboardModels.swift` |
| iOS tests | `HermesAssistantTests/ChatViewModelTests.swift` |

## Docs map

- `docs/current-state-architecture.md`  
  Canonical implementation reference for the app, the mobile gateway, the current voice routes, and the backend surfaces the iPhone client uses today.
- `docs/plans/2026-04-19-hermes-ios-dashboard-roadmap-v2.md`  
  Future-state dashboard/operator roadmap.
- `docs/plans/2026-04-19-hermes-ios-major-features-roadmap.md`  
  Future-state product roadmap for the broader iPhone assistant experience.

Use the architecture doc for **what exists today**. Use the plan docs for **what we still want to build**.

## Known caveats

- The app's main transport is the mobile gateway run API, but accepted/background reply refresh still depends on `/shortcut/status`.
- Remote session status for in-flight runs is gateway-process state, not durable storage.
- The Unified Speech Gateway path is present in the app, but it is still a rollout path rather than a fully documented production-default speech stack.
- `mirrorToTelegram` is still persisted in settings but is not part of the current streaming iOS send path.
- Some UI copy still says "Hermes API" or implies a more direct core-API connection than the actual gateway-backed implementation.

For current behavior, treat `docs/current-state-architecture.md` as the canonical source.
