# Hermes iPhone App Major Features Roadmap

Status: updated after the mobile-gateway migration
Note: historical filename retained, but the roadmap below assumes the current streaming mobile-gateway architecture

## 1. Current baseline

Already implemented:

- assistant-first home screen
- semantic assistant presence states
- local session persistence on the phone
- streaming chat via mobile runs and SSE
- remote sessions, memory, and jobs browsing
- native speech recognition and WhisperKit input options
- text-to-speech reply playback
- connection-setting migration from older saved Hermes URLs

The app is no longer in the "prove the shell works" phase.
It is in the "make the product feel coherent and excellent" phase.

## 2. Product direction

The app should evolve into:

- a strong app-first Hermes companion
- voice-forward by default
- continuity-rich across local and remote history
- operationally useful without feeling like a generic admin panel

## 3. Product principles

### App-first

The iPhone app owns its own local conversation continuity and should feel complete even though it is backed by shared Hermes state.

### One gateway, many surfaces

Chat, dashboard, memory, jobs, and future actions should hang off the same mobile gateway base URL wherever possible.

### Voice is a primary mode

Voice should feel natural, interruptible, and trustworthy rather than bolted onto a text-first client.

### Streaming should feel understandable

The user should understand what Hermes is doing while a run is underway, not just after it completes.

### Operator power stays secondary to presence

Dashboard/operator surfaces matter, but they should support the assistant shell rather than replace it.

## 4. Major roadmap phases

### Phase 1: streaming run UX polish

Goal: make the main run lifecycle feel polished and legible.

Add:

- stronger handling of `status`, `commentary`, and `tool.started` events in the UI
- a cleaner distinction between live-streaming, background-pending, and completed states
- better surfaced failure recovery when a streamed run partially produced text before failing
- optional compact provenance cues for tool use or notable run state changes

Acceptance:

- long or tool-heavy requests feel alive and understandable from start to finish

### Phase 2: stronger session continuity

Goal: make local and remote session continuity work together more gracefully.

Add:

- better resume flows from remote transcript into new local work
- clearer mapping between local conversation names and remote context
- stronger session metadata surfaces
- export/share flows for transcripts

Acceptance:

- previous work is easy to find, understand, and build on from the phone

### Phase 3: voice UX v2

Goal: make voice interaction feel truly first-class.

Add:

- richer listening and processing feedback
- optional hold-to-talk or press-and-hold exploration
- better surfaced Whisper failure states
- stronger "edit before send" affordances
- smoother interplay between speaking and listening transitions

Acceptance:

- the app feels comfortable to use mostly by voice, not just capable of it

### Phase 4: assistant awareness on the home screen

Goal: enrich the home screen with more useful ambient Hermes context without making it dashboard-heavy.

Add:

- better context-chip semantics
- compact awareness cards for jobs, recent work, or memory
- more helpful suggested prompts based on available remote state
- stronger idle-state usefulness

Acceptance:

- opening the app tells the user something meaningful even before they ask a question

### Phase 5: operator surfaces

Goal: expand the current dashboard into a stronger mobile operator toolkit.

Potential additions:

- richer job inspection
- memory segmentation and search improvements
- runtime and config diagnostics
- safe control actions once the gateway exposes them clearly

Acceptance:

- a serious Hermes user can do meaningful review and lightweight operations from the phone

### Phase 6: background continuity and notifications

Goal: make long-running work feel durable and mobile-native.

Potential additions:

- better durable run resumption semantics
- notifications or follow-up cues when work completes
- more explicit recovery after gateway restarts or connection drops
- clearer treatment of compatibility/background paths

Acceptance:

- users trust the app with longer jobs instead of treating it only as a foreground chat client

### Phase 7: Apple-native integrations

Goal: extend the companion beyond the foreground app.

Potential additions:

- App Intents
- Siri entry points
- Apple Watch quick interactions
- Shortcut flows aligned with the same mobile-gateway worldview where possible

Acceptance:

- invoking Hermes from elsewhere in the Apple ecosystem feels like the same product, not a separate integration

## 5. Immediate next implementation target

Recommended next build target:

1. improve streamed-run UX and live-status clarity
2. improve session continuity between remote history and local follow-up work
3. polish jobs/memory operator surfaces

Reason:

- the current foundation is already broad
- the biggest remaining gaps are clarity, continuity, and product feel

## 6. Guardrails

- Do not regress to a dashboard-first identity.
- Keep using the mobile gateway as the main integration surface unless there is a strong reason not to.
- Treat legacy `/shortcut` behavior as compatibility, not as the main design center for the iPhone product.
- Prefer improvements that make the app feel calmer, clearer, and more trustworthy over simply adding more surface area.
