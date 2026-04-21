# HermesAssistant iOS Current-State Architecture

Status: current implementation reference  
Last reviewed: 2026-04-20  
Scope: what exists in code today across the iOS app, the Hermes mobile gateway, the Apple Shortcut compatibility layer, the Unified Speech Gateway rollout seam, and the Hermes components that back remote mobile data

## 1. Executive summary

The iPhone app has moved beyond the original thin relay shell.

Today the product is:

- an assistant-first iPhone client
- with a `Desk Mode` default surface
- with explicit pinned-session selection through unified `/assistant/*` routes on the Hermes mobile gateway on `:8756`
- powered by streaming run events for the main chat flow
- supplemented by dashboard/session/memory/jobs reads from the same gateway
- still compatible with the older Apple Shortcut `/shortcut` flow
- actively growing a voice stack that can route capture into a Mac-hosted pinned-session bridge while legacy relay/gateway routes still exist

The most important architectural changes since the earlier docs are these:

- the default top-level iPhone experience is now `Desk Mode`, not the older blended shell
- the app now includes `BridgeClient`, `PinnedSessionStore`, `DeskAssistantViewModel`, and `DeskModeView`
- the iPhone can now discover and pin a specific Hermes session through `/assistant/*` routes served from the unified Mac gateway on `:8756`
- the desk voice path now begins streaming audio into that bridge instead of being purely a local-device concept
- the primary iOS chat path is now `POST /gateway/mobile/runs` plus an SSE stream
- the older `/shortcut` path is now mainly a compatibility lane for Shortcuts/Siri/watch and for accepted/background polling behavior that still exists in the app
- the voice layer is no longer just “native iOS or Whisper”; it now also includes a **speech primary path** switch and a **Unified Speech Gateway** rollout seam

## 2. What changed from the earlier app docs

The earlier writeup described the app as mostly:

- a relay-backed shell
- chat through `POST /shortcut`
- dashboard reads through relay endpoints
- voice through local iOS capture only

That is no longer the full story.

Current-state changes visible in code:

- `ContentView` now defaults to `DeskModeView` and keeps chat/operator detail on secondary pages
- `OperatorHubView` now exposes desk-session discovery and explicit pinning through `PinnedSessionStore`
- `BridgeClient` now owns the Mac Session Bridge HTTP and WebSocket path for desk-mode session and voice work
- `apple_shortcut_relay.py` now mounts `/assistant/sessions`, `/assistant/session-binding`, and `/assistant/ws` from the bridge module
- the desk voice loop can now send `audio.chunk` / `audio.commit` into the bridge for pinned-session execution
- `RelayClient.send` now calls `streamReply`, which starts a mobile run at `/gateway/mobile/runs`
- chat replies are streamed back over Server-Sent Events from `/gateway/mobile/runs/{run_id}/events`
- `RelayClient.synchronousReplyBudgetSeconds` is now `180.0`, not `12.0`
- the health service string is now `hermes-mobile-gateway`
- the jobs endpoint used by iOS is now `/api/jobs`
- `RelaySettings` migrates old stored `:8642` URLs and endpoint-specific URLs to the current `:8756` gateway base URL
- `RelaySettings` now treats the relay base URL as the canonical Mac base URL for normal desk-assistant setup
- the UI wording now says "Hermes API" / "Hermes Gateway URL" instead of framing the connection primarily as a Shortcut relay
- the shell is now split into clearer surfaces such as `ShellHomeView`, `ShellComposerView`, `CompactConversationPreview`, and `OperatorHubView`

## 2.1 Developer quick start

### Open the project

```bash
cd ~/.hermes/hermes-assistant/apps/hermes-assistant-ios
open HermesAssistant.xcodeproj
```

The checked-in `.xcodeproj` is the current source of truth. Earlier README text that referenced `project.yml` / XcodeGen is obsolete for the current app state.

### Run tests

```bash
xcodebuild \
  -project apps/hermes-assistant-ios/HermesAssistant.xcodeproj \
  -scheme HermesAssistant \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  test
```

If that simulator name is unavailable locally, use any installed iPhone simulator returned by `xcodebuild -showdestinations`.

