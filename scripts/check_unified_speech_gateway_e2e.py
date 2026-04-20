#!/usr/bin/env python3
from __future__ import annotations

import asyncio
import base64
import json
import sys
import wave
from pathlib import Path

import aiohttp


def wav_chunks(path: Path, frames_per_chunk: int = 320, max_chunks: int | None = None):
    with wave.open(str(path), "rb") as wav_file:
        sample_rate = wav_file.getframerate()
        channels = wav_file.getnchannels()
        sample_width = wav_file.getsampwidth()
        if channels != 1 or sample_width != 2:
            raise ValueError(f"Expected mono 16-bit WAV, got channels={channels} sample_width={sample_width}")
        sequence = 0
        while True:
            frames = wav_file.readframes(frames_per_chunk)
            if not frames:
                break
            sequence += 1
            if max_chunks is not None and sequence > max_chunks:
                break
            yield sequence, sample_rate, frames


def envelope(message_type: str, payload: dict, *, voice_session_id: str | None = None, turn_id: str | None = None):
    body = {
        "type": message_type,
        "timestamp_ms": 0,
        "payload": payload,
    }
    if voice_session_id:
        body["voice_session_id"] = voice_session_id
    if turn_id:
        body["turn_id"] = turn_id
    return body


async def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: check_unified_speech_gateway_e2e.py <mono-16bit-wav> [base_url] [max_chunks]", file=sys.stderr)
        return 2

    wav_path = Path(sys.argv[1]).expanduser()
    base_url = sys.argv[2] if len(sys.argv) > 2 else "http://127.0.0.1:8756"
    max_chunks = int(sys.argv[3]) if len(sys.argv) > 3 else 120
    if not wav_path.exists():
        print(f"Missing WAV file: {wav_path}", file=sys.stderr)
        return 2

    async with aiohttp.ClientSession() as session:
        async with session.get(f"{base_url}/health") as response:
            health = await response.json()
        print(json.dumps({"health": health}, indent=2))

        ws_url = base_url.replace("http://", "ws://").replace("https://", "wss://") + "/speech/session/ws"
        async with session.ws_connect(ws_url) as ws:
            await ws.send_json(
                envelope(
                    "session.start",
                    {
                        "conversation_id": "ios-app-hermes",
                        "device_id": "e2e-checker",
                        "app_version": "dev",
                        "requested_modes": {
                            "continuous_session": True,
                            "hold_to_talk_enabled": True,
                            "debug_vad": True,
                        },
                        "audio": {
                            "codec": "pcm16",
                            "sample_rate_hz": 16000,
                            "channels": 1,
                            "frame_ms": 20,
                        },
                    },
                )
            )

            started = await ws.receive_json(timeout=5)
            status = await ws.receive_json(timeout=5)
            voice_session_id = started.get("voice_session_id") or started["payload"]["voice_session_id"]
            print(json.dumps({"session_started": started, "initial_status": status}, indent=2))

            last_turn_ready = None
            sent_chunks = 0
            for seq, sample_rate_hz, chunk_bytes in wav_chunks(wav_path, max_chunks=max_chunks):
                await ws.send_json(
                    envelope(
                        "audio.chunk",
                        {
                            "seq": seq,
                            "codec": "pcm16",
                            "sample_rate_hz": sample_rate_hz,
                            "audio_b64": base64.b64encode(chunk_bytes).decode("ascii"),
                        },
                        voice_session_id=voice_session_id,
                    )
                )
                sent_chunks += 1
            print(json.dumps({"sent_chunks": sent_chunks}, indent=2))

            await ws.send_json(
                envelope(
                    "audio.chunk",
                    {
                        "seq": 999999,
                        "codec": "pcm16",
                        "sample_rate_hz": 16000,
                        "audio_b64": "",
                    },
                    voice_session_id=voice_session_id,
                )
            )

            for _ in range(400):
                event = await ws.receive_json(timeout=10)
                print(json.dumps({"post_audio_event": event}, indent=2))
                if event["type"] == "turn.ready":
                    last_turn_ready = event
                    break

            if last_turn_ready is None:
                print("No turn.ready received", file=sys.stderr)
                return 1

            turn_id = last_turn_ready["payload"]["turn_id"]
            await ws.send_json(
                envelope(
                    "tts.request",
                    {
                        "turn_id": turn_id,
                        "text": "hello from hermes",
                        "voice_profile": "default",
                    },
                    voice_session_id=voice_session_id,
                    turn_id=turn_id,
                )
            )

            tts_events = []
            saw_tts_start = False
            saw_tts_end = False
            for _ in range(24):
                event = await ws.receive_json(timeout=30)
                tts_events.append(event)
                if event["type"] == "tts.start":
                    saw_tts_start = True
                elif event["type"] == "tts.end":
                    saw_tts_end = True
                    break
            print(json.dumps({"tts_events": tts_events}, indent=2))

            if not saw_tts_start or not saw_tts_end:
                print("Did not observe a complete TTS event sequence", file=sys.stderr)
                return 1

            await ws.send_json(envelope("session.stop", {"reason": "e2e_complete"}, voice_session_id=voice_session_id))
            stopped = await ws.receive_json(timeout=5)
            print(json.dumps({"stopped": stopped}, indent=2))

    return 0


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main()))
