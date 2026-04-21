# Hermes Desk Assistant V1 Runtime Unification Design

Status: proposed and conversation-approved
Date: 2026-04-21
Scope: fully unify the phone-facing Mac runtime for the docked Hermes desk assistant so the V1 voice loop works end to end with one setup path, one service, and one user-facing URL

## 1. Summary

The current desk-assistant branch proves that the docked iPhone UI, pinned-session model, and Mac connectivity can work, but it does not yet produce a reliable V1 assistant loop.

The main problem is architectural mismatch:

- the iPhone experience now looks like one desk assistant
- the Mac runtime is still split across several services and hidden dependencies
- `hold to talk` fails even when the phone is correctly connected, because the bridge still depends on a separate Mac-local STT server on `127.0.0.1:50060`

For V1, Hermes should move to one phone-facing Mac service with one canonical base URL. That service should own:

- dashboard and operator reads
- pinned-session discovery and binding
- voice intake and in-service STT
- turn execution against the pinned Hermes session
- compressed assistant status events back to the phone

The iPhone should configure one Mac URL, not multiple required URLs or hidden localhost services.

For this V1, "unified" means something operationally strict:

- the phone talks only to the Mac service on `8756`
- the separate `8766` bridge runtime is no longer required
- the user never has to understand or configure `50060`
- first-use STT warmup is acceptable, but it must happen behind the single-service contract

## 2. Product Intent

The product goal remains the same as the original desk-assistant design:

- docked iPhone first
- assistant-only home by default
- hold-to-talk as the primary V1 interaction
- one pinned Hermes session for continuity
- calm progress and completion feedback

What changes in this follow-on design is the runtime contract.

For V1, the setup and runtime must match the product story:

- the user points the phone at one Mac endpoint
- the Mac endpoint behaves as one assistant service
- a successful connection should be enough to make hold-to-talk work

The user should not have to know about internal bridge splits, relay splits, or a hidden local STT port.

## 3. Goals

- Make V1 voice work with only the required Mac assistant service(s) running
- Eliminate the required hidden dependency on `127.0.0.1:50060`
- Reduce iPhone setup to one canonical Mac base URL
- Retire the separate `8766` runtime as a required assistant service
- Keep pinned-session continuity as the core assistant model
- Preserve calm desk-mode UX and secondary chat/operator surfaces
- Ensure the same Mac service powers both the desk-assistant loop and operator/dashboard reads
- Make first-use warmup and failure states understandable through user-facing status and logs

## 4. Non-Goals for V1

- Wake word
- Always-on conversation mode
- Full HTTPS/TLS hardening beyond trusted local-network or Tailscale use
- Multi-device synchronization
- Automatic fallback to iPhone-native STT
- First-turn zero-latency guarantees
- Refactoring the entire Hermes backend beyond what is needed for the unified desk-assistant contract

## 5. Current-State Findings

### 5.1 What works today

- `8642` Hermes API can run on the Mac
- `8756` relay/gateway can run and serve dashboard routes to the phone
- `8766` desk bridge can run and expose session discovery/binding routes
- the iPhone can be configured to reach the Mac over Wi-Fi or Tailscale
- the iPhone desk UI can pin a session and show calm progress and completion states

### 5.2 What fails today

- `hold to talk` still fails after connection succeeds
- the failure surfaces as `Cannot connect to host 127.0.0.1:50060`
- this is a Mac-side failure, not an iPhone-side network failure

### 5.3 Root cause

The current `Mac Session Bridge` is not self-contained.

Even though the iPhone speaks to the bridge on `8766`, the bridge still uses `unified_speech_gateway_stt_runtime.py`, which defaults to a separate Argmax/OpenAI-compatible STT runtime on `127.0.0.1:50060`.

That means the current V1 path actually depends on four runtime layers:

1. Hermes API on `8642`
2. relay/gateway on `8756`
3. desk bridge on `8766`
4. separate local STT runtime on `50060`

This violates the intended V1 setup story.

### 5.4 Product mismatch

The iPhone app currently exposes a desk assistant, but the runtime still behaves like multiple partially-coupled prototypes:

- one URL/port for relay-backed reads
- one URL/port for bridge-backed session control and voice streaming
- one hidden localhost dependency for STT

This makes the product feel unstable even when individual pieces are working, and it also makes debugging much harder because there is no single authoritative runtime boundary.

## 6. Approaches Considered

### Approach A: Keep the current split and only make `50060` start automatically

This would preserve the existing relay + bridge + local STT topology and try to make it less visible by auto-managing the STT server.

Pros:

- smallest architectural delta from the current code
- fastest way to get the exact existing voice path unstuck