### Runtime configuration expectations

For local development the app expects:

- a unified Hermes mobile gateway reachable on `:8756`
- a Tailscale or LAN URL for real devices
- an optional bearer token that matches `APPLE_RELAY_KEY` when auth is enabled on the server
- optionally, a Unified Speech Gateway service reachable through the speech-gateway settings if you are exercising the gateway speech route

## 2.2 iOS package and permission surface

The current iOS target pulls its notable on-device AI dependency from SwiftPM:

- `argmax-oss-swift` (used for WhisperKit / on-device transcription support)

`Info.plist` currently declares:

- `NSMicrophoneUsageDescription`
- `NSSpeechRecognitionUsageDescription`
- `NSLocalNetworkUsageDescription`
- `NSAppTransportSecurity -> NSAllowsArbitraryLoads = true`
- `NSAppTransportSecurity -> NSAllowsLocalNetworking = true`

That configuration matches the current development model: Hermes typically runs on the developer's Mac and the phone reaches it over Wi-Fi or Tailscale, often via plain HTTP during local development.

## 3. Module map

### iOS app

- `apps/hermes-assistant-ios/HermesAssistant/HermesAssistantApp.swift`  
  App entry point. Injects one shared `RelaySettings`.
- `apps/hermes-assistant-ios/HermesAssistant/ContentView.swift`  
  Top-level router/composer for `Desk Mode`, the secondary shell/operator surfaces, settings, voice debug log, and voice capture history.
- `apps/hermes-assistant-ios/HermesAssistant/DeskModeView.swift`  
  Default docked assistant surface.
- `apps/hermes-assistant-ios/HermesAssistant/DeskAssistantViewModel.swift`  
  Bridge-driven desk assistant state for calm progress/completion rendering and bridge voice-turn control.
- `apps/hermes-assistant-ios/HermesAssistant/BridgeClient.swift`  
  Mac Session Bridge HTTP + WebSocket transport for pinned-session discovery and the bridge voice loop.
- `apps/hermes-assistant-ios/HermesAssistant/PinnedSessionStore.swift`  
  Pinned-session persistence and bridge discovery/bind state.
- `apps/hermes-assistant-ios/HermesAssistant/ShellHomeView.swift`  
  Secondary shell/chat surface behind the desk view.
- `apps/hermes-assistant-ios/HermesAssistant/AssistantPresenceView.swift`  
  Presence-first assistant hero with semantic voice-stage feedback.
- `apps/hermes-assistant-ios/HermesAssistant/ShellComposerView.swift`  
  Bottom composer, speech-route controls, and send/mic affordances.
- `apps/hermes-assistant-ios/HermesAssistant/CompactConversationPreview.swift`  
  Condensed transcript preview for the shell.
- `apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift`  
  Secondary operator surface for local sessions, remote dashboard data, memory, and jobs.
- `apps/hermes-assistant-ios/HermesAssistant/ChatViewModel.swift`  
  Main state layer for local messages, send flow, voice flow, dashboard fetches, assistant presentation derivation, voice history, and gateway speech orchestration.
- `apps/hermes-assistant-ios/HermesAssistant/RelayClient.swift`  
  Main networking layer for streaming mobile runs, health, dashboard, memory, jobs, compatibility polling, and Unified Speech Gateway client behavior.
- `apps/hermes-assistant-ios/HermesAssistant/RelaySettings.swift`  
  `AppStorage` settings plus migration logic for older saved URLs and speech-path defaults.
- `apps/hermes-assistant-ios/HermesAssistant/HermesEnvironment.swift`  
  Recommended gateway endpoints and migration helpers.
- `apps/hermes-assistant-ios/HermesAssistant/VoiceAssistant.swift`  
  Native speech recognition, WhisperKit capture, and local speech synthesis.
- `apps/hermes-assistant-ios/HermesAssistant/HermesDashboardModels.swift`  
  Shared decodable models for summary, sessions, transcript, memory, and jobs.

### Supporting gateway/backend code

- `scripts/apple_shortcut_relay.py`  
  Now effectively the Hermes mobile gateway server. It serves:
  - mobile run start and SSE routes
  - health
  - dashboard/session/memory/jobs routes
  - legacy Shortcut compatibility routes
