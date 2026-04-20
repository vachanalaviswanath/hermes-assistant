# Hermes iOS Dashboard Roadmap v2

Status: updated after the mobile-gateway migration
Note: historical filename retained, but the contents below reflect the current architecture rather than the earlier `/shortcut`-first phase

## 1. Current baseline

What is already implemented:

- assistant-first home screen
- local phone session browser
- remote Hermes dashboard summary
- remote Hermes sessions list plus transcript detail
- remote memory browser
- remote jobs browser
- voice input and speech playback
- streaming chat through `/gateway/mobile/runs`
- settings migration from old `:8642` or endpoint-specific URLs to the current `:8756` mobile gateway base URL

This means the dashboard roadmap no longer needs to focus on "connect the app to Hermes state at all."
That bridge already exists.

## 2. Product goal

Turn the current dashboard sheet into a stronger mobile operator surface without losing the assistant-first home screen.

The dashboard should become the place where a power user can:

- inspect recent Hermes work
- understand what is active right now
- search and resume remote context
- inspect memory and jobs
- move from passive browsing toward lightweight control surfaces

## 3. Current architectural stance

The app should continue to stay:

- app-first
- mobile-gateway-backed
- read-heavy for operator surfaces unless there is a clear safe control path

The dashboard should read from the same gateway that powers chat, not grow a second parallel backend contract.

## 4. Next roadmap phases

### Phase 1: richer run visibility

Goal: make live and recent run state easier to understand from the phone.

Add:

- clearer live run lifecycle summaries derived from streaming events
- recent run provenance such as tool activity or last status
- better surfaced `session_key` / remote session continuity cues
- a stronger "what is Hermes doing right now?" card

Acceptance:

- a user can tell whether Hermes is idle, actively streaming, background-pending, or recently completed work
- the dashboard feels connected to live agent activity, not just archived sessions

### Phase 2: stronger session browser

Goal: improve search, browsing, and reuse of both local and remote sessions.

Add:

- sort and filter controls beyond source and text query
- richer session metadata surfaces
- export/share affordances
- local rename/archive concepts if worth adding
- better transitions from remote session detail back into fresh local follow-up work

Acceptance:

- remote history becomes a practical working memory surface, not only a read-only transcript list

### Phase 3: operator cards on the home screen

Goal: bring selective dashboard context into the main assistant shell without turning the home screen into a control panel.

Add:

- compact cards for active jobs, recent remote sessions, or notable memory/user state
- a stronger notion of "ambient awareness" in the assistant shell
- one-tap jump points into relevant detail screens

Acceptance:

- the home screen communicates meaningful Hermes context before the user opens the dashboard sheet

### Phase 4: jobs and memory deepening

Goal: make the current jobs and memory browsers more useful.

Add:

- better formatting and grouping in jobs
- richer job history context if exposed safely
- memory sections that distinguish working memory vs user profile more clearly
- optional memory filtering by type, freshness, or source if the backend makes it available

Acceptance:

- jobs and memory feel intentionally designed for mobile review instead of raw payload rendering

### Phase 5: controlled operator actions

Goal: move from pure read surfaces toward safe mobile actions.

Possible additions:

- manual job trigger if a clean gateway contract exists
- acknowledge/retry flows for failed jobs
- light session actions such as pin/export/share
- safe refresh or re-run helpers

Guardrail:

- do not add write/control actions unless the gateway contract is explicit, observable, and testable

### Phase 6: diagnostics and runtime introspection

Goal: help users understand whether the gateway and Hermes runtime are healthy from the phone.

Add:

- more explicit runtime diagnostics than a simple health ping
- surfaced auth/config mismatch states
- model/provider/runtime metadata if available through the gateway
- better explanations when one dashboard section fails while others succeed

Acceptance:

- setup and runtime problems are understandable from the app without jumping to the Mac immediately

## 5. Immediate next targets

Recommended next slice:

1. live run visibility improvements in the dashboard
2. better recent-session metadata and transitions
3. better jobs browser formatting

Reason:

- the mobile-gateway foundation is already in place
- the biggest remaining gap is observability and workflow quality, not connectivity

## 6. Guardrails

- Keep the assistant home screen assistant-first.
- Avoid turning the dashboard into a dense admin console.
- Reuse the existing gateway routes unless a missing capability clearly justifies a new one.
- Prefer observable read paths before adding control paths.
- If a new dashboard feature depends on streaming run state, use the existing mobile gateway event model instead of inventing a second live-status mechanism.
