#!/usr/bin/env python3
"""Smoke-check the Hermes Apple access layer end to end.

Checks:
1. Hermes API local health
2. Apple relay local health
3. Apple relay LAN/Tailscale reachability
4. Suggested iPhone relay URLs
"""

from __future__ import annotations

import json
import urllib.request
from typing import Iterable

URLS = [
    ("Hermes API (localhost)", "http://127.0.0.1:8642/health"),
    ("Apple relay (localhost)", "http://127.0.0.1:8756/health"),
    ("Apple relay (Wi-Fi)", "http://10.0.0.15:8756/health"),
    ("Apple relay (Tailscale)", "http://100.84.18.99:8756/health"),
]


def fetch(name: str, url: str) -> dict:
    try:
        with urllib.request.urlopen(url, timeout=5) as response:
            body = response.read().decode()
            return {
                "name": name,
                "url": url,
                "ok": True,
                "status": response.status,
                "body": json.loads(body),
            }
    except Exception as exc:
        return {
            "name": name,
            "url": url,
            "ok": False,
            "error": str(exc),
        }


def main() -> None:
    results = [fetch(name, url) for name, url in URLS]
    print(json.dumps({
        "results": results,
        "suggested_iphone_urls": [
            "http://100.84.18.99:8756",
            "http://10.0.0.15:8756",
        ],
    }, indent=2))


if __name__ == "__main__":
    main()