- `scripts/mac_session_bridge.py`  
  Bridge module primitives for pinned-session discovery, binding, voice orchestration, and managed STT bootstrap that are now mounted on the unified relay surface.
- `scripts/unified_speech_gateway.py`  
  Referenced by the current app and planning docs as the speech-gateway rollout seam. The iOS app is already wired to a websocket-style Unified Speech Gateway client, even though that route is still in rollout rather than fully documented as the default production voice path.
- `hermes_state.py`  
  Shared SQLite session store used for dashboard/session data.
- `tools/memory_tool.py`  
  File-backed Hermes memory store backing `/dashboard/memory`.
- `cron/jobs.py`  
  Job registry backing `/api/jobs` and `/dashboard/jobs`.

### Tests

- `apps/hermes-assistant-ios/HermesAssistantTests/ChatViewModelTests.swift`
- `tests/scripts/test_apple_shortcut_relay.py`

## 4. System topology

```mermaid
flowchart LR
    A[iPhone App\nDeskModeView + secondary surfaces] --> B[BridgeClient]
    A --> C[RelayClient]
    B --> E[Unified Hermes mobile gateway\napple_shortcut_relay.py :8756]
    C --> E

    E --> D[Bridge module\nmac_session_bridge.py]
    D --> F[GatewayRunner + MobileGatewayAdapter]
    D --> G[Managed Mac STT runtime]
    F --> H[Pinned Hermes session]
    E --> I[Dashboard/session/memory/jobs routes]
    E --> J[SSE chat runs]
```

There are four distinct storage/runtime layers that matter to the app:

| Layer | Where it lives | What it holds |
| --- | --- | --- |
| Phone-local state | `UserDefaults` on the iPhone | conversation history, favorites, settings, voice history, UI continuity |
| Mobile gateway run state | `apple_shortcut_relay.py` process memory | current mobile run queues, in-flight SSE state, in-memory conversation status |
| Hermes durable session state | `state.db` | remote sessions, transcript search, summary counts |
| Hermes durable memory/jobs state | `MEMORY.md`, `USER.md`, cron registry files | memory snapshot and scheduled jobs surfaced in the operator hub |

### 4.1 Gateway auth model

The gateway still uses the same shared-secret model from the Apple relay era.

Current behavior:

- `APPLE_RELAY_KEY` must be configured on the server for protected routes to work
- the iOS app sends `Authorization: Bearer <token>` only when the token field is non-empty
- the server also accepts `X-Shortcut-Key` for Shortcut-style callers
- `GET /health` is intentionally unauthenticated

This means the token is optional from the app's point of view, but it is effectively required for most real deployments that keep gateway auth enabled.

## 5. Main app surfaces

### 5.1 Desk Mode

`ContentView.swift` + `DeskModeView.swift` now build the default screen as a calmer desk assistant surface:

1. pinned-session cue
2. embodied assistant hero
3. short live summary / completion card
4. bridge-driven hold-to-talk affordance
5. swipe access to the chat and operator pages

The default phone posture is now “assistant present on the desk,” not “chat shell with extra panels.”

### 5.2 Secondary Shell / Chat Surface

`ShellHomeView.swift` remains in the app, but it is now a secondary page behind `Desk Mode`.

### 5.3 Assistant presence card

`AssistantPresenceView` renders:

- current semantic status
- headline and subtitle
- context chips
- primary action button
- a voice-stage indicator inside the face
- a conversation-stage card during active voice states
- suggested prompts when the transcript is effectively empty

The rendering contract is driven entirely by `ChatViewModel.AssistantPresentationSnapshot`.

Derived presentation fields include:

- `presenceState`
- `statusLabel`
- `statusSymbol`
- `headline`
- `subtitle`
- `contextChips`
- `accentRole`
- `animationProfile`
- `primaryAction`

### 5.4 Transcript and composer

The shell transcript supports:

- date separators
- grouped bubbles
- `sending`, `pending`, and `failed` states
- context-menu actions:
  - copy
  - use as draft
  - refresh pending
  - speak
  - regenerate
  - retry
  - delete

