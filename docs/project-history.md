# Project history and design decisions

This is a compact history reconstructed from available Git commits, current code, project notes, and conversation context. It is not a verbatim transcript of every development session. Dates below follow repository history; branch content and older notes can disagree, so verify code before relying on a historical statement.

## Product direction

Straight began as a local/offline desktop voice-to-text application: activate a global shortcut, record speech, clean the transcript, and type it into the active app. Privacy and lack of cloud dependency remain central constraints. Windows was the initial practical target; Linux was later approved and became an active development target after the primary development machine changed.

## Milestones recorded in Git

### July 2026 — Core dictation, Windows, and STT exploration

The early commit sequence established the Flutter application, local model loading, global hotkeys, microphone capture, VAD, dictation commands, and text insertion. Commits then focused on race-safe model reload, local model discovery, avoiding transcription of silence, push-to-talk behavior, pause-aware transcription, and filtering punctuation/no-speech hallucinations.

The history shows experimentation among Whisper model sizes and Qwen3-ASR. Whisper became the reliable Windows path. Qwen3-ASR was integrated as an option but its native implementation was not accepted as a real-time default without acceleration and benchmark evidence.

On 2026-07-17, `3e33e96 Add Moonshine STT option and dictation recovery work` added Moonshine support on the branch now used for this handoff. Later July commits expanded offline work profiles, dictation formatting, and bubble behavior.

### October 2026 — Feature expansion and Windows startup fixes

October commits added or extended snippets, active-app context, clipboard/injection fallbacks, self-correction/vocabulary behavior, Windows build/release automation, and formatting protections for URLs and email addresses. Several commits then addressed Windows runner visibility, plugin startup, window lifecycle, and native engine disposal. These changes explain why startup and platform-specific lifecycle code should be tested, not casually simplified.

### November 2026 — Linux package and Wayland support

`e95eb21 Prepare installable Linux app with first-run setup` introduced a Debian packaging direction and first-run setup. `459d9f9 Linux port: Wayland hotkey, AT-SPI injection, typing helpers` established the main Linux design: GNOME custom shortcut, loopback toggle client, AT-SPI insertion, optional raw evdev key access, typing helpers, and a non-activating bubble. Linux is now an approved target; any old “no Linux” instruction is obsolete.

`9bb24c2 Improve dictation flow and organize transcriptions` refined the processing path and added the Python text organizer. The working tree may include later changes that are not committed, so the latest Git commit is not necessarily the current code state.

## Key technical decisions

### Offline by default

Speech recognition, cleanup, transformation, and storage are local. The optional Qwen cleanup model is separate from STT and defaults to disabled (`none`). The default workflow must remain functional without a cleanup LLM or a cloud connection.

### Platform-specific STT defaults

The code currently chooses Linux and non-Linux STT defaults separately in `lib/core/storage/settings_store.dart`. On the 2026-12-02 snapshot, Linux selected Moonshine Medium streaming English and Windows selected Whisper Base. Release model packaging and selected defaults must be checked together: the observed `linux/CMakeLists.txt` install rule was still copying the Moonshine Small model directory. This mismatch may be an active defect or a staged change; resolve it by examining actual package contents and model availability.

### Linux shortcut and injection

Wayland does not grant ordinary apps global keyboard capture. The GNOME desktop shortcut invokes the app's toggle client; this avoids pretending that a Flutter plugin can bypass compositor policy. Optional evdev access provides press/release detection, but requires device permissions. AT-SPI is the primary insertion path, with helper and clipboard fallbacks for apps that do not expose a usable accessible text object.

### Windows injection

Windows insertion uses Unicode `SendInput`; configured hotkeys are handled by the desktop hotkey service and held-key polling where a release message is unavailable.

### Speech engine boundary

Dart owns the app lifecycle, audio capture, VAD, and cleanup. Native libraries perform model inference via FFI, generally behind `SttEngineWorker` to avoid blocking the Flutter UI isolate. Native ABI declarations, ownership/freeing rules, model path resolution, and packaging must remain aligned.

### Performance findings from prior machine measurements

Project memory records a 2026-11-26 benchmark on an i5-2540M/8 GB system: Moonshine Small whole-buffer took 13.7 seconds for an 11-second speech sample; a native streaming path reduced release-tail latency, and Tiny streaming used less RAM and was faster in that benchmark. The same note says the native streaming API was not yet wired into Dart at the time. These are historical measurements, not guaranteed current results; repeat using current binaries, current engine integration, and a known WAV.

The Python organizer was measured around 60 ms in that prior note and is unlikely to explain multi-second hotkey-to-microphone delay. Profile app launch, bubble launch, microphone permission/startup, model load, and inference as separate phases before choosing a language rewrite.

## Session context relevant to current work

User’s current goal is to make the bubble’s three visual indicators clearer and make microphone capture begin at the same time as the bubble, with lower perceived latency. Rust was proposed as a possibility, not mandated. Work in the current conversation started changing `SttPipeline` to capture while the model initializes, retain audio for later transcription, and improve waveform visibility. This work is incomplete and unverified; see [Project status](project-status.md).

## What this history does not prove

- It does not prove that a full end-to-end microphone-to-injected-text session has passed on every OS.
- It does not prove that a packaged `.deb` currently contains the configured speech model or that its shortcut is below one second.
- It does not establish an exact completion percentage or release readiness.
- It does not establish a reason to rewrite the app in Rust. Use measured bottlenecks to decide.
- It is not the full conversation transcript. A raw transcript includes interruptions, stale assumptions, and details that should not be treated as source-of-truth documentation.
