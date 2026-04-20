# Hermes Desk Assistant Design

Status: proposed and conversation-approved
Date: 2026-04-20
Scope: docked iPhone desk assistant experience for Hermes, backed by a pinned live Hermes session on the same Mac

## 1. Summary

Hermes should evolve from a capable iPhone companion into a docked desk assistant that feels like the embodied front end of one long-lived Hermes session.

The first version should optimize for:

- a docked iPhone on the desk
- an assistant-only default home surface
- `hold to talk` as the primary activation model
- Mac-hosted STT/TTS and voice orchestration
- one pinned live Hermes session that preserves continuity over time
- calm completion updates when work finishes or needs attention

The major architectural change is introducing a new `Mac Session Bridge`.
That bridge becomes the stable assistant-facing adapter between the docked iPhone and a live Hermes session running on the same machine.

## 2. Product Intent

The product is not a generic mobile chat client with voice added on top.

It is a desk companion with three qualities:

1. presence: the phone should feel like Hermes is there, not like a dashboard is open
2. continuity: the assistant should stay attached to the same Hermes context over time
3. legibility: when Hermes is busy, the user should understand what is happening without reading raw terminal output

The design goal is to make the docked iPhone feel like the face, ears, and speaker for one assistant identity.

## 3. Goals

- Deliver a calm, assistant-only `Desk Mode` as the default surface on the docked iPhone
- Keep one Hermes session pinned until the user explicitly switches sessions
- Route voice through the Mac so better STT/TTS models can be used
- Present live work in compressed assistant language rather than raw terminal chatter
- Keep chat and operator tools available, but secondary to the main assistant surface
- Support ambient completion updates after long-running work finishes

## 4. Non-Goals for V1

- Wake phrase as the default activation path
- Full always-listening conversation mode
- Multi-device syncing across several phones/tablets
- Exposing raw Hermes internal protocols directly to the iPhone app
- Building a dashboard-first operator experience on the default home screen
- Solving remote/off-site connectivity as the primary product shape

Wake phrase and continuous conversation are deliberate follow-on capabilities that should reuse the same bridge and event model later.

## 5. Current-State Findings

The current iOS app already contains strong ingredients for this direction:

- assistant-first shell UI in [ShellHomeView.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/ShellHomeView.swift)
- semantic assistant presence rendering in [AssistantPresenceView.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/AssistantPresenceView.swift)
- streaming Hermes run transport in [RelayClient.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/RelayClient.swift)
- local and gateway voice logic in [VoiceAssistant.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/VoiceAssistant.swift) and [ChatViewModel.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/ChatViewModel.swift)
- secondary transcript/dashboard/operator surfaces in [ContentView.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/ContentView.swift) and [OperatorHubView.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift)

However, the app currently overloads the client with too many responsibilities:

- `ChatViewModel` owns shell state, transcript orchestration, voice orchestration, dashboard fetches, and gateway playback
- `RelayClient` carries both run APIs and unified speech transport responsibilities
- the current home experience mixes embodied assistant UX with chat-shell and operator affordances

For a desk assistant, that balance should invert: the phone becomes thinner and calmer, while the Mac owns more orchestration.

## 6. Chosen Direction

The approved design direction is:

- docked iPhone first
- assistant-only home by default
- `hold to talk` for V1
- wake phrase and continuous conversation designed as later additions on the same runtime seam
- reactive assistant behavior plus calm completion updates
- Mac-hosted voice path as the primary speech stack
- one pinned live Hermes session as the continuity anchor

The guiding product rule is:

> The docked phone is the embodied front end of one real Hermes session, not a generic mobile API client.

## 7. Product Surfaces

### 7.1 Desk Mode

`Desk Mode` is the default docked home.

It should show only:

- assistant presence / animation
- one primary `hold to talk` action
- a short live state label
- one compact completion/update card when relevant
- a small pinned-session cue

It should not show a full transcript, composer, multiple prompt suggestion blocks, or dashboard-heavy UI by default.

The target density is the approved `B. Calm + A Little Guidance` direction from the design review:

- sparse and calm
- enough orientation to know which session is pinned
- enough feedback to trust that work is happening

### 7.2 Chat Surface

The chat surface is a secondary screen reached by swipe or similar lateral reveal.

Its responsibilities:

- transcript inspection
- typed follow-up input
- richer assistant reply detail
- optional regeneration/retry behaviors

The chat surface exists for control and depth, not as the product identity.

### 7.3 Operator Surface

The operator surface is another secondary screen.

Its responsibilities:

- session switching
- bridge/voice health
- diagnostics
- deeper monitoring/debug affordances

