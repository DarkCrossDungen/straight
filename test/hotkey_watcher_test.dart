import 'package:flutter_test/flutter_test.dart';
import 'package:straight/core/hotkey/keyboard_watcher.dart';

void main() {
  test('preserves press and release transitions within one event batch', () {
    final tracker = HotkeyTransitionTracker();
    const modifiers = [
      <int>[56, 64],
    ];

    expect(
      tracker.update(code: 56, value: 1, target: 57, modifierGroups: modifiers),
      isNull,
    );
    expect(
      tracker.update(code: 57, value: 1, target: 57, modifierGroups: modifiers),
      isTrue,
    );
    expect(
      tracker.update(code: 57, value: 0, target: 57, modifierGroups: modifiers),
      isFalse,
    );
    expect(
      tracker.update(code: 56, value: 0, target: 57, modifierGroups: modifiers),
      isNull,
    );
  });

  test('encodes the Linux hotkey and modifier alternatives', () {
    final spec = HotkeySpec.fromSettings({
      'key': 'Space',
      'alt': true,
      'ctrl': true,
    });

    expect(spec.keyCode, 57);
    expect(spec.modifierGroups, [
      [56, 64],
      [29, 97],
    ]);
    expect(spec.encode(), [57, 2, 2, 56, 64, 2, 29, 97]);
  });

  test('decodes hotkey press and release messages', () {
    final press = KeyboardEvent.fromMessage([1, 1, 57, 1]);
    final release = KeyboardEvent.fromMessage([1, 0, 57, 0]);

    expect(press.isHotkey, isTrue);
    expect(press.isDown, isTrue);
    expect(press.keyCode, 57);
    expect(press.controlPressed, isTrue);
    expect(release.isHotkey, isTrue);
    expect(release.isDown, isFalse);
    expect(release.controlPressed, isFalse);
  });

  test('decodes escape messages separately from the configured hotkey', () {
    final escape = KeyboardEvent.fromMessage([2, 1, 1, 1]);

    expect(escape.isHotkey, isFalse);
    expect(escape.isDown, isTrue);
    expect(escape.keyCode, 1);
    expect(escape.controlPressed, isTrue);
  });
}