The composer supports:

- typed input
- send button
- mic/voice action
- auto-send countdown messaging
- speech-route controls
- explicit keyboard dismissal

### 5.5 Settings

The settings screen now frames the connection primarily as one Mac base URL for the desk assistant and operator surfaces.

It includes:

- Hermes gateway base URL
- optional bearer token
- conversation name
- quick-setup endpoint presets
- response mode
- speech primary path
- voice interaction mode
- voice input backend
- auto-speak toggle
- auto-send-after-dictation toggle
- Unified Gateway fallback/debug toggles
- connection test
- chat smoke test
- local history clear
- voice capture history
- voice debug event log

### 5.5 Operator hub

`OperatorHubView` is the in-app dashboard hub. It includes:

- local session counts
- remote dashboard summary cards
- remote source filters
- remote session search
- favorite remote sessions
- recent remote Hermes sessions
- local phone sessions
- memory preview and full browser
- jobs preview and full browser

This is already more than a simple "history" screen; it is a compact mobile operator surface over Hermes state.

## 6. Behavior matrix

| User intent | Primary route | Fallback / compatibility | Main app owner |
| --- | --- | --- | --- |
| Send a normal text turn | `POST /gateway/mobile/runs` + SSE | `/shortcut/status` for accepted/background refresh | `ChatViewModel.send`, `RelayClient.streamReply` |
| Browse remote Hermes activity | `/dashboard/*`, `/api/jobs` | none | `OperatorHubView`, `ChatViewModel.refreshRemoteDashboard` |
| Use local speech capture | `VoiceAssistant.swift` + `ChatViewModel` | none | `ChatViewModel.toggleListening` / local voice helpers |
| Use Unified Gateway speech route | `UnifiedSpeechGatewayClient` session + current text send path | local-device route remains available as fallback | `ChatViewModel.startUnifiedSpeechGatewaySessionIfNeeded` |
| Reopen old work | `UserDefaults` local sessions + remote session detail routes | none | `OperatorHubView`, `ChatViewModel.activateConversation` |

## 7. Primary chat flow: mobile gateway runs

This is the main chat path used by the iOS app today.

### 7.1 Start request

`RelayClient.streamReply` sends:

- `POST /gateway/mobile/runs`

Payload:

```json
{
  "input": "<user text>",
  "conversation": "<conversation name>",
  "instructions": "<mobile-friendly instructions derived from response mode>"
}
```

Notable behaviors:

- the app no longer sends `text` to `/shortcut` for its normal path
- the app does not currently send `client_id`, but the server supports it
- the app sets a longer mobile budget and expects long-lived streaming responses

### 7.2 Run start response

The gateway returns `202` with:

- `run_id`
- `status = started`
- `conversation`
- `session_key`
- `session_id` (may be `null` initially)

`ChatViewModel.send` appends:

- a `.sending` user bubble
- an empty pending assistant bubble immediately

so the transcript has a placeholder ready for incoming deltas.

### 7.3 SSE event stream

The client then opens:

- `GET /gateway/mobile/runs/{run_id}/events`

The server writes Server-Sent Events with JSON payloads inside `data: ...` lines.

Current event types emitted by the gateway path:

- `run.started`
- `status`
- `commentary`
- `tool.started`
- `message.delta`
- `run.completed`
- `run.failed`

The server also sends keep-alive comments every 30 seconds if nothing else is emitted.

### 7.4 How the app maps events into UI

`ChatViewModel.send` handles streaming events like this:

- `started`  
  updates `statusText` to "Hermes is working..."
- `status`  
  updates the top status banner
- `commentary`  
  updates status text if the assistant has not started streaming visible output yet
- `toolStarted`  
  surfaces tool name and preview in the status banner
- `messageDelta`  
  appends visible assistant text into the pending assistant bubble
- `completed`  
  marks the assistant bubble as `.sent` and stores the final output

This is the key difference from the earlier docs: the app now has a streamed run lifecycle instead of waiting for one final shortcut-style reply payload.

### 7.5 Completion behavior

On successful completion:

