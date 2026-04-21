# HermesAssistant iOS

HermesAssistant is the native iPhone companion for Hermes.

Repo home for assistant tracking:

- `~/.hermes/hermes-assistant`

It is no longer a thin Shortcut-only shell. The app now presents Hermes as a dockable assistant surface with a default `Desk Mode`, explicit pinned-session support, and a unified Mac-hosted assistant service on the same machine.

## What this app is now

Think of the app as three products layered together:

- **Desk mode** — the embodied assistant-first home screen that now leads with calm presence, one primary voice affordance, and pinned-session continuity
- **Hermes shell / chat surface** — the secondary transcript and composer experience for when you want detail beyond the desk assistant surface
- **Operator hub** — the secondary control surface for local sessions, remote Hermes sessions, memory, and jobs
- **Voice front end** — a voice loop that routes phone capture into the unified Mac assistant service for session discovery, STT, pinned-session execution, and completion feedback

## What exists today

- `Desk Mode` as the default top-level surface with a pinned-session cue, calm progress/completion cards, and a primary hold-to-talk affordance
- transcript/chat and operator detail pushed behind secondary surfaces instead of competing with the default home
- streaming chat via `POST /gateway/mobile/runs` plus Server-Sent Events from `GET /gateway/mobile/runs/{run_id}/events`
- local per-conversation history persisted in `UserDefaults`
- remote Hermes dashboard summary, recent sessions, transcript drill-down, memory snapshot, and cron jobs
- pinned-session discovery and explicit pinning against the unified Mac assistant service
- voice input capture on the phone with a Mac-hosted desk assistant loop that now exposes `/assistant/*` routes from the relay service on `:8756`
- text-to-speech playback for Hermes replies, plus an in-progress Unified Speech Gateway route
- three interaction modes: **Conversation**, **Quick Dictate**, and **Command Draft**
- voice debug event log and voice capture history inside Settings
- compatibility fallback polling through `GET /shortcut/status`
- settings migration that rewrites older `:8642` or endpoint-specific URLs into the current `:8756` mobile gateway base URL

## Primary flows

| Flow | What happens | Main code |
| --- | --- | --- |
| Desk mode | The docked phone shows the assistant-first surface, keeps one session pinned, and defers detail to the chat/operator pages | `ContentView`, `DeskModeView`, `DeskAssistantViewModel`, `PinnedSessionStore` |
| Bridge session discovery | The app reads the unified Mac assistant service for available Hermes sessions and explicitly pins one | `BridgeClient.listSessions/bindSession`, `PinnedSessionStore`, `OperatorHubView` |
| Streaming chat | The app starts a mobile run, opens SSE, renders deltas, and finalizes the assistant bubble | `ChatViewModel.send`, `RelayClient.streamReply` |
| Operator browsing | The app reads dashboard/session/memory/jobs routes from the same gateway base URL | `OperatorHubView`, `ChatViewModel.refreshRemoteDashboard`, `RelayClient.dashboardSummary/recentSessions/memoryPayload/jobsPayload` |
| Bridge voice loop | The desk assistant captures audio on the iPhone, streams it to the unified Mac assistant service, and waits for pinned-session completion updates | `DeskAssistantViewModel`, `BridgeClient`, `VoiceAssistant.swift`, `scripts/apple_shortcut_relay.py`, `scripts/mac_session_bridge.py` |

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

- **Mac Base URL** — usually a Tailscale or Wi-Fi URL that reaches the Mac running Hermes, for example `http://100.x.y.z:8756`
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

1. `RelaySettings` now treats the relay/mobile-gateway base URL as the canonical Mac base URL for normal setup.
2. `ContentView` now leads with `DeskModeView` while keeping shell/operator surfaces behind secondary pages.
3. `PinnedSessionStore` discovers and binds a specific Hermes session through `BridgeClient`.
4. `DeskAssistantViewModel` uses `BridgeClient` plus phone-side capture to drive the bridge-backed voice loop for the pinned session.
5. `ChatViewModel` / `RelayClient` still power the richer chat and legacy relay-backed flows behind the desk surface.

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

### Desk Mode

The default surface is intentionally assistant-first and calmer than the older shell:

- pinned-session cue
- embodied assistant hero
- one primary voice affordance
- short live summary / completion card
- swipe access to chat and operator views instead of showing all controls at once

### Chat surface

The older shell-style transcript/composer remains available as a secondary surface:

- recent transcript with grouped bubbles and date separators
- bottom composer with send, mic, speech-route controls, and keyboard dismissal affordance
- richer detail than the default desk surface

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

- Mac base URL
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
- desk-session refresh/pin controls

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
- arbitrary HTTP loads are also allowed for the current desk-assistant MVP so the phone can reach the unified Mac assistant service over Wi-Fi or Tailscale without HTTPS setup

## Key source files

| Area | Files |
| --- | --- |
| App entry + routing | `HermesAssistant/HermesAssistantApp.swift`, `HermesAssistant/ContentView.swift` |
| Desk UI | `HermesAssistant/DeskModeView.swift`, `HermesAssistant/DeskAssistantViewModel.swift` |
| Shell / chat UI | `HermesAssistant/ShellHomeView.swift`, `HermesAssistant/AssistantPresenceView.swift`, `HermesAssistant/ShellComposerView.swift`, `HermesAssistant/CompactConversationPreview.swift` |
| Operator surfaces | `HermesAssistant/OperatorHubView.swift` |
| State + orchestration | `HermesAssistant/ChatViewModel.swift`, `HermesAssistant/PinnedSessionStore.swift` |
| Bridge + gateway networking | `HermesAssistant/BridgeClient.swift`, `HermesAssistant/RelayClient.swift`, `HermesAssistant/RelaySettings.swift`, `HermesAssistant/HermesEnvironment.swift`, `scripts/apple_shortcut_relay.py`, `scripts/mac_session_bridge.py` |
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
