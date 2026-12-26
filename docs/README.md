# Developer handoff

Straight is a local-first Flutter desktop dictation app. This guide describes the current repository implementation, not the historical roadmap. Start here when taking over development, then use the topic guides below.

## Guide map

- [Architecture and code map](architecture.md): startup, app structure, state ownership, storage, and major folders.
- [Dictation pipeline](dictation-pipeline.md): hotkey-to-text lifecycle, audio capture, STT, cleanup, injection, and history.
- [Platform integrations](platforms.md): Linux/Wayland and Windows differences, native code, permissions, and runtime caveats.
- [Development and verification](development.md): prerequisites, common commands, tests, models, packaging, and handoff checklist.
- [Project status and continuation guide](project-status.md): dated worktree state, verified checks, current priorities, and first-hour checklist.
- [Project history and decisions](project-history.md): milestones, design choices, and historical performance findings.

## First steps for a new developer or agent

1. Read the repository's `AGENTS.md`, then this guide. Treat `PHASE_STATUS.md` and `PROJECT_PLAN.md` as historical notes; both contain assumptions that no longer match the code.
2. Check `git status` and review the existing diff before editing. The worktree may already contain user changes; do not reset or overwrite them.
3. Trace the relevant flow from `lib/core/coordinator.dart` into its focused service rather than changing UI and platform code together by default.
4. Run focused tests first, then `flutter analyze` and `flutter test` for a broader check.
5. For changes to microphone capture, hotkeys, injection, or the desktop bubble, static checks are not enough: test on the target desktop session and report any unavailable runtime hardware or permissions explicitly.

## Current implementation at a glance

- Flutter/Dart desktop UI and coordination.
- Linux currently defaults to Moonshine Medium streaming English; Windows defaults to Whisper Base. Qwen3-ASR is available in the engine dispatch path but should be treated as experimental, not as the default.
- Speech runs in a Dart isolate behind `SttEngineWorker`; capture and VAD remain in the main application process.
- Text cleanup is rules-based by default. An optional local Qwen cleanup model can be enabled separately.
- Linux uses a GNOME custom desktop shortcut, loopback control socket, optional evdev keyboard watcher, and AT-SPI/key-event injection paths. Windows uses the hotkey service and Win32 `SendInput`.
- Settings, dictionary, history, snippets, and work profiles are stored locally in Hive boxes.

## Runtime verification caveat

Unit tests cover core transformations and state logic, but do not prove that a particular system microphone, desktop shortcut, accessibility bus, compositor, or target application behaves correctly. Validate those separately on the relevant machine.