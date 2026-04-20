# Unified Speech Gateway / Argmax current setup

Status: current implementation reference
Last verified: 2026-04-19

This document describes the current local voice stack used by the Hermes Unified Speech Gateway.
It covers:

- the live architecture
- how Argmax STT is bootstrapped on macOS
- how to run the gateway with auth disabled for local testing
- current limitations in the STT/TTS path
- how to run the end-to-end checker

## 1. What runs today

The current voice entrypoint is the Hermes relay process:

- `scripts/apple_shortcut_relay.py`

That process now registers the unified speech routes from:

- `scripts/unified_speech_gateway.py`

The relay still serves the older Hermes routes for compatibility:

- `/gateway/mobile/runs`
- `/gateway/mobile/runs/{run_id}/events`
- `/shortcut`
- `/shortcut/status`

The unified speech gateway itself uses the WebSocket voice protocol at:

- `/speech/session/ws`

Default local port:

- `8756`

Default local STT port:

- `50060`

### Current flow

```mermaid
flowchart LR
  Client[Voice client / headset client] --> Relay[scripts/apple_shortcut_relay.py]
  Relay --> Speech[scripts/unified_speech_gateway.py]
  Speech --> STT[Argmax OSS local STT server]
  Speech --> TTS[Argmax CLI local TTS runtime]
  Relay --> Core[Hermes core /v1/responses]
```

### Route summary

| Route | Purpose |
| --- | --- |
| `GET /health` | Relay health plus nested speech-gateway status |
| `GET /ready` | Unified speech-gateway readiness payload |
| `GET /models` | Current model labels and states |
| `GET /config` | Current speech config snapshot |
| `POST /config` | Update mutable speech config fields |
| `POST /warmup` | Warm the gateway |
| `GET /debug/session/{voice_session_id}` | Session debug snapshot |
| `GET /speech/session/ws` | WebSocket session protocol |

## 2. Session lifecycle

The current WebSocket contract is intentionally small:

1. `session.start`
2. `audio.chunk`
3. `vad.state` and `transcript.partial`
4. `transcript.final_fast`
5. `transcript.final_refined`
6. `turn.ready`
7. `tts.request`
8. `tts.start` / `tts.chunk` / `tts.end`
9. `session.stop`

This is enough to exercise the UI and the gateway plumbing today. The local Mac path now supports real Argmax-backed STT and Argmax-CLI-backed TTS, while still keeping explicit skeleton/placeholder fallback modes for degraded runs.

## 3. Argmax STT bootstrap on macOS

The local STT bootstrapper is:

- `scripts/bootstrap_argmax_local_stt_macos.sh`

It is macOS-only. The script:

1. clones or updates the Argmax OSS checkout
2. runs `make setup`
3. optionally downloads the selected model
4. builds local server support
5. starts `argmax-cli serve` on `http://<host>:<port>/v1`

The default provider settings point Hermes at the local Argmax OpenAI-compatible endpoint:

- `HERMES_SPEECH_STT_PROVIDER=argmax_oss`
- `HERMES_SPEECH_STT_ENABLED=1`
- `HERMES_SPEECH_STT_BASE_URL=http://127.0.0.1:50060/v1`
- `HERMES_SPEECH_STT_TRANSCRIPTIONS_PATH=/audio/transcriptions`
- `HERMES_SPEECH_STT_FAST_MODEL=tiny`
- `HERMES_SPEECH_STT_REFINED_MODEL=tiny`
- `HERMES_SPEECH_STT_API_KEY=local`
- `HERMES_SPEECH_STT_BOOTSTRAP_SCRIPT=scripts/bootstrap_argmax_local_stt_macos.sh`

### Verified command

```bash
bash scripts/bootstrap_argmax_local_stt_macos.sh --print-env
```

That command prints the exact Hermes STT exports above without changing the machine.

## 4. Auth-disabled local testing

For local development, the relay can run with auth disabled:

- `APPLE_RELAY_REQUIRE_AUTH=false`
- `APPLE_RELAY_KEY=` (empty)

The most reliable local test path uses the Hermes virtualenv Python, because the relay imports the repo's Python dependencies.

### Verified local start command