Cons:

- still leaves V1 as a multi-service system
- still leaves the iPhone setup and product contract more complex than it appears
- still makes debugging harder because voice failures happen one hop behind the service the phone talks to

This is not the recommended direction.

### Approach B: One phone-facing Mac service, modular internals, managed STT warmup, and no separate `8766` runtime

This merges the bridge surface into the relay/gateway surface from the iPhone's perspective while preserving internal modular boundaries on the Mac. The unified service owns the full desk-assistant contract and runs STT inside the same runtime instead of delegating to a required `50060` sidecar.

Pros:

- one canonical Mac base URL for the iPhone
- setup matches the product story
- removes the hidden STT sidecar dependency
- preserves clean internal separation on the Mac
- matches the desired long-term mental model of "one assistant service on the Mac"

Cons:

- moderate refactor across service boundaries
- requires iOS settings cleanup and endpoint migration
- requires stronger observability because more of the voice loop now hides behind one service boundary

This is the recommended direction.

### Approach C: Move V1 STT fully to the iPhone

This would simplify the Mac runtime by using iPhone-native speech recognition and only sending text into the pinned Mac session.

Pros:

- fewest Mac runtime dependencies
- easiest end-to-end reliability for a pure MVP

Cons:

- conflicts with the chosen product direction of Mac-owned voice intelligence
- weakens future continuity with wake word / continuous conversation ambitions
- reintroduces significant voice intelligence responsibility on the phone

This is a valid fallback if the Mac-owned voice path proves too unstable, but it is not the preferred V1 architecture.

## 7. Chosen Direction

V1 should adopt Approach B.

From the iPhone's perspective, Hermes should expose one unified Mac assistant service on the current `8756` surface. Internally, that service may still have several modules, but the phone should not need to know about them.

The current `8766` bridge routes should be absorbed into the unified service's assistant contract and the separate `8766` runtime should be retired for V1. Internal bridge logic may survive as importable modules, but not as a separately run assistant service.

The hidden required dependency on `50060` should be removed from the V1 contract by moving STT into the unified Mac service itself.

First-use warmup is acceptable for V1, but it must be surfaced clearly and recover cleanly.

## 8. Unified Runtime Architecture

### 8.1 External contract

The iPhone configures one `Mac base URL`.

That single service provides:

- `health`
- remote dashboard/session/memory/jobs reads
- pinned-session discovery
- pinned-session binding
- voice streaming for hold-to-talk
- compressed assistant state events

From the user's point of view, `8756` is the only assistant-service port that matters.

### 8.2 Internal modules

Inside the unified service, responsibilities should remain separated:

- `dashboard/read module`
  - summary, session search, session detail, memory, jobs
- `session-binding module`
  - discover sessions from `state.db`
  - persist the phone's pinned-session choice
- `voice turn module`
  - accept streamed audio from the phone
  - run STT in-process
  - emit `transcribing`, `thinking`, `completed`, `needs-attention`
- `Hermes session runner`
  - inject finalized text into the pinned Hermes session
  - subscribe to and compress Hermes activity

### 8.3 STT model

For V1, STT should no longer require a separate always-on local server on `50060` from the user's point of view.

The unified service should own the transcription step directly. That can still reuse existing provider abstractions and model code, but the iPhone-visible contract must be:

- no separate STT service to start
- no separate STT port to configure
- no raw localhost STT error shown to the user

If a local STT sidecar still exists internally during migration, the unified service must fully manage its bootstrap/warmup lifecycle.

### 8.4 Warmup behavior

First-use warmup is acceptable in V1.

That means:

- the first hold-to-talk on a fresh Mac may take longer while STT warms up
- the user should see an intentional assistant state such as `Preparing voice` or `Transcribing`
- the system should not look dead or crash-like during that window
- after warmup, subsequent turns should be materially faster and more predictable

## 9. V1 Turn Flow

The V1 hold-to-talk flow should be:

1. User presses and holds in `Desk Mode`
2. iPhone streams audio to the unified Mac service on `8756`
3. Unified service runs managed STT and may warm up the local runtime on first use
4. Final transcript is sent into the pinned Hermes session
5. Hermes work is compressed into assistant states
6. iPhone shows calm progress
7. Unified service returns final assistant summary and any speakable payload
8. iPhone shows the completion card and optional playback state

The service may still internally reuse session-runner logic from the current relay path, but that should be an internal implementation detail.

## 10. iPhone App Changes

### 10.1 Settings contract

The app should move to one canonical `Mac base URL` setting for normal users.

Current state:

- `relayBaseURL`
- `assistantBridgeBaseURL`

V1 direction:

