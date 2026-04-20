Status: proposed architecture
Date: 2026-04-19
Scope: evolve the current Hermes iOS assistant experience into an XREAL One / One Pro product direction

# Hermes XREAL One Pro Architecture Plan

## 1. Executive Decision

Build the XREAL version as a Beam Pro-first native Android spatial shell that reuses the existing Hermes mobile gateway contracts.

Do not treat XREAL One / One Pro as a standalone app host. Based on the current official XREAL docs, the supported custom-app workflow is Unity/XREAL SDK on a host device such as Beam Pro or a supported Samsung flagship phone, with the glasses acting as the spatial display and input surface.

The right product shape is:

- glasses: assistant-first, voice-first, glanceable shell
- phone or Beam Pro handheld screen: setup, history, diagnostics, and operator surfaces
- Hermes gateway on the Mac or server: single backend contract for runs, streaming, memory, sessions, jobs, and later voice sessions

## 2. What To Preserve From The Current iOS App

The current iOS app already has the right product split to inspire the XREAL version:

- assistant-first shell rather than dashboard-first home
- explicit presence states: idle, listening, thinking, speaking, degraded
- one gateway for chat and operator reads
- short-form assistant shell plus separate operator hub
- streaming run events rather than request/response polling only
- voice as a primary interaction path

Current repo references:

- [README.md](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/README.md)
- [current-state-architecture.md](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/docs/current-state-architecture.md)
- [ShellHomeView.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/ShellHomeView.swift)
- [OperatorHubView.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift)
- [RelayClient.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/RelayClient.swift)
- [ChatViewModel.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/ChatViewModel.swift)
- [RelaySettings.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/RelaySettings.swift)

## 3. External Research Summary

### Confirmed from current official XREAL docs

- The active SDK lane is XREAL SDK 3.1.0 with Unity XR Plugin, XR Interaction Toolkit, and optional AR Foundation.
- The documented development workflow targets Android hosts: Beam Pro or supported Android phones.
- XREAL One / One Pro should be treated as host-connected glasses, not a documented standalone app runtime.
- Android-phone development requires ControlGlasses.
- Beam Pro is the lowest-friction first-party host path.
- Nebula is no longer the forward development path.
- XREAL One series is 3DoF by default.
- 6DoF on the One series is accessory-gated through XREAL Eye / RGB camera and firmware updates.

### Important nuance

The compatibility docs and product pages do not describe a clean, app-store-like "push directly to the glasses" model. The documented flow is:

1. build Android app on host device
2. install to Beam Pro or supported Android phone
3. connect glasses
4. launch via MyGlasses or ControlGlasses

### Sources

