# Development and verification

## Prerequisites

- Flutter SDK and the Dart SDK version compatible with `pubspec.yaml` (`^3.12.2`).
- For Linux: Flutter Linux desktop tooling, GTK 3 development files, CMake/Ninja and a C/C++ toolchain. X11/Xtst development files enable the optional `xtype` helper; native speech libraries and model files are required at runtime.
- For Windows: Flutter Windows desktop tooling and the native runtime DLLs/models expected by the app.
- Optional: Python 3 (`python3` or `python`) for text organization. Without it, the organizer returns the rules-cleaned text.

## Common commands

Run these from the repository root:

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d linux
flutter build linux --debug
flutter build linux --release
```

The final two commands are Linux-specific; select the corresponding desktop device/build target for Windows. A Linux package build/install workflow is defined under `packaging/linux/`; inspect its scripts and packaging metadata before changing release steps.

For a lightweight engine/cleanup diagnostic with a known 16 kHz WAV:

```sh
dart run tool/stt_chain_smoke.dart /path/to/speech.wav
```

Compare the locally downloaded Moonshine models against the same 16 kHz mono PCM WAV:

```sh
dart run tool/moonshine_smoke.dart models/moonshine/small-streaming-en /path/to/speech.wav
dart run tool/moonshine_smoke.dart models/moonshine/medium-streaming-en /path/to/speech.wav
```

The smoke tool reports model-load time, transcription time, and text. For peak process RAM, prefix each command with `/usr/bin/time -v`. The default WAV path in the STT-chain tool is `/usr/share/sounds/speech-dispatcher/test.wav`. These smoke tests do not test microphone capture, the coordinator, injection, or the UI.

## Tests

Current test files are:

- `test/pipeline_test.dart`
- `test/vad_test.dart`
- `test/stt_pipeline_test.dart`
- `test/python_text_organizer_test.dart`
- `test/vocabulary_importer_test.dart`
- `test/hotkey_gesture_test.dart`
- `test/hotkey_watcher_test.dart`
- `test/widget_test.dart`

The widget test is currently a placeholder; do not treat it as broad UI coverage. Prefer adding focused unit tests for pure gesture/pipeline/VAD logic. Platform interaction still needs manual verification on the corresponding OS/session.

## Model locations

The coordinator searches development-tree paths before application support storage:

- Linux Moonshine Small: `models/moonshine/small-streaming-en/`.
- Linux Moonshine Medium (current default): `models/moonshine/medium-streaming-en/`.
- Linux Moonshine Medium: `models/moonshine/medium-streaming-en/`.
- Whisper: `models/whisper/ggml-base.bin` (or the selected size).
- Qwen3-ASR: `models/qwen/Qwen3-ASR-0.6B/`.
- Optional Qwen cleanup: `models/qwen/qwen2.5-0.5b-instruct-q4_k_m.gguf` (or the configured model ID/file).

On installed builds, models may instead live under the platform's application support `models/` directory. Check `StraightCoordinator._resolveSpeechModelPath` and `_resolveCleanupModelPath` before assuming a path or downloading a model. Avoid adding large model files to ordinary source changes unless explicitly intended.

## Manual smoke-test checklist

On the target environment, verify:

1. The app launches and completes setup; the speech model reaches a ready status.
2. The configured shortcut starts and stops capture. On Linux without raw-key access it should toggle; with access, verify release/hold and Escape behavior.
3. The microphone captures intelligible speech and silence does not produce unwanted text.
4. Cleanup commands, dictionary substitutions, and optional profile vocabulary behave as expected.
5. Text reaches a focused editable field in representative target applications; verify Unicode, newlines, and injection fallback behavior.
6. History records raw and applied text and the bubble returns to idle after success, no speech, cancellation, and errors.
7. The installed/release bundle finds the native libraries, model, helpers, and Python organizer asset.

Report environment limitations precisely. A broken or noisy test microphone can prevent audio validation without proving a code defect; conversely, tests and static analysis alone do not prove the audio path works.

## Documentation and code-state cautions

`README.md` was the untouched Flutter scaffold at the time this handoff was written. `AGENTS.md`, `PHASE_STATUS.md`, and `PROJECT_PLAN.md` include stale model, platform, test-count, or roadmap statements. Confirm behavior from current code/tests before relying on those historical notes. Preserve existing working-tree changes and inspect `git status` before editing.