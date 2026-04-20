import base64

import pytest

from scripts import unified_speech_gateway_stt_helpers as helpers


def _b64(raw: bytes) -> str:
    return base64.b64encode(raw).decode("ascii")


class TestSpeechTurnBuffer:
    def test_observe_audio_chunk_tracks_counts_and_partial_echo(self):
        buffer = helpers.SpeechTurnBuffer(frame_ms=20)

        first = buffer.observe_audio_chunk(_b64(b"aa"), seq=1)
        second = buffer.observe_audio_chunk(_b64(b"bb"), seq="2")

        assert first.vad_payload == {
            "state": "speech",
            "speech_ms": 20,
            "silence_ms": 0,
        }
        assert first.partial_transcript_payload is None
        assert second.vad_payload == {
            "state": "speech",
            "speech_ms": 40,
            "silence_ms": 0,
        }
        assert second.partial_transcript_payload == {
            "text": "Buffered 2 audio chunks…",
            "audio_chunk_count": 2,
        }
        assert second.should_commit_turn is False
        assert second.last_client_seq == 2
        assert buffer.audio_chunk_count == 2
        assert buffer.buffered_audio_chunk_count == 2
        assert len(buffer.buffered_chunks) == 2

    def test_silence_after_buffered_audio_requests_commit(self):
        buffer = helpers.SpeechTurnBuffer(frame_ms=20)
        buffer.observe_audio_chunk(_b64(b"speech"), seq=10)

        silence = buffer.observe_audio_chunk("", seq=11)

        assert silence.vad_payload == {
            "state": "silence",
            "speech_ms": 40,
            "silence_ms": 20,
        }
        assert silence.should_commit_turn is True
        assert silence.partial_transcript_payload is None
        assert buffer.buffered_audio_chunk_count == 1
        assert buffer.last_client_seq == 11

    def test_commit_buffered_turn_matches_current_gateway_contract_and_clears_buffer(self):
        buffer = helpers.SpeechTurnBuffer(frame_ms=20)
        chunk_a = _b64(b"ab")
        chunk_b = _b64(b"cd")
        buffer.observe_audio_chunk(chunk_a, seq=1)
        buffer.observe_audio_chunk(chunk_b, seq=2)

        result = buffer.commit_buffered_turn(
            started_at_ms=1_000,
            commit_ms=1_240,
            stt_fast_model="stt-fast-v1",
            stt_refined_model="stt-refined-v1",
            turn_id="turn_fixed",
        )

        assert result.turn_id == "turn_fixed"
        assert result.transcript_text == "Skeleton transcript from 2 buffered audio chunks."
        assert result.final_fast_payload == {
            "turn_id": "turn_fixed",
            "text": "Skeleton transcript from 2 buffered audio chunks.",
            "latency_ms": 0,
            "audio_chunk_count": 2,
        }
        assert result.final_refined_payload == {
            "turn_id": "turn_fixed",
            "text": "Skeleton transcript from 2 buffered audio chunks.",
            "latency_ms": 0,
            "stt_fast_model": "stt-fast-v1",
            "stt_refined_model": "stt-refined-v1",
            "audio_chunk_count": 2,
        }
        assert result.turn_ready_payload == {
            "turn_id": "turn_fixed",
            "final_text": "Skeleton transcript from 2 buffered audio chunks.",
            "audio_chunk_count": 2,
            "audio_bytes_base64": len(chunk_a) + len(chunk_b),
            "audio_duration_ms": 40,
            "vad_timing": {
                "speech_started_ms": 1_200,
                "speech_ended_ms": 1_240,
                "commit_ms": 1_240,
            },
        }
        assert result.committed_audio_chunk_count == 2
        assert result.committed_audio_bytes_base64 == len(chunk_a) + len(chunk_b)
        assert result.committed_audio_duration_ms == 40
        assert result.decoded_audio_bytes == b"abcd"
        assert buffer.buffered_audio_chunk_count == 0
        assert buffer.buffered_audio_bytes_base64 == 0
        assert buffer.buffered_chunks == ()
        assert buffer.last_committed_audio_chunk_count == 2
        assert buffer.last_committed_audio_bytes_base64 == len(chunk_a) + len(chunk_b)

    def test_commit_buffered_turn_accepts_real_transcript_override(self):
        buffer = helpers.SpeechTurnBuffer(frame_ms=20)
        buffer.observe_audio_chunk(_b64(b"audio"), seq=1)

        result = buffer.commit_buffered_turn(
            started_at_ms=5_000,
            commit_ms=5_080,
            stt_fast_model="fast-model",
            stt_refined_model="refined-model",
            transcript_text="Checking the repo now.",
            turn_id="turn_real_stt",
        )

        assert result.transcript_text == "Checking the repo now."
        assert result.final_fast_payload["text"] == "Checking the repo now."
        assert result.final_refined_payload["text"] == "Checking the repo now."
        assert result.turn_ready_payload["final_text"] == "Checking the repo now."

    def test_commit_buffered_turn_requires_buffered_audio_for_gateway_contract(self):
        buffer = helpers.SpeechTurnBuffer(frame_ms=20)

        with pytest.raises(ValueError, match="no buffered audio chunks"):
            buffer.commit_buffered_turn(
                started_at_ms=5_000,
                commit_ms=5_080,
                stt_fast_model="fast-model",
                stt_refined_model="refined-model",
            )


