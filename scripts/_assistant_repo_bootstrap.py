from __future__ import annotations

import sys
from pathlib import Path


def ensure_sibling_hermes_agent_on_path() -> Path | None:
    """Allow the tracking repo scripts to reuse runtime modules from the sibling hermes-agent checkout.

    The new hermes-assistant repo intentionally tracks assistant-focused surfaces only.
    Some gateway/runtime modules still live in the broader hermes-agent repo, so this helper
    adds that sibling checkout to ``sys.path`` when present.
    """

    repo_root = Path(__file__).resolve().parents[1]
    candidate = repo_root.parent / "hermes-agent"
    if not candidate.exists():
        return None
    candidate_str = str(candidate)
    if candidate_str not in sys.path:
        sys.path.append(candidate_str)
    return candidate
