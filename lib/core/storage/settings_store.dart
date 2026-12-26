import 'dart:io';

import 'storage_service.dart';

class SettingsStore {
  static final defaultSttModel = Platform.isLinux
      ? 'moonshine-medium-streaming-en'
      : 'whisper-base';
  static const defaultLlmModel = 'none';
  static const _mediumModelMigrationKey = 'mediumModelMigrationDone';

  // GNOME leaves Alt+Space free and Wayland cannot deliver a key release, so
  // the Linux port defaults to the press-again-to-stop combination.
  static final _defaultHotkey = Platform.isLinux
      ? const {'alt': true, 'ctrl': false, 'shift': false, 'key': 'Space'}
      : const {'alt': false, 'ctrl': true, 'shift': false, 'key': 'Space'};

  static const _oldReservedDefaultHotkey = {
    'alt': true,
    'ctrl': true,
    'shift': false,
    'key': 'Space',
  };

  static String getThemeMode() =>
      StorageService.settings.get('theme', defaultValue: 'light') as String;

  static bool getSetupCompleted() =>
      StorageService.settings.get('setupCompleted', defaultValue: false)
          as bool;

  static Future<void> setSetupCompleted(bool value) async =>
      StorageService.settings.put('setupCompleted', value);

  static Future<void> setThemeMode(String value) async =>
      StorageService.settings.put('theme', value);

  static Map getHotkey() {
    final value =
        StorageService.settings.get('hotkey', defaultValue: _defaultHotkey)
            as Map;
    if (_isOldReservedDefault(value)) return _defaultHotkey;
    return value;
  }

  static Future<void> setHotkey(Map value) async =>
      StorageService.settings.put('hotkey', value);

  static bool _isOldReservedDefault(Map value) {
    for (final entry in _oldReservedDefaultHotkey.entries) {
      if (value[entry.key] != entry.value) return false;
    }
    return value['meta'] != true;
  }

  static String getSttModel() =>
      StorageService.settings.get('sttModel', defaultValue: defaultSttModel)
          as String;

  static Future<void> setSttModel(String value) async =>
      StorageService.settings.put('sttModel', value);

  static Future<void> migrateSttModelForPlatform() async {
    final current = getSttModel();
    if (Platform.isLinux) {
      if (!StorageService.settings.get(
            _mediumModelMigrationKey,
            defaultValue: false,
          ) ||
          (current != 'moonshine-small-streaming-en' &&
              current != 'moonshine-medium-streaming-en')) {
        await StorageService.settings.put(
          'sttModel',
          'moonshine-medium-streaming-en',
        );
        await StorageService.settings.put(_mediumModelMigrationKey, true);
      }
    } else if (current == 'moonshine-small-streaming-en' ||
        current == 'moonshine-medium-streaming-en') {
      await StorageService.settings.put('sttModel', defaultSttModel);
    }
  }

  static String getLlmModel() =>
      StorageService.settings.get('llmModel', defaultValue: defaultLlmModel)
          as String;

  static Future<void> setLlmModel(String value) async =>
      StorageService.settings.put('llmModel', value);

  // Linux has no in-app hotkey, so the shortcut is a desktop entry that needs
  // an instance already listening. Autostart keeps the first press instant.
  static bool getStartOnBoot() =>
      StorageService.settings.get('startOnBoot', defaultValue: Platform.isLinux)
          as bool;

  static Future<void> setStartOnBoot(bool value) async =>
      StorageService.settings.put('startOnBoot', value);

  static bool getDesktopBubbleEnabled() =>
      StorageService.settings.get('desktopBubbleEnabled', defaultValue: true)
          as bool;

  static Future<void> setDesktopBubbleEnabled(bool value) async =>
      StorageService.settings.put('desktopBubbleEnabled', value);

  static Map? getDesktopBubblePosition() {
    final value = StorageService.settings.get('desktopBubblePosition');
    return value is Map ? value : null;
  }

  static Future<void> setDesktopBubblePosition(double x, double y) async =>
      StorageService.settings.put('desktopBubblePosition', {'x': x, 'y': y});

  static bool getLinuxKeyboardAccess() =>
      StorageService.settings.get('linuxKeyboardAccess', defaultValue: false)
          as bool;

  /// False until the user (or first-run detection) records a choice, which
  /// lets startup tell "never chosen" apart from an explicit opt-out.
  static bool hasLinuxKeyboardAccessPreference() =>
      StorageService.settings.containsKey('linuxKeyboardAccess');

  static Future<void> setLinuxKeyboardAccess(bool value) async =>
      StorageService.settings.put('linuxKeyboardAccess', value);

  static bool getAutomaticProfileSwitching() =>
      StorageService.settings.get(
            'automaticProfileSwitching',
            defaultValue: true,
          )
          as bool;

  static Future<void> setAutomaticProfileSwitching(bool value) async =>
      StorageService.settings.put('automaticProfileSwitching', value);
}