class TestTranscriptHelpers:
    def test_skeleton_transcript_text_matches_existing_fallbacks(self):
        assert helpers.skeleton_transcript_text(3, 5) == "Skeleton transcript from 3 buffered audio chunks."
        assert helpers.skeleton_transcript_text(0, 5) == "Skeleton transcript pending STT integration from 5 audio chunks."
        assert helpers.skeleton_transcript_text(0, 0) == "No audio buffered yet."

    def test_build_debug_transcript_bundle_supports_partial_and_final_contracts(self):
        partial = helpers.build_debug_transcript_bundle(
            "Interim text",
            started_at_ms=1_000,
            commit_ms=1_050,
            stt_fast_model="fast-model",
            stt_refined_model="refined-model",
            turn_id="turn_partial",
            is_final=False,
        )
        assert partial.turn_id == "turn_partial"
        assert partial.partial_payload == {
            "turn_id": "turn_partial",
            "text": "Interim text",
            "latency_ms": 0,
            "debug_injected": True,
        }
        assert partial.final_fast_payload is None
        assert partial.turn_ready_payload is None

        final = helpers.build_debug_transcript_bundle(
            "Injected from iOS harness",
            started_at_ms=2_000,
            commit_ms=2_080,
            stt_fast_model="fast-model",
            stt_refined_model="refined-model",
            turn_id="turn_final",
            is_final=True,
        )
        assert final.turn_id == "turn_final"
        assert final.final_fast_payload == {
            "turn_id": "turn_final",
            "text": "Injected from iOS harness",
            "latency_ms": 0,
            "debug_injected": True,
        }
        assert final.final_refined_payload == {
            "turn_id": "turn_final",
            "text": "Injected from iOS harness",
            "latency_ms": 0,
            "debug_injected": True,
            "stt_fast_model": "fast-model",
            "stt_refined_model": "refined-model",
        }
        assert final.turn_ready_payload == {
            "turn_id": "turn_final",
            "final_text": "Injected from iOS harness",
            "debug_injected": True,
            "vad_timing": {
                "speech_started_ms": 2_000,
                "speech_ended_ms": 2_080,
                "commit_ms": 2_080,
            },
        }

    def test_build_debug_transcript_bundle_requires_non_empty_text(self):
        with pytest.raises(ValueError, match="requires non-empty payload.text"):
            helpers.build_debug_transcript_bundle(
                "   ",
                started_at_ms=2_000,
                commit_ms=2_080,
                stt_fast_model="fast-model",
                stt_refined_model="refined-model",
            )
