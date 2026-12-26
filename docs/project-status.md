# Project status and continuation guide

**Status snapshot:** 2026-12-02. This document records what was known in this working tree on that date. Re-check Git and runtime behavior before treating any status as current.

## Product goal

Straight is a free, local-first desktop dictation tool. The intended loop is: press a shortcut, speak, release or toggle off, clean the transcript locally, and insert it into the focused application. The product priorities are privacy/offline operation, low-latency interaction, reliable insertion, and clear feedback from the bubble. Linux and Windows are active target platforms; this is not a web service.

## Current branch and worktree

- Working branch: `agent/publish-straight-project`.
- The worktree was already substantially modified when this snapshot was taken. Do not reset, restore, or overwrite existing edits. Start with `git status --short` and inspect the relevant diff.
- Existing modifications span UI, coordinator, STT, injection, Linux packaging, native Moonshine wrapper, organizer, settings, tests, and README. There are also untracked docs, assets, and hotkey files.
- The state snapshot is not a clean release baseline. A test or build result applies only to the exact source state tested.

## Current implementation

- Flutter desktop app written in Dart; Linux and Windows paths coexist behind platform-specific services.
- Linux default STT model is configured in `SettingsStore`; inspect the current value there rather than relying on older docs. At this snapshot it is `moonshine-medium-streaming-en`. Windows defaults to `whisper-base`.
- The current Linux release path bundles native `.so` files, the Moonshine small model, app helpers, and Debian packaging. Verify the selected model and installed bundle agree before release; source/configuration may have changed since this snapshot.
- Audio capture uses `record`, PCM16 mono at 16 kHz, and an energy-based VAD. Native speech engines are called through Dart FFI in a worker isolate.
- Rules-based cleanup is always available. Python text organization is bundled as an asset and optional local Qwen cleanup is separate from STT.
- Linux uses a GNOME custom shortcut and loopback control socket because Wayland does not allow ordinary global key grabs. Optional evdev access supplies key-release and Escape events. Text insertion tries AT-SPI and can use helper/clipboard fallbacks.
- Windows uses `hotkey_manager`, Win32 key-state polling where needed, and Unicode `SendInput` injection.
- Hive stores settings, dictionary, history, snippets, and work profiles locally.

## Verified checks at snapshot time

On 2026-12-02, after the startup responsiveness edits but before the subsequent user-requested bubble edits in this session:

- `flutter test`: all 117 tests passed.
- `git diff --check`: passed.
- `flutter analyze`: reported 19 diagnostics (16 info and 3 warnings), including existing style/deprecation findings and unused imports in diagnostic tools. Do not claim analyzer-clean.
- `flutter build linux --release`: had succeeded earlier in the preceding work, but was not rerun after the final startup edits.
- Installed-package interaction and hotkey-to-audio timing were not measured. The requested 0.5–1 second latency target is not established.

After that validation, in-progress edits were made to `lib/core/coordinator.dart`, `lib/core/stt/stt_pipeline.dart`, `lib/features/bubble/desktop_bubble.dart`, and `lib/features/bubble/waveform_painter.dart` to begin capture while a model loads and make waveform bars more visible. Those changes have **not** been validated and may need correction. Inspect and test them before treating this behavior as complete.

## Main open work

1. Validate capture/model concurrency. Confirm audio is retained when the model is not ready, stop/release/cancel paths are race-safe, no-speech works, and queued audio is transcribed exactly once after initialization.
2. Measure latency with a warm app and a cold installed package separately. Time hotkey event → bubble visual state, hotkey event → audio stream active, and model-ready → transcription. Do not combine these into one unqualified number.
3. Improve visible bubble indicators and test on the actual target display/session. The supplied screenshot could not be inspected by the current image-capability runtime, so clarify which three marks were intended if the code changes do not match the image.
4. Test an installed Debian package on the target GNOME/Wayland session, including shortcut registration, bubble startup, microphone permissions, text injection, autostart, and uninstall/reinstall behavior.
5. Run real microphone tests with a known-good external/USB microphone if the development laptop's internal mic remains faulty. A static-only mic cannot validate speech capture.
6. Reconcile Linux release model bundling with the currently configured default. CMake currently installs the small model directory while settings currently select medium; confirm release behavior rather than assuming the package contains the selected model.
7. Continue Moonshine streaming integration/performance work if needed. A historical benchmark says a streaming C API exists but is not fully wired into Dart; verify current engine code and run the same known WAV before using those numbers.
8. Review stale project documents (`AGENTS.md`, `PHASE_STATUS.md`, `PROJECT_PLAN.md`) before following their steps. They contain historical assumptions, outdated test counts, and conflicting model/platform guidance.

## Recommended first-hour checklist

1. Read `AGENTS.md`, this file, and `docs/README.md`; treat old plan documents as historical unless verified.
2. Run `git status --short` and review `git diff --stat` plus the specific files to be touched. Preserve all user changes.
3. Check current platform defaults in `lib/core/storage/settings_store.dart`, model dispatch in `lib/core/stt/stt_engine_worker.dart`, model resolution in `lib/core/coordinator.dart`, and bundle rules in `linux/CMakeLists.txt`.
4. Run `flutter pub get`, focused tests, `flutter analyze`, and `flutter test`; report existing diagnostics accurately.
5. Build and run the installed/release artifact on the actual target environment for any microphone, hotkey, bubble, or injection changes.

## Important constraints

- Preserve offline/local processing as the default; do not introduce cloud services without a product decision.
- Keep optional Qwen cleanup opt-in. Do not promote Qwen3-ASR to the real-time default based only on successful loading.
- Avoid a speculative Rust rewrite for latency. First profile the Dart/plugin/device startup path and native engine separately; a Rust component only helps if measurement identifies work it can materially shorten.
- Keep platform integrations isolated; Linux Wayland restrictions are desktop policy constraints, not simply missing Flutter APIs.
- Do not add unrelated platforms/features or overwrite uncommitted changes.
