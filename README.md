# Straight

Straight is a local-first Flutter desktop dictation app. Press a shortcut, speak, and have the recognized and cleaned text inserted into the focused application.

## Developer handoff

Start with the [developer handoff](docs/README.md). It links to:

- [Architecture and code map](docs/architecture.md)
- [Dictation pipeline](docs/dictation-pipeline.md)
- [Platform integrations](docs/platforms.md)
- [Development, tests, and smoke checks](docs/development.md)
- [Project status and continuation guide](docs/project-status.md)
- [Project history and decisions](docs/project-history.md)

The handoff describes current code. `AGENTS.md`, `PHASE_STATUS.md`, and `PROJECT_PLAN.md` contain historical notes that may not reflect current platform/model behavior. Check `git status` before editing; preserve existing worktree changes.

## Quick start

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d linux
```

For platform prerequisites, model locations, package builds, and manual runtime checks, see [Development and verification](docs/development.md).

## Project summary

Straight currently selects Moonshine Medium streaming English by default on Linux and Whisper Base on Windows. Rules-based text cleanup is enabled by default; local Qwen cleanup is optional. Linux uses a GNOME desktop shortcut and Linux-specific accessibility/key-event injection paths, while Windows uses Win32 input injection. Confirm the release bundle includes the model selected by settings before packaging.