- the last user bubble becomes `.sent`
- the assistant placeholder becomes `.sent`
- the final output remains in that same assistant bubble
- the app may auto-speak the result if enabled

On failure:

- the user bubble becomes `.failed`
- if the assistant bubble never received visible text, it is removed
- otherwise the assistant bubble is marked `.failed`

## 8. Compatibility/background flow: `/shortcut` and `/shortcut/status`

The old Apple Shortcut path still exists in the gateway:

- `POST /shortcut`
- `GET /shortcut/status?conversation=...`

This path still matters for three reasons:

1. Apple Shortcuts / Siri / watch flows still use it.
2. The gateway still maintains per-conversation status in memory.
3. `ChatViewModel` still has accepted/background polling logic for compatibility with `accepted` responses.

### 8.1 Why the app still keeps pending polling logic

`ChatViewModel` can still handle:

- `RelayReply.status == accepted`
- a pending assistant bubble
- periodic refresh against `/shortcut/status`

That logic remains useful as a compatibility fallback, even though the current main iOS transport is the SSE mobile-run path.

### 8.2 Shortcut compatibility path on the server

`/shortcut` still:

- validates Apple-style request bodies
- calls Hermes core directly through `/v1/responses`
- supports sync/async/background behavior
- optionally mirrors to Telegram

That is now best understood as a compatibility sidecar, not the main iPhone chat transport.

## 9. Mobile gateway server internals

The most important server-side change is that `apple_shortcut_relay.py` now also hosts a real streaming mobile gateway.

### 9.1 `MobileGatewayAdapter`

The script defines `MobileGatewayAdapter`, a thin pseudo-platform adapter built on top of gateway internals.

It:

- subclasses `BasePlatformAdapter`
- identifies itself as `Platform.API_SERVER`
- creates a DM-like source for the iPhone client
- captures outgoing send/edit/typing activity from the gateway runtime
- converts that activity into queue events consumed by SSE

### 9.2 `GatewayRunner` reuse

The server lazily constructs a `GatewayRunner` and wires the adapter to:

- `runner._handle_message`
- `runner.session_store`
- `runner._handle_active_session_busy_message`

That means mobile runs are not a separate execution stack bolted on the side. They reuse Hermes gateway runtime behavior and session handling.

### 9.3 Session identity for mobile runs

The gateway derives a synthetic mobile source from:

- `conversation`
- `client_id` or `X-Hermes-Client-Id`

It sanitizes those components and builds a `SessionSource` with:

- platform = `API_SERVER`
- chat_id = `<client>--<conversation>`
- DM-style metadata

The resulting source is used to derive a gateway session key and bind the mobile run into the existing session store.

### 9.4 Run state tracked in memory

Each mobile run stores:

- an event queue
- conversation
- session key
- session id
- stream text
- final text
- last status
- typing flag
- completion future
- task handle

This state is held in the gateway process under `_MOBILE_GATEWAY_RUNS_KEY`.

### 9.5 Concurrency and lifecycle

The gateway caps concurrent mobile runs with:

- `APPLE_RELAY_MAX_CONCURRENT_RUNS`

defaulting to `24`.

Run lifecycle:

1. create run state and queue
2. enqueue `run.started`
3. pass a `MessageEvent` into the gateway runtime
4. stream status/commentary/tool/message deltas through the queue
5. mark completed or failed
6. emit a final SSE event
7. remove run state after the stream closes and the task is done

## 10. Dashboard and operator endpoints

The iOS app uses the same gateway base URL for operator-style reads.

### 10.1 Health

- `GET /health`

Returns:

```json
{
  "status": "ok",
  "service": "hermes-mobile-gateway"
}
```

### 10.2 Dashboard summary

- `GET /dashboard/summary`

Built from `SessionDB` aggregate counts:

- total sessions
- active sessions
- recent 24h sessions
- total messages
- total tool calls
- estimated cost
- top sources

### 10.3 Remote sessions and transcript

- `GET /dashboard/sessions`
- `GET /dashboard/session/{session_id}`

Current support:

- limit
- source filter
- full-text search through `q`
- normalized transcript messages with `role`, `content`, `timestamp`, `tool_name`

