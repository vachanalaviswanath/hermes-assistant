Status: proposed architecture
Date: 2026-04-19
Scope: evolve the current Hermes assistant experience into a VITURE Luma Pro / Luma Ultra product direction, and compare it directly against the XREAL plan

# Hermes VITURE Luma Architecture Plan

## 1. Executive Decision

If the goal is a real assistant product with custom runtime control, the best current VITURE target is:

- `VITURE Luma Ultra + VITURE Pro Neckband`

If cost or complexity needs to stay lower, the fallback VITURE target is:

- `VITURE Luma Pro + VITURE Pro Neckband`

But that should be treated as a `3DoF-first` product, not a full spatial assistant target.

The right Hermes shape on VITURE is:

- in glasses: slim assistant shell
- on Neckband: primary custom app host
- on phone/web: operator and deep-control surfaces
- on Hermes gateway: shared backend for runs, streaming, sessions, memory, jobs, and later voice-session expansion

The biggest difference from the XREAL plan is this:

- XREAL is best approached as a host-device display-first platform
- VITURE is best approached as a Neckband-first assistant runtime with optional lower-level Glasses SDK expansion later

## 2. What Carries Over From The Current iOS App

The current Hermes iOS app already has the right product split:

- assistant-first shell
- explicit presence states
- streaming run lifecycle
- one gateway for both chat and operator reads
- operator hub separated from the main assistant shell

Current repo references:

- [README.md](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/README.md)
- [current-state-architecture.md](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/docs/current-state-architecture.md)
- [2026-04-19-hermes-xreal-one-pro-architecture.md](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/docs/plans/2026-04-19-hermes-xreal-one-pro-architecture.md)
- [ShellHomeView.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/ShellHomeView.swift)
- [OperatorHubView.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/OperatorHubView.swift)
- [RelayClient.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/RelayClient.swift)
- [ChatViewModel.swift](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/HermesAssistant/ChatViewModel.swift)

## 3. Official VITURE Runtime Lanes

### Lane A: VITURE XR SDK for Unity on Pro Neckband

This is the clearest official custom-app lane.

Confirmed from current docs:

- Unity 6000+
- Android build target
- deploy APK to Pro Neckband
- enable developer mode + wireless debugging
- `adb pair`, `adb connect`, `adb install`
- launch through SpaceWalker on the Neckband

Sources:

- [VITURE Developer](https://www.viture.com/developer)
- [Unity overview](https://developer.viture.com/unity/overview)
- [Unity requirements](https://developer.viture.com/unity/requirements)
- [Unity getting started](https://developer.viture.com/unity/getting_started)

### Lane B: VITURE XR Glasses SDK

This is an official lower-level cross-platform toolkit.

VITURE says it supports:

- Android
- Linux
- Windows
- macOS

And exposes:

- 3DoF / 6DoF tracking
- raw IMU data
- camera access
- real-time device control

Source:

- [VITURE Developer](https://www.viture.com/developer)

Important interpretation:

This looks like a strong future expansion path, but the public docs do not describe it as the main shipping custom-app runtime in the same way the Neckband Unity path is described.

### Lane C: SpaceWalker companion surfaces

These are official product lanes, but they are not the same as a general custom immersive app host.

Important constraints:

- `SpaceWalker for Mac` and `SpaceWalker for Windows` document 6DoF on Luma Ultra and 3DoF on the other glasses
- `SpaceWalker iOS` and `SpaceWalker Android` do not provide the same full 6DoF story
- VITURE explicitly says 6DoF is not supported in SpaceWalker iOS/Android apps for Luma Ultra

Sources:

- [Luma introduction](https://academy.viture.com/xr_glasses/luma_introduction)
- [SpaceWalker for Android](https://academy.viture.com/xr_glasses/spacewalker_android)
- [SpaceWalker for iOS](https://academy.viture.com/xr_glasses/spacewalker_ios)
- [SpaceWalker for Mac](https://academy.viture.com/xr_glasses/spacewalker_mac)
- [SpaceWalker for Windows](https://academy.viture.com/xr_glasses/spacewalker_windows)

### Lane D: Generic APK sideloading on Neckband

This is officially documented, but it is not the same as “fully supported XR app runtime.”

VITURE explicitly says:

- you can sideload apps to the Neckband
- VITURE does not guarantee all apps are compatible

Source:

- [Neckband apps](https://academy.viture.com/neckband/apps)

This makes sideloading a valid escape hatch, but not the preferred foundation for a serious Hermes product.

## 4. Material Product Difference: Luma Pro vs Luma Ultra

### Luma Pro

Treat as:

- `3DoF-first`
- display-first assistant shell
- restrained interaction model

Current public positioning:

- 3DoF via SpaceWalker
- no public full 6DoF custom-app story
- no current public hand-gesture assistant target comparable to Ultra

Source:

- [Luma introduction](https://academy.viture.com/xr_glasses/luma_introduction)

### Luma Ultra

Treat as:

- premium assistant target
- full 6DoF-capable hardware
- hand gesture capable
- camera-aware AR-capable device

Current public positioning:

- 6DoF
- hand gestures
- front RGB camera
- dual grayscale depth cameras
- microphone
- best support on Pro Neckband
- documented 6DoF on macOS and Windows companion surfaces
- no 6DoF in SpaceWalker iOS/Android

Sources:

- [Luma Ultra product page](https://www.viture.com/product/viture-luma-ultra-xr-glasses)
- [Luma introduction](https://academy.viture.com/xr_glasses/luma_introduction)

## 5. Recommended Hermes Product Shape On VITURE

Hermes on VITURE should be a wearable copilot, not a floating clone of the full phone app.

### In glasses

- presence state
- current question / reply lane
- short streaming answer
- confirmation card
- follow-up chips
- interrupt / continue
- one recent prior turn at most

### Off glasses

- setup and pairing
- full history
- sessions and search
- memory
- jobs
- diagnostics
- long-form review
- deeper settings

### Core design rule

If it needs scrolling, comparison, configuration, transcript archaeology, or multi-step editing, it belongs off-headset.

## 6. Architecture Options

### Option A: Pro Neckband-first Android shell

Build Hermes as a custom Android app for the Pro Neckband using the official VITURE Unity XR path.

Pros:

- closest match to official docs
- lowest product risk
- strongest custom assistant lane
- best fit for Luma Ultra

Cons:

- still a new Android client
- capability gating is required
- runtime behavior differs across Neckband mode and model

Decision:

- recommended primary architecture

### Option B: Dual-runtime wearable platform

Build a shared Hermes wearable core with:

- `NeckbandRuntime`
- `GlassesSdkRuntime`

Pros:

- best long-term VITURE architecture
- expands to desktop and host-driven scenarios later
- matches VITURE’s dual official surfaces

Cons:

- too much upfront architecture cost for MVP

Decision:

- phase 2 direction

### Option C: Thin HUD companion

Ship only a minimal VITURE shell and keep most logic on existing companion surfaces.

Pros:

- fastest validation
- minimal initial work

Cons:

- repeats the “floating companion” weakness
- wastes VITURE’s stronger custom runtime story

Decision:

- acceptable prototype only

## 7. Recommended System Topology

```mermaid
flowchart LR
    G["VITURE Luma Pro / Luma Ultra"]
    N["VITURE Pro Neckband\nHermes XR Shell"]
    P["Phone / Web Companion\nOperator Surfaces"]
    M["Hermes Mobile Gateway :8756"]
    C["Hermes Core"]
    S["SessionDB + Memory + Jobs"]
    X["Optional Glasses SDK Hosts\nWindows / macOS / Android / Linux"]

    G --> N
    N --> M
    P --> M
    X --> M
    M --> C
    M --> S
```

### Runtime responsibilities

#### Glasses

- render headset shell
- report effective capability envelope
- expose tracking and camera capabilities through runtime

#### Pro Neckband

- primary official app host
- own Hermes wearable client lifecycle
- manage XR runtime context
- support installation and updates

#### Phone / web companion

- operator hub
- diagnostics
- setup
- transcript and history
- memory and jobs

#### Hermes gateway

- `POST /gateway/mobile/runs`
- `GET /gateway/mobile/runs/{run_id}/events`
- `GET /dashboard/summary`
- `GET /dashboard/sessions`
- `GET /dashboard/session/{session_id}`
- `GET /dashboard/memory`
- `GET /api/jobs`
- future voice-session route

## 8. Mandatory Capability Model

Unlike the XREAL plan, Hermes on VITURE should not assume one runtime envelope.

Add a runtime capability profile such as:

```text
DeviceCapabilityProfile
  host_runtime: neckband_spacewalker | neckband_android | glasses_sdk_host
  glasses_model: luma_pro | luma_ultra | other
  tracking_mode: fixed | 3dof | 6dof
  input_modes: voice | remote | controller | hand
  camera_access: none | rgb | depth
  shell_mode: wearable | companion
```

Why this matters:

- Luma Pro and Luma Ultra are not equivalent
- Android mode and SpaceWalker mode are not equivalent
- Neckband-hosted and Glasses-SDK-hosted experiences are not equivalent

## 9. Input And Voice Strategy

### MVP input stack

- voice first
- Neckband remote / controller next
- simple follow-up chip selection
- confirmation / cancel affordances

### Ultra-only enhancements

- hand-first affordances
- richer spatial placement
- camera-aware interaction

### Important constraint

Do not build Hermes around VITURE’s built-in assistant features as if they were a developer extension platform.

Reason:

- they are product features
- I found no public extension API that turns them into a Hermes platform

Sources:

- [Neckband apps](https://academy.viture.com/neckband/apps)
- [Neckband setup](https://academy.viture.com/neckband/setup)
- [Neckband input](https://academy.viture.com/neckband/input)

Inference:

Hermes should own its own assistant loop even if the device already ships with voice assistants.

## 10. Official Vs Hacky Paths

### Most official and suitable

1. `Luma Ultra + Pro Neckband + Unity XR SDK`
2. `Luma Pro + Pro Neckband + Unity XR SDK`

These are the best foundations for a Hermes assistant product.

### Official but secondary

3. `XR Glasses SDK host integrations`

This is promising, but should come after the Neckband product is stable.

### Semi-official / fragile

4. Generic APK sideloading on Neckband

Why fragile:

- officially possible
- compatibility not guaranteed

### Not suitable as the primary Hermes lane

5. Relying on SpaceWalker iOS/Android as the main Luma Ultra 6DoF assistant runtime

Why not:

- VITURE explicitly says 6DoF is not supported there

6. Building around built-in VITURE assistant features as if they were open extension surfaces

Why not:

- no public extension surface found

## 11. Advantages And Disadvantages

### VITURE advantages

- stronger official custom-app story for an assistant
- Pro Neckband is a real app host
- documented ADB install path
- Google Play Store on Neckband
- official Unity XR path
- official cross-platform Glasses SDK story
- Luma Ultra gives the best documented 6DoF + hand + camera mix

### VITURE disadvantages

- runtime story is more complex than it first looks
- Neckband mode split matters
- Luma Pro and Luma Ultra need different UX policies
- OpenXR is not yet supported
- public docs do not present one canonical “ship anywhere” deployment story

### XREAL advantages

- cleaner display-first mental model
- easier to think of as host device + glasses surface
- Beam Pro makes a straightforward companion-host architecture

### XREAL disadvantages

- custom assistant runtime is more companion-host centric
- Android phone path is fragile
- 6DoF path is more accessory-dependent
- less favorable if Hermes itself needs to feel like the core product

## 12. Sequential Differences Vs The XREAL Plan

### 1. Host assumption

XREAL:

- Beam Pro / supported Android host first

VITURE:

- Pro Neckband first

### 2. Runtime model

XREAL:

- one main Android-host runtime

VITURE:

- Neckband runtime first
- optional Glasses SDK host runtime second

### 3. Capability policy

XREAL:

- one main product profile with staged enhancements

VITURE:

- Luma Pro and Luma Ultra require distinct capability envelopes

### 4. Input policy

XREAL:

- controller / gaze / shell-first assumptions

VITURE:

- voice + remote/controller first
- hand input only where runtime proves it

### 5. Spatial policy

XREAL:

- 3DoF-first headset shell

VITURE:

- common safe shell first
- selectively enable 3DoF or 6DoF behavior

### 6. Companion story

XREAL:

- glasses shell + phone companion split is very natural

VITURE:

- operator surfaces still belong off-headset
- but the primary app host is more likely Neckband than phone

### 7. Backend impact

XREAL:

- mostly host metadata

VITURE:

- host metadata plus runtime capability discovery and UX gating

## 13. Recommended Phased Plan

### Phase 0: platform validation

Goals:

- verify Neckband deployment flow end-to-end
- validate Luma Pro vs Luma Ultra runtime differences
- prove Hermes shell behavior in SpaceWalker / XR runtime

### Phase 1: gateway contract hardening

Goals:

- add capability metadata
- version wearable client contract
- preserve current mobile gateway surfaces

### Phase 2: Neckband MVP

Goals:

- presence shell
- push-to-talk
- streaming reply ribbon
- interrupt
- safe confirmation
- concise reply playback

### Phase 3: model split

Goals:

- Luma Pro profile
- Luma Ultra profile
- hand / 6DoF features only on validated Ultra paths

### Phase 4: operator handoff

Goals:

- deep surfaces on phone/web
- session continuity
- handoff links / codes / pairing

### Phase 5: Glasses SDK expansion

Goals:

- desktop-hosted VITURE lanes
- Android-hosted advanced integrations
- broader runtime support beyond Neckband

## 14. Final Recommendation

For Hermes as an actual assistant product:

- choose `VITURE Luma Ultra + Pro Neckband`

For Hermes as a cheaper, more restrained pilot:

- choose `VITURE Luma Pro + Pro Neckband`

For Hermes as a display-first shell rather than a first-class assistant runtime:

- XREAL One Pro + Beam Pro remains the cleaner fit

In short:

If you want the stronger custom assistant platform, VITURE currently looks better.

If you want the cleaner display-host architecture, XREAL still looks cleaner.

## 15. Sources

- [VITURE Developer](https://www.viture.com/developer)
- [Unity overview](https://developer.viture.com/unity/overview)
- [Unity requirements](https://developer.viture.com/unity/requirements)
- [Unity getting started](https://developer.viture.com/unity/getting_started)
- [Unity API](https://developer.viture.com/unity/viturexr_api)
- [Neckband apps](https://academy.viture.com/neckband/apps)
- [Neckband quick settings](https://academy.viture.com/neckband/quick_settings)
- [Neckband input](https://academy.viture.com/neckband/input)
- [Neckband setup](https://academy.viture.com/neckband/setup)
- [Luma introduction](https://academy.viture.com/xr_glasses/luma_introduction)
- [Luma Ultra product page](https://www.viture.com/product/viture-luma-ultra-xr-glasses)
- [SpaceWalker for Android](https://academy.viture.com/xr_glasses/spacewalker_android)
- [SpaceWalker for iOS](https://academy.viture.com/xr_glasses/spacewalker_ios)
- [SpaceWalker for Mac](https://academy.viture.com/xr_glasses/spacewalker_mac)
- [SpaceWalker for Windows](https://academy.viture.com/xr_glasses/spacewalker_windows)
- [Legacy Android SDK](https://first.viture.com/developer/viture-sdk-for-android)
- [Legacy Linux SDK](https://first.viture.com/developer/viture-sdk-for-linux)
- [XREAL architecture plan](/Users/viswanathvachanala/.hermes/hermes-assistant/apps/hermes-assistant-ios/docs/plans/2026-04-19-hermes-xreal-one-pro-architecture.md)
