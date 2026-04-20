#!/usr/bin/env python3
from __future__ import annotations

import argparse
import asyncio
import json
import math
import struct

from scripts.unified_speech_gateway_stt_runtime import (
    STTProviderError,
    build_stt_provider_config,
    transcribe_audio_turn,
)


def build_pcm_sine_wave(*, duration_ms: int, sample_rate_hz: int, frequency_hz: float = 440.0) -> bytes:
    total_samples = max(1, int(sample_rate_hz * duration_ms / 1000))
    amplitude = 8000
    pcm = bytearray()
    for index in range(total_samples):
        phase = (2.0 * math.pi * frequency_hz * index) / sample_rate_hz
        pcm.extend(struct.pack("<h", int(amplitude * math.sin(phase))))
    return bytes(pcm)


async def main() -> int:
    parser = argparse.ArgumentParser(description="Smoke-check the configured Unified Speech Gateway STT runtime.")
    parser.add_argument("--textless", action="store_true", help="Send a synthetic sine wave instead of spoken audio.")
    parser.add_argument("--duration-ms", type=int, default=600, help="Duration of synthetic audio.")
    parser.add_argument("--sample-rate-hz", type=int, default=16000, help="Sample rate for synthetic PCM16LE.")
    parser.add_argument("--model", default="tiny", help="Model name sent to the STT runtime.")
    args = parser.parse_args()

    provider_config = build_stt_provider_config({})
    if not provider_config.remote_enabled:
        print(json.dumps({"status": "skipped", "reason": "stt runtime disabled", "config": provider_config.public_payload()}, indent=2))
        return 0

    pcm16_audio_bytes = build_pcm_sine_wave(
        duration_ms=args.duration_ms,
        sample_rate_hz=args.sample_rate_hz,
    )

    try:
        result = await transcribe_audio_turn(
            provider_config,
            pcm16_audio_bytes,
            sample_rate_hz=args.sample_rate_hz,
            channels=1,
            model=args.model,
        )
    except STTProviderError as exc:
        print(
            json.dumps(
                {
                    "status": "failed",
                    "provider": provider_config.provider,
                    "transcriptions_url": provider_config.transcriptions_url,
                    "error": str(exc),
                },
                indent=2,
            )
        )
        return 1

    print(
        json.dumps(
            {
                "status": "ok",
                "provider": result.provider,
                "model": result.model,
                "latency_ms": result.latency_ms,
                "text": result.text,
                "transcriptions_url": provider_config.transcriptions_url,
            },
            indent=2,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main()))
