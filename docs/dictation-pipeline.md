# Dictation pipeline

## End-to-end sequence

1. **Shortcut / gesture:** A platform shortcut or Linux control request reaches `StraightCoordinator`. Holding the configured shortcut starts capture and releasing after a hold stops it. Two quick taps lock capture hands-free; another press stops it. Escape cancels capture or processing before injection. Current app states are idle, starting, listening, and processing.
2. **Capture startup:** `_startDictation()` captures target focus and starts `SttPipeline` immediately. If the speech model is still loading, audio can be recorded and retained until the engine becomes available; verify this in the current in-progress implementation before relying on it. On Linux it can also pause media and enable temporary Escape monitoring.
3. **Audio capture:** `SttPipeline` requests microphone permission and opens a mono, 16 kHz PCM16 stream using `record`. It converts each chunk to signed samples, sends chunks through the energy-based `VoiceActivityDetector`, tracks speech level/clipping, and buffers audio. A bounded rolling buffer is retained before the first speech; silence-only input is not sent as useful transcription.
4. **Stop and inference:** Stop closes capture and flushes buffered speech. `SttEngineWorker` sends inference to its isolate, which chooses Moonshine, Qwen3-ASR, or Whisper based on the model path. Engine FFI receives normalized float PCM. A capture generation prevents stale results from being applied after cancellation.
5. **Transcription filtering:** `cleanTranscriptionForDictation` rejects empty results, engine error strings, punctuation-only output, common silence/music labels, and likely punctuation hallucinations.
6. **Context and cleanup:** `_onTranscription` selects an optional work profile by foreground executable and loads the matching dictionary. `DictationPipeline.process` applies the rules below. If the optional cleanup engine loaded successfully, `processWithLlm` runs rules first and then asks the local model to polish the result.
7. **Organization and injection:** The result is passed through `PythonTextOrganizer`, which extracts the bundled Python script to app data and tries an available Python executable. If the script/interpreter fails or times out, the original cleaned text is returned. The platform `TextInjector` then inserts into the previously focused app using its platform-specific strategy.
8. **History and UI:** The coordinator records both raw transcript and final applied text with timestamp, app executable, and profile ID. If typing fails, it prepares a copy fallback and updates status; state returns to idle after processing.

Core implementations: `lib/core/coordinator.dart`, `lib/core/stt/stt_pipeline.dart`, `lib/core/stt/stt_engine_worker.dart`, `lib/core/audio/vad.dart`, `lib/core/pipeline/dictation_pipeline.dart`, `lib/core/pipeline/python_text_organizer.dart`, and `lib/core/injection/text_injector.dart`.

## Default rule order

`DictationPipeline.process` applies these stages in this exact order:

1. Backtracking / spoken corrections.
2. Filler removal.
3. Contraction normalization.
4. Number formatting.
5. Dictation command parsing (for example, line break or punctuation commands).
6. Dictionary replacement.
7. Pause-aware punctuation.
8. Capitalization.
9. Spacing/style cleanup.
10. Structure formatting.

The stage implementations live in `lib/core/pipeline/`. Keep command parsing before punctuation and capitalization unless a change intentionally updates and tests the expected behavior. Rules run even when no LLM is selected.

## Optional local language model

The cleanup model is separate from speech recognition and defaults to `none`. When enabled and available, the coordinator loads a Qwen cleanup model, runs the rule pipeline first, then uses the LLM to polish grammar and organization while preserving meaning and line breaks. The model path is resolved from the development tree first and then application support data. Missing or failed optional model initialization leaves rules-only processing active.

Qwen3-ASR is a speech engine option, not the cleanup model. It is not the platform default and should remain experimental until its native implementation is performant and validated on real speech.

## Cancellation and concurrency invariants

- Do not let a stale capture generation inject or save text after cancellation.
- Keep start, stop, and cancel safe when called close together; both coordinator and STT layer serialize lifecycle transitions.
- Do not discard a pending key release while microphone startup is still in flight; release handling can stop immediately after startup completes.
- Make sure processing paths settle state to idle even after errors.
- Preserve the existing no-speech and microphone-warning behavior when changing VAD thresholds or stream buffering.

## Tests and diagnostics

- `test/pipeline_test.dart` covers transformation and spoken-command rules.
- `test/vad_test.dart` covers energy VAD behavior.
- `test/stt_pipeline_test.dart` covers transcription filtering.
- `test/python_text_organizer_test.dart` covers organizer behavior.
- `test/hotkey_gesture_test.dart` and `test/hotkey_watcher_test.dart` cover gesture decisions and event transitions.
- `tool/stt_chain_smoke.dart` runs a known WAV through Moonshine and the cleanup rules without a live microphone. It is a diagnostic utility, not an end-to-end UI test.

A green test suite cannot validate real microphone signal quality, OS permissions, target-app injection, or the actual desktop shortcut.