Operator power stays available but visually separate from `Desk Mode`.

## 8. Core Architecture

### 8.1 New Mac Session Bridge

The central architectural addition is a `Mac Session Bridge`.

This is a new assistant-focused service that sits between the docked iPhone and Hermes.

Responsibilities:

- discover available live Hermes sessions on the Mac
- persist and expose the phone's pinned session binding
- accept streamed audio from the phone
- run Mac-side VAD/STT/TTS
- inject finalized turns into the pinned Hermes session
- subscribe to the pinned session's live progress, commentary, and completion state
- compress that state into assistant-friendly events for the phone
- emit completion and attention updates while the phone is idle

The bridge is not a generic dashboard proxy. It is an embodiment adapter for a pinned live session.

### 8.2 Hermes Session

The pinned Hermes session remains the true assistant brain and continuity layer.

The bridge must not fork or flatten that identity into a separate mobile-only context.

The desk assistant should preserve:

- prior context
- ongoing task state
- current work in progress
- follow-up continuity across time

### 8.3 iPhone Client

The iPhone becomes a thinner embodied client.

It owns:

- rendering presence and motion
- capturing `hold to talk` gestures
- local dock UX
- presenting short live status and final reply cards
- navigation into chat/operator surfaces
- local reconnect and session-binding display

It should not own the main voice intelligence pipeline for the pinned-session path.

## 9. iOS Internal Refactor Direction

The current single-view-model structure is too broad for the desk-assistant future state.

The recommended split is:

- `DeskAssistantViewModel`
  - presence state
  - live assistant status
  - hold-to-talk state
  - current reply/update card
- `PinnedSessionStore`
  - selected session identity
  - reconnect state
  - binding lifecycle
- `ChatTimelineViewModel`
  - transcript/history
  - typed follow-up actions
- `OperatorHubViewModel`
  - diagnostics
  - health
  - session switch UI
- `BridgeClient`
  - single transport contract to the `Mac Session Bridge`

This refactor shrinks the burden currently concentrated in [ChatViewModel.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/ChatViewModel.swift).

## 10. Bridge Interaction Contract

The phone should connect to one assistant-centric channel, not a loose collection of transport APIs.

The bridge should expose:

- pinned session identity
- bridge/session reachability
- assistant phase
- short live progress text
- final reply payloads
- completion and attention events

### 10.1 Event Model

The recommended bridge event vocabulary is:

- `assistant.bound`
- `assistant.idle`
- `assistant.listening`
- `assistant.transcribing`
- `assistant.thinking`
- `assistant.progress`
- `assistant.tool`
- `assistant.reply.delta`
- `assistant.reply.final`
- `assistant.speaking`
- `assistant.completed`
- `assistant.error`
- `assistant.needs_attention`

The phone should render these as compressed assistant states, not as raw low-level logs.

### 10.2 V1 Interaction Loop

1. User presses and holds the main voice affordance in `Desk Mode`
2. iPhone streams audio to the bridge
3. Bridge runs VAD/STT on the Mac
4. Bridge finalizes the transcript and sends the turn into the pinned Hermes session
5. Bridge subscribes to Hermes live progress/commentary/tool activity
6. iPhone renders a compressed status view from those events
7. Bridge runs TTS on the Mac and streams playback/output state back
8. iPhone shows speaking state and, when relevant, a short completion card after the task finishes

## 11. State Compression Rules

The home screen should not mirror terminal detail.

Compression rules:

- translate raw commentary into short user-facing progress labels
- collapse multiple tool steps into one intelligible “working” state unless detail is requested in Chat
- show only the latest actionable completion/update card on the home surface
- push richer detail into the swipe-in chat surface

Examples:

- terminal/tool chatter -> `Checking the repo and running validation`
- long thought stream -> `Thinking`
- final long answer -> short summary card on home, full answer in Chat

This keeps `Desk Mode` calm while preserving depth elsewhere.

## 12. Session Binding Model

The assistant should stay pinned to one chosen session until the user explicitly switches it.

Behavior:

- on first setup, the user chooses a live Hermes session to bind
- after binding, the phone reconnects to that same session by default
- if multiple live sessions exist later, the assistant does not automatically jump to the newest one
- switching sessions happens in the operator surface, not implicitly on the home screen

This supports the desired feeling that the assistant remains “the same assistant” over time.

## 13. Error Handling and Degraded Behavior

The design should fail honestly and calmly.

### 13.1 Pinned Session Unavailable

If the pinned Hermes session is gone:

- show `Pinned session unavailable`
- keep `Desk Mode` calm
- expose recovery or switch-session action in operator/chat surfaces
- do not silently attach to a different session

### 13.2 Bridge Reachable, Voice Failing

If bridge voice services fail:

- render a degraded microphone state
- keep typed follow-up available via chat surface
- show explicit status rather than pretending voice is active

### 13.3 Hermes Busy or Long-Running

If the Hermes session is busy but still healthy:

- continue to surface `progress`, `tool`, and `reply.delta`
- do not drop back to an idle-looking screen
- preserve trust by keeping the assistant visibly alive

## 14. Notifications and Ambient Updates

V1 should support calm, bounded proactive behavior:

- completion updates for long-running work
- “needs attention” signals when the bridge/session cannot complete a requested action

V1 should not proactively suggest unrelated ideas or act like a fully autonomous ambient companion.

The proactive range is intentionally narrow:

- reactive by default
- gently informative when work completes or requires attention

## 15. External Reference Influence

### 15.1 Unmute

[Kyutai Unmute](https://github.com/kyutai-labs/unmute) reinforces the importance of a clean orchestration layer around real-time voice components rather than pushing that complexity into the UI.

Applied here:

- keep voice orchestration centralized in the bridge
- keep the phone focused on embodiment and presentation

### 15.2 Hugging Face Speech-to-Speech

[Hugging Face speech-to-speech](https://github.com/huggingface/speech-to-speech) is a useful model for thinking in stages: VAD, STT, reasoning, and TTS as explicit pipeline concerns.

Applied here:

- keep those stages modular in the bridge
- avoid one opaque “voice mode” blob

### 15.3 LOONA / Desk Companion Pattern

[LOONA DeskMate](https://us.keyirobot.com/blogs/news/meet-loona-deskmate-the-desktop-ai-companion-for-work?shpxid=c66b89f7-31a9-4486-93c6-db6638a57965&srsltid=AfmBOooy554uOlfNhFC8hBkv3DfUxivcj4FaUso4prGrQRVUYKjMPRZq) is a product cue for presence and emotional legibility.

Applied here:

- default to assistant embodiment, not tool density
- keep visible states calm and understandable
- let the assistant feel present even when not actively speaking

## 16. Phased Delivery

### Phase 1: Desk Mode Foundation

- introduce `Desk Mode` shell
- strip the default home down to assistant-only presentation
- move chat/dashboard emphasis into secondary surfaces

### Phase 2: Mac Session Bridge

- discover live Hermes sessions
- bind one pinned session
- stream compressed assistant events

### Phase 3: Mac-Hosted Voice Path

- route hold-to-talk audio to the bridge
- run Mac-side STT/TTS
- play back bridge-driven speech states in the phone UI

### Phase 4: Completion Updates

- surface calm finished-task cards
- support attention states for failures or missing session availability

### Phase 5: Future Voice Extensions

- wake phrase
- continuous conversation mode

These later capabilities must reuse the same session-binding and event model rather than introducing a second voice architecture.

## 17. Testing Strategy

Testing should match the new boundaries.

### 17.1 iPhone Client Tests

- `Desk Mode` state rendering from bridge events
- pinned-session reconnect behavior
- chat/operator navigation separation
- degraded-state presentation

### 17.2 Bridge Tests

- session discovery and binding
- voice-turn routing into the pinned session
- event compression correctness
- completion/needs-attention emissions

### 17.3 End-to-End Tests

- hold-to-talk -> STT -> pinned Hermes session -> progress -> final reply -> TTS
- reconnect to same pinned session after time passes
- pinned session unavailable path
- long-running task completion update path

## 18. Main Risks

- The session bridge may become too coupled to Hermes internals if the attachment contract is underspecified
- Compressed progress language could become misleading if not derived carefully from real session events
- Mac-hosted speech introduces more transport dependency between phone and desk machine
- The existing client code will resist this design until view-model boundaries are simplified

## 19. Recommendation

Build the docked assistant around a dedicated `Mac Session Bridge` and a pinned live Hermes session.

This is the best fit for the approved product intent because it:

- preserves one assistant identity over time
- keeps the docked phone calm and embodied
- supports stronger Mac-side speech models
- creates a future-proof path for wake phrase and continuous conversation
- avoids turning the iPhone app into a second full Hermes runtime

## 20. Implementation Readiness

This design is intentionally scoped so one implementation plan can cover it.

The design does not require splitting the project into separate specs yet.
The implementation work is broad, but it remains one coherent initiative:

- reshape the iOS product surface around `Desk Mode`
- introduce the bridge and pinned-session contract
- shift primary voice orchestration to the Mac

