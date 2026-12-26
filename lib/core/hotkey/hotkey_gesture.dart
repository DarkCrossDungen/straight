/// Hold-to-talk gesture decisions.
///
/// Straight's interaction is standardized on hold-and-release: holding the
/// hotkey captures, releasing it stops the capture and processes the audio.
/// A press therefore only ever *starts* a capture; the only press that does
/// something else is the tap-to-toggle used where no key-release event is
/// available (a desktop shortcut that reports "pressed"), signalled by
/// [locked].
enum HotkeyGestureState { idle, listening, processing }

enum HotkeyGestureAction { start, stop, cancel, ignore }

class HotkeyGesture {
  static const doublePressWindow = Duration(milliseconds: 250);

  /// True when a press lasted long enough to read as a deliberate hold rather
  /// than a tap. A tap still captures, but only up to [doublePressWindow],
  /// so the release that arrives inside that window stops it late.
  static bool isHold({
    required DateTime pressedAt,
    required DateTime releasedAt,
  }) => releasedAt.difference(pressedAt) >= doublePressWindow;

  static HotkeyGestureAction onPress({
    required HotkeyGestureState state,
    required bool locked,
  }) {
    if (state == HotkeyGestureState.processing) {
      return HotkeyGestureAction.cancel;
    }

    return switch (state) {
      HotkeyGestureState.idle => HotkeyGestureAction.start,
      HotkeyGestureState.listening =>
        locked ? HotkeyGestureAction.stop : HotkeyGestureAction.ignore,
      HotkeyGestureState.processing => HotkeyGestureAction.cancel,
    };
  }
}