### 10.4 Memory

- `GET /dashboard/memory`

Built from Hermes memory files through helper functions already used elsewhere in the repo.

### 10.5 Jobs

- `GET /api/jobs`

This is the route the iOS app uses now, even though `/dashboard/jobs` also exists server-side.

## 11. `ChatViewModel` responsibilities

`ChatViewModel` is the central app-state owner.

### 11.1 Local responsibilities

It owns:

- current messages
- draft text
- send state
- voice state
- local conversation activation
- local persistence in `UserDefaults`
- pending assistant placeholder behavior
- speech debug events
- voice capture history

### 11.2 Derived assistant presentation

`ChatViewModel` still uses a clean semantic state machine:

- `idle`
- `listening`
- `thinking`
- `speaking`
- `degraded`

That state is derived from:

- `voiceState`
- `voiceSessionState`
- `isSending`
- pending assistant replies
- dashboard or local error state

### 11.3 Remote dashboard loading

`refreshRemoteDashboard` fetches summary, sessions, memory, and jobs concurrently with `async let`.

It preserves partial success:

- failed sections are cleared
- successful sections remain visible
- `remoteDashboardErrorText` aggregates section failures

### 11.4 Favorite remote sessions

Remote session favorites are persisted separately in `UserDefaults` under:

- `HermesAssistant.favoriteRemoteSessions`

## 12. Voice pipeline

The voice architecture is no longer just a simple local mic wrapper. It now has routing, interaction modes, history, and a gateway rollout seam.

### 12.1 Top-level speech routes

The app stores a **Speech Primary Path** in settings:

- `localDevice`
- `unifiedGateway`

The resolved runtime route becomes a `VoiceSessionRoute`:

- `.localDevice(.native)`
- `.localDevice(.whisper)`
- `.unifiedGateway`

### 12.2 Local-device path

The local route still supports two input backends.

#### Native path

`NativeSpeechVoiceAssistant`:

- requests speech recognition and microphone permissions
- captures audio through `AVAudioEngine`
- streams partial transcripts live
- emits a final transcript when recognition completes
- uses `AVSpeechSynthesizer` for local speech output

#### Whisper path

`WhisperVoiceAssistant`:

- records locally to `.m4a`
- loads `WhisperKit(model: "tiny", download: true, load: true)`
- emits one final transcript after transcription
- also uses `AVSpeechSynthesizer` for local speech output

### 12.3 Unified Speech Gateway path

`RelayClient.swift` now contains a substantial websocket-style Unified Speech Gateway client and audio playback controller.

Current event model includes:

- session started
- status / phase changes
- partial transcript
- final transcript
- turn ready
- TTS start / chunk / end
- interrupt ack
- stopped
- error

`ChatViewModel` already knows how to:

- start a gateway speech session if needed
- map gateway phases back into the semantic assistant state machine
- stage transcripts and turn-ready payloads into the existing text-send flow
- request gateway playback for a Hermes reply
- fall back to local playback if gateway playback does not complete in time

This means the app is already architected for a hybrid speech front-end, even though the Unified Gateway route is still a rollout lane rather than the only production-default voice path.

### 12.4 Voice interaction modes

The app currently exposes three interaction modes:

- **Conversation**
- **Quick Dictate**
- **Command Draft**

Behaviorally:

- **Conversation** keeps a foreground voice session alive across turns
- **Quick Dictate** captures one turn and sends it quickly
- **Command Draft** captures one turn and leaves the transcript in the composer for editing/sending

### 12.5 Voice history and debug surfaces

The app now also keeps:

- `voiceDebugEvents`
- `voiceHistoryEntries`

Those surface into Settings as:

- **Voice Event Log**
- **Voice Capture History**

The history view supports:

- replay text through current playback handling
- load a captured transcript back into the composer
- clear captured voice history

### 12.6 Current voice limitations

- Whisper still has no partial transcript stream
- the Unified Speech Gateway route is present, but the rollout and backend maturity are still in progress
- local and gateway playback orchestration is more capable than the original app, but still not the same thing as a fully end-to-end speech-native stack
- voice behavior is increasingly shell-first and conversational, but the underlying reasoning/tool backend is still text-centric Hermes

