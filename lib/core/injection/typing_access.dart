import 'dart:io';

/// The switch that lets Straight type into other apps on Linux.
///
/// AT-SPI (the accessibility bus) only exposes an app's text fields when the
/// desktop's toolkit-accessibility setting is on. Flipping it is a per-user
/// gsettings change — no password, no restart of the session.
class TypingAccess {
  static const _schema = 'org.gnome.desktop.interface';
  static const _key = 'toolkit-accessibility';

  static bool get isSupported => Platform.isLinux;

  // Probed once per process: every dictation used to spawn a gsettings call,
  // and the answer only changes when the user or a system update flips it.
  static bool? _cached;

  /// Whether the desktop exposes app text trees to the accessibility bus.
  /// Null when the desktop does not use this schema (KDE, XFCE, ...).
  static Future<bool?> isEnabled({bool refresh = false}) async {
    if (!refresh && _cached != null) return _cached;
    try {
      final result = await Process.run('gsettings', ['get', _schema, _key]);
      if (result.exitCode != 0) return null;
      _cached = (result.stdout as String).trim() == 'true';
      return _cached;
    } catch (_) {
      return null;
    }
  }

  /// Turns the setting on. Returns the new state, or null when unsupported.
  static Future<bool?> enable() async {
    try {
      final result = await Process.run(
        'gsettings',
        ['set', _schema, _key, 'true'],
      );
      if (result.exitCode != 0) return null;
      return await isEnabled(refresh: true);
    } catch (_) {
      return null;
    }
  }
}