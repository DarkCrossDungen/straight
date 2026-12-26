# Architecture and code map

## Application lifecycle

`lib/main.dart` is the executable entry point. It handles utility modes (`--toggle`, `--inject-now=...`, `--bubble-window`), ensures the window manager is initialized, prevents duplicate app instances, initializes Hive, creates the global `StraightCoordinator`, configures startup support, and runs `StraightApp`. After the first frame it initializes `DesktopBubbleService`, initializes the coordinator, publishes the control port, then starts speech/cleanup model loading in the background. Startup maintenance such as shortcut repair and autostart configuration is also launched without blocking the initial UI path.

Hive boxes opened at startup are `settings`, `dictionary`, `history`, `snippets`, and `workProfiles`. Linux uses the XDG data directory (`$XDG_DATA_HOME/straight`, otherwise `~/.local/share/straight`). Other platforms use the path provider's application documents directory for Hive. See `lib/core/app_paths.dart` and `lib/main.dart`.

`lib/app.dart` creates the Material application, chooses the stored theme, gates first run through setup, and registers setup, settings, dictionary, work-profile, history, and onboarding routes. The main in-app surface is `features/bubble/bubble_overlay.dart`; the separate small desktop bubble is implemented in `features/bubble/desktop_bubble.dart` and managed by `desktop_bubble_service.dart`.

## Ownership boundaries

- `core/coordinator.dart` owns cross-feature dictation lifecycle and state. It wires hotkeys, STT, cleanup, active-app/profile lookup, injection, history, and UI status. Keep this as orchestration; detailed transformations belong in pipeline classes.
- `core/stt/stt_pipeline.dart` owns microphone stream, VAD, audio buffering, serialized start/stop/cancel, and transcription filtering.
- `core/stt/stt_engine_worker.dart` hosts the selected native STT engine in an isolate and serializes requests. Engine implementations satisfy `core/stt/stt_engine.dart`.
- `core/pipeline/` contains individual cleanup stages and `dictation_pipeline.dart` composes the default rule sequence.
- `core/injection/` selects the platform injector and contains Linux/Windows-specific behavior.
- `core/hotkey/` contains desktop registration, gesture interpretation, the Linux control client, and optional raw-key access.
- `core/storage/` provides static Hive-backed stores for settings, dictionary, history, and work profiles.
- `features/` contains user-facing screens and the desktop bubble; `shared/` contains reusable theme and widgets.
- `native/` contains native engine sources/wrappers and prebuilt runtime libraries; `linux/runner/` contains Linux helper programs and runner code; `tool/` contains utilities and the Python organizer.

## State and data flow

`StraightCoordinator` exposes `DictationState` (`idle`, `starting`, `listening`, `processing`) to the UI. It serializes competing hotkey start/stop requests and tags dictation work with a generation so cancellation or a newer capture can invalidate stale results. `SttPipeline` separately guards its capture lifecycle and waits for in-flight engine work when cancelling.

After transcription, the coordinator resolves an active executable for local profile selection only. Straight does not inspect the target app's document contents or monitor typed text. It chooses a dictionary, applies cleanup, injects the final text, and stores raw and applied text plus timestamp/app/profile metadata in local history.

## Storage model

`StorageService` exposes the Hive boxes. Store classes are the intended boundary for reads/writes:

- `SettingsStore`: theme, hotkey, model IDs, desktop bubble, Linux keyboard access, autostart, and profile-switching settings.
- `DictionaryStore`: word/replacement pairs, aliases, enabled state, source, and optional profile association.
- `WorkProfileStore`: profile metadata and associated application executable names and source lists/folders.
- `HistoryStore`: timestamped raw and applied transcripts, app/profile metadata, listing, search, and deletion.

Snippets storage exists and is opened, but this handoff does not claim a complete snippets workflow. `StorageService.clearAll()` currently clears settings, dictionary, history, and work profiles; it does not clear snippets.

## Native boundary

Dart FFI adapters load platform libraries through `core/native/native_library_loader.dart`. Keep C/Dart signatures synchronized and free native allocations according to each wrapper's API. Linux release bundling is defined in `linux/CMakeLists.txt`; do not assume that a debug run and an installed bundle have identical relative paths.