## 13. Settings migration behavior

One of the most important invisible changes is the URL migration layer.

`RelaySettings.init()` calls `migrateStoredConnectionSettingsIfNeeded()`, which uses `HermesEnvironment.migratedMobileGatewayBaseURL(...)`.

Current migration behavior includes:

- add `http://` if the saved value had no scheme
- rewrite old `:8642` values to `:8756`
- strip known endpoint paths such as:
  - `v1/responses`
  - `v1/runs`
  - `gateway/mobile/runs`
  - `dashboard/summary`
  - `dashboard/sessions`
  - `dashboard/session/...`
  - `dashboard/memory`
  - `dashboard/jobs`
  - `api/jobs`
  - `health`
- on real devices, rewrite loopback hosts to a preferred LAN/Tailscale endpoint when possible
- initialize the speech-gateway base URL from the main relay base URL when no explicit speech-gateway URL was stored yet
- migrate older installs toward `SpeechPrimaryPath.unifiedGateway` as the current default rollout choice

This lets the app recover gracefully from older saved connection strings without asking the user to manually clean them up.

## 14. Tests mapped to behavior

### 14.1 iOS tests

`ChatViewModelTests.swift` currently covers:

| Behavior | Example coverage |
| --- | --- |
| Local session continuity | conversation summary sorting, delete/fallback behavior |
| Remote operator reads | dashboard success paths, partial-failure aggregation, remote search forwarding, session detail loading |
| Chat flow | send success/failure, accepted/pending compatibility flow, retry, regenerate |
| Voice interaction modes | auto-send, draft retention, command-draft behavior, conversation pause/resume/recover behavior |
| Voice observability | voice debug events, voice history entries, assistant presentation semantics |
| Settings migration | relay URL migration and endpoint normalization |

### 14.2 Gateway tests

`test_apple_shortcut_relay.py` currently covers:

- helper functions
- health route
- shortcut auth and sync/async behavior
- mobile gateway run start plus streamed completion
- conversation status endpoint
- dashboard summary
- dashboard session list and search
- dashboard transcript detail
- memory payload
- jobs payload

## 15. Docs map

- `apps/hermes-assistant-ios/README.md`  
  onboarding and developer orientation
- `apps/hermes-assistant-ios/docs/current-state-architecture.md`  
  current implementation reference and canonical architecture source
- `apps/hermes-assistant-ios/docs/plans/2026-04-19-hermes-ios-dashboard-roadmap-v2.md`  
  future-state operator/dashboard roadmap
- `apps/hermes-assistant-ios/docs/plans/2026-04-19-hermes-ios-major-features-roadmap.md`  
  future-state product roadmap

## 16. Known caveats

### 16.1 Main transport and compatibility transport now coexist

This is intentional, but docs must be careful:

- main iOS app path: `/gateway/mobile/runs` + SSE
- compatibility path: `/shortcut` + `/shortcut/status`

### 16.2 Conversation status remains in-memory

`/shortcut/status` and mobile-run conversation status are stored in the gateway process, not persisted durably across gateway restarts.

### 16.3 Jobs have two server routes

The server exposes both `/dashboard/jobs` and `/api/jobs`. The app uses `/api/jobs`, so docs should not claim `/dashboard/jobs` is the main client path.

### 16.4 `mirrorToTelegram` remains stored but unused by the iOS app

`RelaySettings` still persists `mirrorToTelegram`, but the current iOS streaming path does not use it. Telegram mirroring remains a capability of the legacy Shortcut flow, not of the current iPhone chat flow.

### 16.5 Some settings copy is more ambitious than the transport reality

The Settings screen now frames the connection as a Hermes API/gateway connection, which is directionally correct. However, some explanatory copy still compresses multiple layers into a simpler story.

The implementation today is more precise than that UI copy:

- the app talks to the mobile gateway server on `:8756`
- the app can also initiate a Unified Speech Gateway session for the speech rollout path
- the server may proxy into Hermes core or reuse gateway internals depending on the route

So the docs should be treated as the canonical architecture source here, not any single shortened settings sentence.
