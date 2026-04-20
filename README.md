# hermes-assistant

Standalone repository for the Hermes Assistant surfaces and supporting local gateway stack.

This is now the **assistant-focused tracking repo** for:

- the Hermes iOS app
- the mobile relay / assistant gateway surface
- the Unified Speech Gateway
- assistant-specific Python tests
- the live findings tracker and assistant docs

## Included
- `apps/hermes-assistant-ios/` — iOS app source, tests, and docs
- `scripts/` — assistant/mobile relay + unified speech gateway scripts
- `tests/scripts/` — Python regression coverage for the assistant gateway stack
- `reviews/ios-app-live-findings.md` — active iOS/live findings tracker

## Recommended working model

Use this repo as the place to:

- track assistant-specific code changes
- open assistant-focused commits/PRs
- maintain the iOS/live findings board
- evolve the local speech gateway stack

Keep using the sibling Hermes monorepo for:

- shared runtime infrastructure
- core gateway engine changes
- general Hermes platform work outside the assistant slice

## Source of truth copied from
- `~/.hermes/hermes-agent`

This repo is intended to track assistant-focused work separately from the broader Hermes monorepo.

## Runtime wiring

This repository now owns the assistant-focused sources, tests, docs, and scripts.

Some server/runtime modules still live in the sibling Hermes monorepo checkout:

- `~/.hermes/hermes-agent/gateway`
- `~/.hermes/hermes-agent/tools`
- `~/.hermes/hermes-agent/hermes_state.py`
- `~/.hermes/hermes-agent/hermes_constants.py`

The migrated assistant scripts automatically add that sibling checkout to `sys.path`
when it exists, so local development continues to work without copying the entire monorepo.

In short:

- **track assistant changes here**
- **reuse shared Hermes runtime modules from the sibling `hermes-agent` repo**

## Quick start

### iOS app

```bash
cd ~/.hermes/hermes-assistant/apps/hermes-assistant-ios
open HermesAssistant.xcodeproj
```

### Python relay / gateway tests

```bash
cd ~/.hermes/hermes-assistant
python3 -m pytest tests/scripts -q
```

### Local speech gateway dev server

```bash
cd ~/.hermes/hermes-assistant
PYTHONPATH=. python3 scripts/apple_shortcut_relay.py
```

## Notes

- The copied Xcode build artifacts, `xcuserdata`, `node_modules`, and `__pycache__` content were intentionally cleaned out or ignored here.
- The original sources still remain in `~/.hermes/hermes-agent` for safety; this repo is the assistant-tracking copy, not a destructive move.
