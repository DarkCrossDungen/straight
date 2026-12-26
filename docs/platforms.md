# Platform integrations

## Linux (GNOME / Wayland focus)

### Shortcut and gestures

Wayland does not provide ordinary global key grabs/key releases to applications. Straight registers a GNOME desktop custom shortcut that invokes the adjacent `linux/runner/straight-toggle` launcher. The launcher asks the running app to toggle through a loopback control socket; the port is stored in `bubble-control.port` below the app data directory. `DesktopBubbleService` maintains the server even when its visual bubble is disabled, allowing shortcut communication.

The normal GNOME desktop shortcut behaves as press-to-toggle. Optional keyboard access opens `/dev/input/event*` devices through `KeyboardWatcher`, which allows hold-to-talk (release to finish), quick double-tap hands-free lock, and Escape cancellation. This access is disabled by default and depends on local device permissions (commonly the `input` group). Without it, use the desktop shortcut toggle; hold-to-talk and global Escape cancellation are unavailable. `DesktopShortcutService` edits GNOME settings; other desktop environments may require users to add the shortcut manually.

### Text injection

`AtspiTextInjector` first tries to insert at the remembered focused editable AT-SPI object, then verifies the resulting text/caret movement. If there is no suitable accessible object, it falls back to `xtype` where XTEST is usable or `ktype` for a pure Wayland session. Unrepresentable keymap characters may use the clipboard/paste path when XTEST is available. Some applications do not expose usable AT-SPI text nodes, so validate injection in the actual target app. The app may ask to enable GNOME toolkit accessibility for better app text-tree exposure.

The bubble window is launched separately with `--bubble-window` and configured in `linux/runner/my_application.cc` as a non-activating, undecorated window so it does not steal the target caret.

### Build and bundle

Linux native libraries and the default Moonshine model are bundled via `linux/CMakeLists.txt`. The bundle optionally builds `xtype` when X11/Xtst development libraries are present and builds `ktype` for kernel uinput typing. `packaging/linux/` contains Debian packaging files; packaging/install behavior should be tested from the generated bundle, not inferred from `flutter run`.

## Windows

Windows defaults to Whisper Base. `HotkeyService` registers the configured global shortcut and polls key state for release detection where required. Text injection uses `WinTextInjector`, which sends Unicode input with Win32 `SendInput`; this path does not use the Linux accessibility stack. The app's Windows runner is under `windows/`.

Speech models are resolved from a development-tree `models/` path when found, then from application support storage. Native DLL lookup checks `native/prebuilt` relative paths near the executable and current working directory. Verify both model and native library availability in the packaged app.

## Platform model defaults

`SettingsStore.defaultSttModel` currently chooses `moonshine-medium-streaming-en` on Linux and `whisper-base` elsewhere. Startup migrates stored model selection to the platform default. Whisper and Moonshine engines receive float PCM normalized from the captured int16 stream. Qwen3-ASR is selectable through worker dispatch but is not a recommended real-time default. Check that release packaging includes the same model selected by settings; at this snapshot the CMake install rule still names Moonshine Small.

## Privacy and focus behavior

Straight uses the foreground executable only to select a matching local work profile. It does not read target document contents or monitor typing. Linux injection temporarily captures focus/target app information for delivery; avoid describing this as screen/document inspection.