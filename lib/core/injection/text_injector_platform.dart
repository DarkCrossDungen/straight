/// Types transcript text into whichever app the user was working in.
abstract class TextInjectorPlatform {
  /// Called when dictation begins, so the implementation can remember the
  /// typing target before Straight's own window takes focus.
  void captureFocus();

  /// True when a window that could receive typed text has focus.
  ///
  /// A false here is the "nothing was clicked" case: no editable is focused
  /// and no window is focused at all, so typed text would go nowhere and the
  /// transcript belongs in the bubble's copy card instead.
  bool get hasTypingTarget;

  /// Returns false when the text could not be placed, which lets the caller
  /// offer a copy fallback instead of losing the transcript.
  Future<bool> inject(String text);
}