- [XREAL SDK Overview](https://docs.xreal.com/)
- [Getting Started with XREAL SDK](https://docs.xreal.com/Getting%20Started%20with%20XREAL%20SDK)
- [Compatibility](https://docs.xreal.com/XREALDevices/Compatibility)
- [XREAL Glasses](https://docs.xreal.com/XREALDevices/XREAL%20Glasses)
- [SDK Download / Release Notes](https://developer.xreal.com/download/)
- [XREAL Beam Pro](https://www.xreal.com/us/beampro)
- [XREAL One Pro](https://www.xreal.com/us/one-pro)
- [Access RGB Camera](https://docs.xreal.com/Camera/Access%20RGB%20Camera)
- [Design Guide](https://docs.xreal.com/category/design-guide)

## 4. Product Recommendation

Hermes on XREAL should not be a floating copy of the phone UI.

It should be a wearable interaction layer:

- quick ask, quick answer
- glanceable live state
- short streaming replies
- safe confirmations
- interrupt and resume
- handoff to deeper surfaces on phone or handheld

The guiding rule:

If the interaction needs scrolling, browsing, configuration, transcript archaeology, or multi-step review, it belongs off-headset.

## 5. Architecture Options

### Option A: Tethered iPhone shell

Reuse the current iOS app nearly as-is and show it through XREAL as a large floating display.

Pros:

- fastest prototype
- maximum reuse
- lowest initial engineering cost

Cons:

- not a real headset UX
- phone-centric input model
- weak differentiation
- turns Hermes into "a big floating phone app"

Decision:

- acceptable for validation
- not the strategic product

### Option B: Native XREAL spatial shell on Beam Pro

Build a new Beam Pro-first native client using Unity + XREAL SDK.

Pros:

- aligned with XREAL's official development path
- best headset-specific UX
- clean assistant-first shell
- future room for spatial layouts, gaze, controller, and accessory-driven enhancements

Cons:

- new client stack
- Unity/XR build complexity
- device matrix and hardware validation work

Decision:

- recommended primary architecture

### Option C: Split-runtime companion model

Run the headset shell on Beam Pro / XREAL while keeping deep operator control on the phone companion.

Pros:

- best long-term product shape
- preserves assistant shell vs operator hub split
- avoids stuffing complex control surfaces into the headset

Cons:

- requires pairing and handoff logic
- more session continuity work
- more auth/bootstrap complexity

Decision:

- phase 2 target after the headset MVP exists

## 6. Recommended System Topology

```mermaid
flowchart LR
    G["XREAL One / One Pro"]
    H["Beam Pro / Supported Android Host\nHermes Spatial Shell"]
    P["Phone Companion\nOperator + Setup Surfaces"]
    M["Hermes Mobile Gateway :8756"]
    C["Hermes Core"]
    S["SessionDB + Memory + Jobs"]
    V["Unified Speech Gateway"]

    G --> H
    H --> M
    P --> M
    M --> C
    M --> S
    M --> V
```

### Runtime responsibilities

#### XREAL glasses

- display the spatial shell
- render presence and reply surfaces
- support 3DoF baseline
- optionally support richer capabilities if the validated hardware matrix allows

#### Beam Pro / Android host

- run the Hermes spatial client
- manage input routing
- handle local app lifecycle
- own short session continuity for headset interactions
- connect to the Hermes mobile gateway

#### Phone companion

- setup and auth bootstrap
- history and transcript browsing
- memory and jobs browsing
- diagnostics
- longer-form review
- future remote-control / handoff surfaces

#### Hermes mobile gateway

- `POST /gateway/mobile/runs`
- `GET /gateway/mobile/runs/{run_id}/events`
- `GET /dashboard/summary`
- `GET /dashboard/sessions`
- `GET /dashboard/session/{session_id}`
- `GET /dashboard/memory`
- `GET /api/jobs`
- future speech-session websocket lane

## 7. Headset Client Architecture

### 7.1 Headset-facing modules

- Presence Shell
- Transcript Ribbon
- Action / Confirmation Card
- Follow-up Chip Row
- Input Router
- Voice Session Manager
- Session Continuity Store
- Companion Handoff Bridge

### 7.2 Presence Shell

Preserve the current iOS app's strongest idea:

- assistant state is the primary home surface

States:

- idle
- listening
- thinking
- speaking
- degraded

The shell should answer:

- what is Hermes doing right now?
- what can I do next?
- do I need to confirm anything?

### 7.3 Transcript Ribbon

Do not bring the full transcript into the glasses.

Show only:

- current user turn
- live streaming assistant reply
- maybe one recent prior turn

Anything deeper should hand off to the phone companion.

### 7.4 Confirmation Card

Use a two-step commit for anything sensitive:

- summarize intended action
- approve, cancel, or move to phone

This is especially important in a wearable context where accidental action costs are higher.

### 7.5 Input Router

Phase 1 inputs:

- push-to-talk voice
- controller or touch-driven confirm / cancel
- simple follow-up chips
- optional gaze targeting for large affordances

Phase 2 inputs:

- richer gaze patterns
- controller refinements
- accessory-dependent spatial input expansions

Do not assume hand tracking is available for the baseline One / One Pro product.

### 7.6 Voice Session Manager

The current Hermes backend already hints at a future unified voice seam, but it is not ready to be the sole production path yet.

Repo references:

- [RelaySettings.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/RelaySettings.swift)
- [RelayClient.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/RelayClient.swift)
- [unified_speech_gateway.py](/Users/viswanathvachanala/.hermes/hermes-assistant/scripts/unified_speech_gateway.py)

Implication:

- MVP should not depend on the current speech gateway as the only path
- the headset architecture should preserve a pluggable voice route
- production voice needs a real STT/VAD/TTS pipeline before voice becomes the default always-on path

## 8. UX Information Architecture

### In glasses

- Now
- Next
- Confirm
- Continue

### Off headset

- Setup
- History
- Sessions
- Memory
- Jobs
- Diagnostics
- Detailed controls

### Recommended UI regions

- Presence / Status Rail
- Conversation Lane
- Confirmation Card
- Follow-up Chips
- Context Drawer
- Handoff Panel
- Safety Banner

## 9. Deployment Model

### What "push to XREAL One" means today

As of 2026-04-19, the practical supported meaning is:

- install the custom app to Beam Pro or supported Android phone
- connect XREAL One / One Pro
- launch through MyGlasses or ControlGlasses

This is not the same as shipping an app that installs into the glasses themselves as a standalone runtime.

### Development / QA path

1. build Unity Android app
2. install to Beam Pro first
3. validate ControlGlasses path only as a secondary lane
4. test XREAL One / One Pro on guaranteed 3DoF baseline
5. separately validate XREAL Eye / RGB camera combinations before promising 6DoF features

## 10. Phased Delivery Plan

### Phase 0: hardware and platform validation

Goals:

- validate Beam Pro as the primary host
- validate One / One Pro 3DoF baseline
- validate whether Eye-enabled 6DoF changes the product value materially
- lock the supported hardware matrix

Exit criteria:

- explicit supported-devices table for internal use
- decision on whether 6DoF is MVP or post-MVP

### Phase 1: shared gateway hardening

Goals:

- formalize a headset-client contract on top of existing mobile gateway endpoints
- add explicit capability metadata such as `host_type`, `dof_mode`, `input_route`, and `device_id`
- harden auth beyond the current shared-secret posture

Exit criteria:

- stable run lifecycle contract
- stable event taxonomy for headset UI
- stable pairing and session identifiers

### Phase 2: headset MVP

Goals:

- native spatial shell
- presence-driven home
- push-to-talk
- streaming reply ribbon
- interrupt
- concise TTS playback
- safe confirmation flows
- off-headset handoff for anything deep

Exit criteria:

- one-session conversational loop feels complete
- long tasks can summarize and hand off
- the headset is useful without becoming a dashboard

### Phase 3: voice stack completion

Goals:

- replace placeholder STT/TTS behavior in the unified speech gateway
- add real streaming STT
- add real VAD
- add production TTS
- support interruption and re-entry cleanly

Exit criteria:

- voice feels primary rather than experimental
- fallback behavior is explicit and reliable

### Phase 4: spatial enhancements

Goals:

- anchored panes
- improved targeting and gaze affordances
- richer companion handoff
- optional 6DoF layouts if the validated device matrix supports them

Exit criteria:

- spatial UI adds real value, not novelty
- the app remains calm and glanceable

## 11. Biggest Risks

### 1. Overbuilding for spatial features too early

Risk:

- building a complex spatial app before validating that the core Hermes assistant loop actually benefits from spatiality

Mitigation:

- ship 3DoF-first assistant shell
- treat room-anchored spatial UI as a later enhancement

### 2. Voice path immaturity

Risk:

- the current unified speech gateway is not ready to be the only production path

Mitigation:

- keep voice routing abstract
- do not let headset MVP depend on unfinished STT/TTS backend work

### 3. Device matrix confusion

Risk:

- mismatch between One / One Pro / Beam Pro / Samsung / XREAL Eye capabilities

Mitigation:

- write and maintain an internal validated matrix
- promise only what is physically tested

### 4. Dashboard creep

Risk:

- turning the headset into a floating operator console

Mitigation:

- keep operator surfaces off-headset in MVP
- preserve assistant-first shell identity

### 5. Auth and session continuity

Risk:

- companion/handoff flows become fragile without a formal session model

Mitigation:

- explicitly version the headset-client contract
- add stable pairing and handoff metadata early

## 12. Open Questions

- Is Beam Pro the only supported shipping lane we want to bless initially, or do we also want to support Samsung-hosted installs at launch?
- Does XREAL Eye meaningfully improve the Hermes experience, or is 3DoF enough for the first product?
- Should the phone companion be iPhone-first, Android-first, or both?
- Do we want the same conversation namespace shared across headset and phone, or explicit handoff sessions?
- Is gaze worth including in MVP, or should MVP stay voice + controller only?

## 13. Final Recommendation

Build Hermes for XREAL One / One Pro as:

- Beam Pro-first
- native Android spatial shell
- Hermes mobile gateway-backed
- 3DoF baseline
- assistant-first and voice-first
- operator surfaces off-headset

In short:

Do not port the entire iPhone app into the glasses.

Port the assistant shell, reuse the gateway contracts, and treat the operator hub as a companion surface.