```bash
cd ~/.hermes/hermes-assistant
PYTHONPATH=. \
APPLE_RELAY_HOST=127.0.0.1 \
APPLE_RELAY_PORT=8765 \
APPLE_RELAY_REQUIRE_AUTH=false \
APPLE_RELAY_KEY= \
HERMES_SPEECH_STT_PROVIDER=skeleton \
HERMES_SPEECH_STT_ENABLED=0 \
HERMES_SPEECH_TTS_PROVIDER=placeholder \
HERMES_SPEECH_TTS_ENABLED=0 \
./venv/bin/python scripts/apple_shortcut_relay.py
```

Use a free port if `8756` is already in use. The example above uses `8765` so it can run alongside an existing relay.

With this configuration:

- `GET /health` reports the relay as healthy
- `speech_gateway.ready` is `true`
- `stt_runtime_status` is `disabled`
- `tts_runtime_status` is `disabled`

## 5. Current limitations

### STT is real when Argmax is enabled, skeleton only when degraded

If the STT runtime is disabled or unreachable, the gateway falls back to skeleton transcripts.
The emitted text is intentionally explicit:

- `Skeleton transcript from N buffered audio chunks.`
- `Skeleton transcript pending STT integration from N audio chunks.`

When Argmax STT is reachable and enabled, the gateway now emits real transcript text. Recent local validation produced:

- `And so my fellow Americans!`

from the JFK sample via the live websocket path.

### TTS is real when Argmax CLI is enabled, placeholder only when degraded

If the Argmax CLI runtime is disabled, unavailable, or fails, the gateway falls back to generated placeholder audio.
That means the current TTS transport emits:

- `tts.start`
- `tts.chunk`
- `tts.end`

with `placeholder: true`, but only in fallback mode. When the local Argmax CLI runtime is enabled, the gateway emits real WAV payloads with `placeholder: false`.

### The stack is still pre-production despite real local speech

The current implementation is good for:

- protocol validation
- UI wiring
- auth-disabled local runs
- local provider bootstrap
- end-to-end plumbing checks

It is still not a production-grade streaming STT/VAD/TTS stack. The remaining risk is mostly on the iPhone/runtime integration side:

- gateway-primary playback behavior on the device
- reconnect/degraded-mode polish
- live session tuning and real-user latency

## 6. E2E checker

Use the checker from the Hermes virtualenv:

```bash
./venv/bin/python scripts/check_unified_speech_gateway_e2e.py <mono-16bit-wav> [base_url] [max_chunks]
```

The checker expects:

- a mono WAV file
- 16-bit PCM audio
- a running unified speech gateway

The default `base_url` is:

- `http://127.0.0.1:8756`

The default `max_chunks` is:

- `120`

### What the checker does

1. calls `GET /health`
2. opens `ws://<base_url>/speech/session/ws`
3. sends `session.start`
4. streams `audio.chunk` frames from the WAV file
5. waits for `turn.ready`
6. sends `tts.request`
7. reads the `tts.start` / `tts.chunk` / `tts.end` events
8. sends `session.stop`

### Verified example

```bash
./venv/bin/python scripts/check_unified_speech_gateway_e2e.py ~/.hermes/argmax-oss-swift/Tests/WhisperKitTests/Resources/jfk.wav http://127.0.0.1:8756 120
```

That exact command shape now verifies the full local loop on the default relay port with:

- real Argmax STT transcript output
- real Argmax CLI TTS WAV output
- clean `session.stop`

## 7. Practical notes

- If you want Argmax STT, run the STT bootstrap first and point `HERMES_SPEECH_STT_BASE_URL` at the local `/v1` endpoint.
- For an Argmax-backed local run, set `HERMES_SPEECH_STT_PROVIDER=argmax_oss`, `HERMES_SPEECH_STT_ENABLED=1`, and `HERMES_SPEECH_STT_BASE_URL=http://127.0.0.1:50060/v1` before starting the relay.
- If you want a pure wiring test, keep STT on skeleton fallback and TTS on placeholder fallback.
- If you want to inspect live state, use `GET /ready` and `GET /debug/session/{voice_session_id}`.
- The relay can coexist with the older Hermes mobile-gateway and Shortcut routes, but the voice protocol is the `/speech/session/ws` path.