- a single user-visible `Mac base URL`
- phone code derives desk, dashboard, and voice routes from that one setting
- any split URL override becomes debug-only, if it remains at all
- the normal product should no longer teach or depend on a second assistant-service port

### 10.2 Surface behavior

`Desk Mode`, `Operator Hub`, and chat/dashboard reads should all be downstream of the same Mac service contract.

That means:

- less setup confusion
- fewer stale-IP mismatches
- fewer cases where one part of the app works while another part fails

### 10.3 Error copy

The iPhone should stop surfacing low-level errors like:

- `Cannot connect to host 127.0.0.1:50060`

Instead, user-facing failures should be normalized into:

- `Voice transcription unavailable`
- `Pinned session unavailable`
- `Mac assistant unavailable`

Typed follow-up remains the primary recovery path if voice fails.

## 11. Failure Model

### 11.1 Service unavailable

If the unified service is unreachable:

- the phone should show that the Mac assistant is unavailable
- operator/debug surfaces can show more detail behind the secondary UI

### 11.2 STT failure

If in-service STT fails:

- the phone should surface a clean voice-specific error
- the current turn should stop cleanly
- typed follow-up should remain available

If the failure happens during first-use warmup:

- logs should make clear whether the service was bootstrapping, waiting for readiness, or failed to load the model/runtime
- the user should still see an assistant-readable voice failure state, not internal provider details

Automatic iPhone-native STT fallback is explicitly out of scope for V1.

### 11.3 Pinned session missing

If the pinned Hermes session no longer exists:

- the phone should remain calm and present
- the user should be directed to re-pin a session
- the assistant should not appear to be connected while silently doing nothing

## 12. Required V1 Fix Scope

To make the desk assistant truly MVP-ready, the following work is required.

### 12.1 Mac runtime fixes

- merge the bridge-facing routes into the relay/gateway-facing Mac service
- retire `8766` as a separately run assistant service
- move STT responsibility into that unified service
- remove the required `50060` sidecar dependency from the V1 contract
- keep internal session-binding and dashboard modules testable in isolation

### 12.2 iPhone runtime fixes

- converge on one canonical Mac base URL
- stop requiring two URLs/ports in the normal setup flow
- update desk, dashboard, and operator reads to derive from one service contract
- clean up error presentation

### 12.3 Observability fixes

- add enough logging to follow a voice turn across:
  - route hit
  - session binding
  - websocket start
  - STT bootstrap start/finish
  - transcription success/failure
  - Hermes session send/complete
- ensure the iPhone debug surfaces expose enough state to tell whether the failure is:
  - network/connectivity
  - session binding
  - STT warmup
  - transcription
  - Hermes run execution

### 12.4 Migration fixes

- preserve compatibility for existing stored configs long enough to migrate them
- automatically map or rewrite stale split settings into the new canonical Mac URL model when possible
- ensure wrong-IP errors degrade clearly

### 12.5 Verification fixes

- real-device end-to-end hold-to-talk test on the docked iPhone
- one canonical URL setup path validation
- pinned-session selection validation
- dashboard/operator validation from the same base URL
- stale session and wrong-IP recovery validation
- first-use warmup validation with explicit user-facing state and usable follow-up turns after warmup

## 13. Testing Strategy

### 13.1 Mac-side tests

- unit tests for unified session listing and session binding
- unit tests for voice-turn route handling
- regression test proving no user-visible required dependency on `50060` remains in the V1 path
- integration tests for pinned-session run execution and compressed event output

### 13.2 iPhone-side tests

- settings migration tests for single-base-URL behavior
- `DeskAssistantViewModel` tests covering cleaned-up error mapping
- `BridgeClient` / unified client tests for the new endpoint contract
- operator/dashboard tests proving one base URL powers all surfaces

### 13.3 Real-device validation

Minimum V1 sign-off should include a real phone run where:

- the app is configured with one Mac base URL
- the user pins a session
- hold-to-talk produces a transcript
- Hermes returns a real pinned-session reply
- operator/dashboard views still work without extra URL edits
- the first-turn warmup behavior is legible and the second turn is smoother

## 14. Rollout Notes

The safest rollout path is:

1. add unified assistant routes to the current `8756` service
2. update the iPhone to prefer the single-base-URL contract
3. move any remaining bridge-only logic behind importable modules rather than a live `8766` runtime
4. remove or demote the second URL/port assumptions from normal setup once the unified path is verified

The V1 user story should end as:

> Start Hermes on the Mac, point the phone at one Mac URL, pin a session, hold to talk.

If that story still requires understanding extra ports, bridges, or localhost STT servers, the design has not yet been realized.
