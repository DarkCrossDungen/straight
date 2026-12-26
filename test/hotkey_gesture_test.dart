import 'package:flutter_test/flutter_test.dart';
import 'package:straight/core/hotkey/hotkey_gesture.dart';

void main() {
  final releasedAt = DateTime.utc(2026, 1, 1);
  final later = releasedAt.add(const Duration(seconds: 1));

  test('starts recording from idle', () {
    expect(
      HotkeyGesture.onPress(
        state: HotkeyGestureState.idle,
        locked: false,
      ),
      HotkeyGestureAction.start,
    );
  });

  test('a press while recording is ignored, the release stops it', () {
    expect(
      HotkeyGesture.onPress(
        state: HotkeyGestureState.listening,
        locked: false,
      ),
      HotkeyGestureAction.ignore,
    );
  });

  test('in tap-to-toggle mode a second press stops recording', () {
    expect(
      HotkeyGesture.onPress(
        state: HotkeyGestureState.listening,
        locked: true,
      ),
      HotkeyGestureAction.stop,
    );
  });

  test('distinguishes a brief tap from a hold', () {
    expect(
      HotkeyGesture.isHold(
        pressedAt: releasedAt,
        releasedAt: releasedAt.add(const Duration(milliseconds: 249)),
      ),
      isFalse,
    );
    expect(
      HotkeyGesture.isHold(
        pressedAt: releasedAt,
        releasedAt: releasedAt.add(const Duration(milliseconds: 250)),
      ),
      isTrue,
    );
  });

  test('a hold of any length ends the capture', () {
    expect(
      HotkeyGesture.isHold(pressedAt: releasedAt, releasedAt: later),
      isTrue,
    );
  });

  test('a hotkey press cancels processing', () {
    expect(
      HotkeyGesture.onPress(
        state: HotkeyGestureState.processing,
        locked: false,
      ),
      HotkeyGestureAction.cancel,
    );
  });
}