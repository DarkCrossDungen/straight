import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'app_navigation.dart';
import 'hotkey/hotkey_service.dart';
import 'hotkey/hotkey_gesture.dart';
import 'hotkey/input_access.dart';
import 'hotkey/keyboard_watcher.dart';
import '../shared/widgets/password_prompt_dialog.dart';
import 'stt/stt_pipeline.dart';
import 'injection/text_injector.dart';
import 'injection/typing_access.dart';
import 'pipeline/dictation_pipeline.dart';
import 'pipeline/python_text_organizer.dart';
import 'llm/qwen_engine.dart';
import 'storage/history_store.dart';
import 'storage/settings_store.dart';
import 'storage/dictionary_store.dart';
import 'storage/work_profile_store.dart';
import '../shared/widgets/typing_prompt_dialog.dart';
import '../features/bubble/desktop_bubble_service.dart';
import 'windows/active_app_service.dart';
import 'windows/media_control_service.dart';

enum DictationState { idle, starting, listening, processing }

class StraightCoordinator extends ChangeNotifier {
  final HotkeyService hotkeyService = HotkeyService();
  final SttPipeline sttPipeline = SttPipeline();
  final TextInjector textInjector = TextInjector();
  final DictationPipeline dictationPipeline = DictationPipeline();
  final PythonTextOrganizer _pythonTextOrganizer = PythonTextOrganizer();
  final QwenEngine _qwenEngine = QwenEngine();
  final ActiveAppService _activeAppService = ActiveAppService();
  final MediaControlService _mediaControlService = MediaControlService();

  DictationState _state = DictationState.idle;
  DictationState get state => _state;
  String _statusMessage = 'Starting...';
  String get statusMessage => _statusMessage;
  String _selectedSttModel = SettingsStore.getSttModel();
  String get selectedSttModel => _selectedSttModel;
  String _selectedLlmModel = SettingsStore.getLlmModel();
  String get selectedLlmModel => _selectedLlmModel;
  bool _cleanupModelReady = false;
  String? _copyFallbackText;
  String? get copyFallbackText => _copyFallbackText;
  bool _copyCardShowing = false;
  bool _typingTargetPresent = true;
  String? _notice;
  Completer<String?>? _pronunciationCapture;
  bool get isCapturingPronunciation => _pronunciationCapture != null;
  bool _discardNextTranscription = false;
  bool _hotkeyRegistered = true;
  bool _hotkeyDown = false;
  DateTime? _hotkeyPressedAt;
  Timer? _hotkeyReleaseWatcher;
  Timer? _gestureTimer;
  Timer? _escapeTimer;
  Timer? _controlEscapeTimer;
  Future<void> _speechModelOperation = Future<void>.value();
  bool _speechModelExplicitlyUnloaded = false;
  bool _lockedRecording = false;
  bool _releasePending = false;
  bool _discardProcessing = false;
  int _dictationGeneration = 0;
  int _escapePresses = 0;
  int _controlEscapePresses = 0;
  KeyboardWatcher? _keyboardWatcher;
  bool _mediaWasPaused = false;
  bool _startInFlight = false;
  bool _stopInFlight = false;
  bool _pendingDictationStart = false;
  bool _modelLoadStarted = false;
  String? _lastActiveApp;
  String? get lastActiveApp => _lastActiveApp;
  double _speechLevel = 0;
  double get speechLevel => _speechLevel;

  void _setState(DictationState s) {
    _state = s;
    if (s != DictationState.listening) _speechLevel = 0;
    _watchEscapeWhileDictating();
    notifyListeners();
  }

  void _setStatus(String message, {bool alert = false}) {
    _statusMessage = message;
    if (alert) _notice = message;
    notifyListeners();
  }

  /// One-shot problem report for the bubble. Routine status stays out of it so
  /// the chip does not nag after every successful dictation.
  String? takeNotice() {
    final message = _notice;
    _notice = null;
    return message;
  }

  String? takeCopyFallbackText() {
    final text = _copyFallbackText;
    _copyFallbackText = null;
    return text;
  }

  Future<void> init() async {
    await SettingsStore.migrateSttModelForPlatform();
    await hotkeyService.stop();

    hotkeyService.init(
      onKeyDown: _onKeyDown,
      onKeyUp: _onKeyUp,
      onEscape: _onEscapePress,
      onControlEscape: _onControlEscapePress,
    );
    // On Linux the desktop owns the key and notifies us over the control port,
    // so grabbing a shortcut inside the app would only ever fail.
    _hotkeyRegistered =
        Platform.isLinux || await hotkeyService.reloadFromSettings();
    if (!_hotkeyRegistered) {
      _setStatus(
        'Hotkey unavailable. Choose another shortcut in Settings.',
        alert: true,
      );
    }
    sttPipeline.onStateChanged = (s) {
      switch (s) {
        case SttPipelineState.listening:
          _setState(DictationState.listening);
          break;
        case SttPipelineState.processing:
          _setState(DictationState.processing);
          break;
        case SttPipelineState.idle:
          if (_state != DictationState.processing) {
            _setState(DictationState.idle);
            unawaited(_resumeMediaIfNeeded());
          }
          break;
      }
    };

    sttPipeline.onResult = (text) async => _onTranscription(text);
    sttPipeline.onNoSpeech = () {
      _setStatus(
        sttPipeline.microphoneWarning ??
            'No speech detected. Check the microphone and try again.',
        alert: true,
      );
    };
    sttPipeline.onAudioLevel = (level) {
      if (_state != DictationState.listening) return;
      _speechLevel = level;
      notifyListeners();
    };
    sttPipeline.onError = (e) {
      debugPrint('STT error: $e');
      final message = e.toString();
      _setStatus(
        message.contains('Microphone permission denied')
            ? 'Microphone permission denied'
            : 'Speech engine error',
        alert: true,
      );
      _setState(DictationState.idle);
      unawaited(_resumeMediaIfNeeded());
      _finishPronunciationCapture(null);
    };

    _selectedSttModel = SettingsStore.getSttModel();
    _selectedLlmModel = SettingsStore.getLlmModel();
    await refreshDictionary();
  }

  Future<void> _initializeLinuxKeyboardAccess() async {
    final hasPreference = SettingsStore.hasLinuxKeyboardAccessPreference();
    if (!hasPreference) {
      if (!await InputAccess.isReadable()) return;
      await _startKeyboardWatcher();
      if (_keyboardWatcher != null) {
        await SettingsStore.setLinuxKeyboardAccess(true);
      }
      return;
    }
    if (!SettingsStore.getLinuxKeyboardAccess()) return;
    if (await InputAccess.isReadable()) {
      await _startKeyboardWatcher();
    } else {
      await SettingsStore.setLinuxKeyboardAccess(false);
    }
  }

  Future<void> _startKeyboardWatcher() async {
    if (_keyboardWatcher != null) return;
    final watcher = await KeyboardWatcher.start(
      HotkeySpec.fromSettings(SettingsStore.getHotkey()),
    );
    if (watcher == null) {
      await SettingsStore.setLinuxKeyboardAccess(false);
      _setStatus(
        'Keyboard access unavailable. Hold-to-talk and Escape are off.',
        alert: true,
      );
      return;
    }
    _keyboardWatcher = watcher;
    watcher.events.listen((event) {
      if (event.isHotkey) {
        if (event.isDown) {
          _onKeyDown();
        } else {
          _handleHotkeyRelease();
        }
      } else if (event.keyCode == 1 && event.isDown) {
        _handleEscape(event.controlPressed);
      }
    });
  }

  void _watchEscapeWhileDictating() {
    if (!Platform.isLinux) return;
    if ((_state != DictationState.idle && _state != DictationState.starting) ||
        _startInFlight) {
      _keyboardWatcher?.watchEscape();
    } else {
      _keyboardWatcher?.unwatchEscape();
    }
  }

  void _onKeyDown() {
    if (Platform.isLinux && _keyboardWatcher == null) {
      _lockedRecording = true;
      unawaited(_startDictation());
      return;
    }
    if (_hotkeyDown) return;
    _hotkeyDown = true;
    _hotkeyPressedAt = DateTime.now();
    _releasePending = false;
    if (!Platform.isLinux || _keyboardWatcher != null) {
      _handleGesturePress();
    }

    if (Platform.isWindows) {
      _hotkeyReleaseWatcher = Timer.periodic(const Duration(milliseconds: 8), (
        _,
      ) {
        if (!hotkeyService.isCurrentHotkeyHeld()) _handleHotkeyRelease();
      });
    }
  }

  void _onKeyUp() {
    if (Platform.isWindows) _handleHotkeyRelease();
  }

  void _handleHotkeyRelease() {
    if (!_hotkeyDown) return;
    _hotkeyDown = false;
    _hotkeyReleaseWatcher?.cancel();
    _hotkeyReleaseWatcher = null;

    final releasedAt = DateTime.now();
    final pressedAt = _hotkeyPressedAt ?? releasedAt;
    _hotkeyPressedAt = null;
    if (_lockedRecording) return;

    _gestureTimer?.cancel();
    if (HotkeyGesture.isHold(pressedAt: pressedAt, releasedAt: releasedAt)) {
      if (_startInFlight || _pendingDictationStart) {
        _releasePending = true;
      } else if (_state == DictationState.listening) {
        unawaited(_stopDictation());
      }
      return;
    }

    // A tap captures only up to the window it fell inside, so the release that
    // lands early still ends the capture rather than being ignored.
    _gestureTimer = Timer(HotkeyGesture.doublePressWindow, () {
      if (_lockedRecording) return;
      if (_startInFlight) {
        _releasePending = true;
      } else if (_state == DictationState.listening) {
        unawaited(_stopDictation());
      }
    });
  }

  void _handleGesturePress() {
    final action = HotkeyGesture.onPress(
      state: switch (_state) {
        DictationState.idle ||
        DictationState.starting => HotkeyGestureState.idle,
        DictationState.listening => HotkeyGestureState.listening,
        DictationState.processing => HotkeyGestureState.processing,
      },
      locked: _lockedRecording,
    );
    switch (action) {
      case HotkeyGestureAction.start:
        if (_startInFlight || _stopInFlight) return;
        _lockedRecording = false;
        unawaited(_startDictation());
        break;
      case HotkeyGestureAction.stop:
        _lockedRecording = false;
        _gestureTimer?.cancel();
        unawaited(_stopDictation());
        break;
      case HotkeyGestureAction.cancel:
        unawaited(cancelDictation());
        break;
      case HotkeyGestureAction.ignore:
        break;
    }
  }

  void _handleEscape(bool controlPressed) {
    // Escape is the documented way out of the copy card, so it must dismiss
    // the card rather than also arming the triple-press model unload.
    if (!controlPressed && _copyCardShowing) {
      _dismissCopyCard();
      return;
    }
    if (controlPressed) {
      _escapeTimer?.cancel();
      _escapePresses = 0;
      _controlEscapePresses++;
      _controlEscapeTimer?.cancel();
      _controlEscapeTimer = Timer(const Duration(seconds: 2), () {
        _controlEscapePresses = 0;
      });
      if (_controlEscapePresses >= 2) {
        _controlEscapePresses = 0;
        _controlEscapeTimer?.cancel();
        unawaited(refreshSpeechModel());
      }
      return;
    }
    _controlEscapeTimer?.cancel();
    _controlEscapePresses = 0;
    _escapePresses++;
    _escapeTimer?.cancel();
    if (_state != DictationState.idle || _startInFlight) {
      unawaited(cancelDictation());
    }
    _escapeTimer = Timer(const Duration(milliseconds: 700), () {
      _escapePresses = 0;
    });
    if (_escapePresses >= 3) {
      _escapePresses = 0;
      _escapeTimer?.cancel();
      _escapeTimer = null;
      if (_state == DictationState.idle) unawaited(_unloadSpeechModel());
    }
  }

  void _onEscapePress() => _handleEscape(false);

  void _onControlEscapePress() => _handleEscape(true);

  Future<void> _unloadSpeechModel() async {
    if (_state != DictationState.idle || _startInFlight) {
      await cancelDictation();
    }
    _speechModelExplicitlyUnloaded = true;
    _modelLoadStarted = false;
    final operation = _speechModelOperation.then((_) async {
      if (!_speechModelExplicitlyUnloaded) return;
      await sttPipeline.unloadModel();
    });
    _speechModelOperation = operation.catchError((Object error) {
      debugPrint('Speech model unload failed: $error');
    });
    await _speechModelOperation;
    _setStatus('Speech model unloaded');
  }

  Future<void> refreshDictionary() async {
    final dictionary = DictionaryStore.getAll();
    dictationPipeline.setDictionary(dictionary);
    final vocabulary = <String>[];
    for (final entry in dictionary) {
      if (entry['enabled'] != true) continue;
      vocabulary.add((entry['replacement'] ?? '').toString());
      vocabulary.add((entry['word'] ?? '').toString());
      final aliases = entry['aliases'];
      if (aliases is Iterable) {
        vocabulary.addAll(aliases.map((alias) => alias.toString()));
      }
    }
    await sttPipeline.setVocabulary(vocabulary);
  }

  Future<void> bootstrap() async {
    await init();
    unawaited(_initializeLinuxKeyboardAccess());
    await Future.wait([refreshSpeechModel(), refreshCleanupModel()]);
  }

  void loadModelsInBackground() {
    if (Platform.isLinux) unawaited(_initializeLinuxKeyboardAccess());
    if (!_modelLoadStarted && !sttPipeline.isInitialized) {
      unawaited(refreshSpeechModel());
    }
    unawaited(refreshCleanupModel());
  }

  /// Sends the bubble back to its idle chip after the user pressed Escape on
  /// the copy card.
  void _dismissCopyCard() {
    _copyCardShowing = false;
    _copyFallbackText = null;
    DesktopBubbleService.instance.dismissCopyCard();
  }

  void toggleDictation() {
    switch (_state) {
      case DictationState.idle:
        _lockedRecording = true;
        unawaited(_startDictation());
        break;
      case DictationState.starting:
        if (_pendingDictationStart && !_startInFlight) {
          _pendingDictationStart = false;
          _lockedRecording = false;
          _setStatus('Dictation cancelled');
          _setState(DictationState.idle);
        }
        break;
      case DictationState.listening:
        _lockedRecording = false;
        _gestureTimer?.cancel();
        unawaited(_stopDictation());
        break;
      case DictationState.processing:
        unawaited(cancelDictation());
        break;
    }
  }

  void toggleFromDesktopShortcut() {
    if (Platform.isLinux && _keyboardWatcher != null) return;
    toggleDictation();
  }

  Future<void> enableLinuxKeyboardAccess() async {
    var readable = await InputAccess.isReadable();
    if (!readable) {
      final context = appNavigatorKey.currentContext;
      if (context == null) return;
      final granted = await requestInputAccess(context);
      if (!granted) return;
      readable = await InputAccess.isReadable();
      if (!readable) {
        _setStatus('Restart the app to apply keyboard access');
        return;
      }
    }
    await SettingsStore.setLinuxKeyboardAccess(true);
    await _keyboardWatcher?.dispose();
    _keyboardWatcher = null;
    await _startKeyboardWatcher();
  }

  Future<void> disableLinuxKeyboardAccess() async {
    await SettingsStore.setLinuxKeyboardAccess(false);
    await _keyboardWatcher?.dispose();
    _keyboardWatcher = null;
  }

  Future<void> cancelDictation() async {
    _dictationGeneration++;
    _discardProcessing = true;
    if (_state == DictationState.idle && !_startInFlight) {
      _pendingDictationStart = false;
      _finishPronunciationCapture(null);
      return;
    }
    _pendingDictationStart = false;
    _lockedRecording = false;
    _releasePending = false;
    _copyCardShowing = false;
    _hotkeyDown = false;
    _hotkeyPressedAt = null;
    _hotkeyReleaseWatcher?.cancel();
    _hotkeyReleaseWatcher = null;
    _gestureTimer?.cancel();
    _escapeTimer?.cancel();
    _controlEscapeTimer?.cancel();
    _setStatus('Dictation cancelled');
    _setState(DictationState.idle);
    try {
      await sttPipeline.cancel();
    } finally {
      await _resumeMediaIfNeeded();
      _finishPronunciationCapture(null);
    }
  }

  Future<bool> reloadHotkey() async {
    if (Platform.isLinux && _keyboardWatcher != null) {
      _keyboardWatcher!.updateSpec(
        HotkeySpec.fromSettings(SettingsStore.getHotkey()),
      );
      return true;
    }
    return hotkeyService.reloadFromSettings();
  }

  /// Captures one short hotkey dictation for a dictionary entry. The result is
  /// deliberately not inserted or added to normal history.
  Future<String?> capturePronunciation() {
    final existing = _pronunciationCapture;
    if (existing != null) return existing.future;
    if (!sttPipeline.isInitialized) {
      _setStatus('Speech model missing', alert: true);
      return Future<String?>.value(null);
    }

    final capture = Completer<String?>();
    _pronunciationCapture = capture;
    _setStatus('Press the hotkey, say the pronunciation, then release.');
    return capture.future;
  }

  void cancelPronunciationCapture() {
    if (_pronunciationCapture != null &&
        (_state == DictationState.listening ||
            _state == DictationState.processing)) {
      _discardNextTranscription = true;
    }
    _finishPronunciationCapture(null);
  }

  void _finishPronunciationCapture(String? text) {
    final capture = _pronunciationCapture;
    if (capture == null) return;
    _pronunciationCapture = null;
    if (!capture.isCompleted) capture.complete(text);
  }

  Future<void> _startDictation() async {
    if (_startInFlight) {
      if (!_hotkeyDown) _releasePending = true;
      return;
    }
    if (_pendingDictationStart &&
        sttPipeline.state != SttPipelineState.listening) {
      _pendingDictationStart = false;
      _lockedRecording = false;
      _setStatus('Dictation cancelled');
      unawaited(sttPipeline.cancel());
      _setState(DictationState.idle);
      return;
    }
    if (_stopInFlight) {
      _releasePending = true;
      return;
    }
    _discardProcessing = false;
    _copyCardShowing = false;
    if (!sttPipeline.isInitialized && _speechModelExplicitlyUnloaded) {
      _setStatus('Speech model unloaded — press Ctrl+Escape twice to reload');
      _setState(DictationState.idle);
      return;
    }
    if (!sttPipeline.isInitialized) {
      _pendingDictationStart = true;
      if (!_modelLoadStarted) loadModelsInBackground();
    }
    // A second press arriving mid-start must not open two recorders on the same
    // device; the state guard above is the only thing standing between them.
    if (_startInFlight) return;
    _startInFlight = true;
    _setStatus('Starting microphone...');
    _setState(DictationState.starting);
    try {
      unawaited(_ensureTypingAccess());
      textInjector.captureFocus();
      _typingTargetPresent = textInjector.hasTypingTarget;
      await sttPipeline.start();
      _pendingDictationStart = false;
      if (sttPipeline.state == SttPipelineState.listening) {
        _setStatus('Listening for speech...');
      }
      if (_state == DictationState.listening) {
        final generation = _dictationGeneration;
        final paused = await _mediaControlService.pauseIfPlaying();
        if (generation == _dictationGeneration &&
            _state == DictationState.listening) {
          _mediaWasPaused = paused;
        } else if (paused) {
          await _mediaControlService.resumeIfPausedByStraight();
        }
      } else {
        await _resumeMediaIfNeeded();
      }
    } catch (error) {
      debugPrint('Recorder start failed: $error');
      _setStatus(
        error.toString().contains('Microphone permission denied')
            ? 'Microphone permission denied'
            : 'Microphone did not start — try again',
        alert: true,
      );
      _setState(DictationState.idle);
      await _resumeMediaIfNeeded();
    } finally {
      _startInFlight = false;
      _watchEscapeWhileDictating();
      if (_releasePending) {
        _releasePending = false;
        if (!_lockedRecording && _state == DictationState.listening) {
          unawaited(_stopDictation());
        }
      }
    }
  }

  /// The accessibility switch that lets Straight type can be turned off after
  /// setup (or by a system update). Check it before each dictation and offer
  /// to put it back rather than silently falling back to the clipboard.
  Future<void> _ensureTypingAccess() async {
    if (!Platform.isLinux) return;
    final enabled = await TypingAccess.isEnabled();
    if (enabled != false) return;
    final context = appNavigatorKey.currentContext;
    if (context == null) return;
    final restored = await requestTypingAccess(context);
    if (restored) {
      _setStatus('Typing is on again');
    } else {
      _setStatus('Typing is off — words will be copied to the clipboard');
    }
  }

  Future<void> _stopDictation() async {
    if (_stopInFlight) return;
    _stopInFlight = true;
    _gestureTimer?.cancel();
    _gestureTimer = null;
    try {
      await sttPipeline.stop();
      _setState(DictationState.idle);
    } catch (error) {
      debugPrint('Stop failed: $error');
      _setStatus('Dictation stopped', alert: true);
      _setState(DictationState.idle);
    } finally {
      _stopInFlight = false;
      await _resumeMediaIfNeeded();
      if (_releasePending) {
        _releasePending = false;
        if (!_hotkeyDown) unawaited(_startDictation());
      }
    }
  }

  Future<void> _resumeMediaIfNeeded() async {
    if (!_mediaWasPaused) return;
    _mediaWasPaused = false;
    await _mediaControlService.resumeIfPausedByStraight();
  }

  Future<void> _onTranscription(String rawText) async {
    final generation = _dictationGeneration;
    if (_discardProcessing || _state == DictationState.idle) return;
    if (_pronunciationCapture != null) {
      _finishPronunciationCapture(rawText);
      _setStatus('Pronunciation captured');
      _setState(DictationState.idle);
      return;
    }

    if (_discardNextTranscription) {
      _discardNextTranscription = false;
      _setStatus('Pronunciation capture cancelled');
      _setState(DictationState.idle);
      return;
    }

    _setState(DictationState.processing);
    try {
      // The app executable is only used to select a locally stored vocabulary
      // profile. Straight never reads window contents or monitors typing.
      final activeApp = _activeAppService.foregroundExecutable();
      if (activeApp != null && activeApp.toLowerCase() != 'straight.exe') {
        _lastActiveApp = activeApp;
      }
      final profile = SettingsStore.getAutomaticProfileSwitching()
          ? WorkProfileStore.findForExecutable(_lastActiveApp)
          : null;
      dictationPipeline.setDictionary(
        DictionaryStore.getForProfile(profile?['id']?.toString()),
      );

      final pauseDuration = sttPipeline.lastPauseDurationMs;
      final cleaned = _cleanupModelReady
          ? await dictationPipeline.processWithLlm(
              rawText,
              pauseDurationMs: pauseDuration,
            )
          : dictationPipeline.process(rawText, pauseDurationMs: pauseDuration);
      if (_discardProcessing || generation != _dictationGeneration) return;
      final organizedText = await _pythonTextOrganizer.organize(cleaned.text);
      if (_discardProcessing || generation != _dictationGeneration) return;

      // With no field and no window focused there is nowhere to type, so the
      // transcript goes to the bubble's copy card instead of being guessed at
      // a random window.
      final hadTypingTarget = _typingTargetPresent;
      final inserted = hadTypingTarget
          ? await textInjector.inject(organizedText)
          : false;
      if (_discardProcessing || generation != _dictationGeneration) return;
      if (!inserted && organizedText.trim().isNotEmpty) {
        _copyFallbackText = organizedText;
        _copyCardShowing = true;
      }

      await HistoryStore.addEntry({
        'text': rawText,
        'appliedText': organizedText,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'app': _lastActiveApp ?? '',
        'profileId': profile?['id'] ?? '',
      });

      if (_copyCardShowing) {
        _setStatus(
          hadTypingTarget
              ? 'Could not type — copied to clipboard'
              : 'No text field focused — copy it from the bubble',
        );
      } else {
        _setStatus('Text inserted');
      }
    } catch (error) {
      debugPrint('Dictation processing failed: $error');
      _setStatus('Dictation failed — try again', alert: true);
    } finally {
      if (generation == _dictationGeneration) {
        _setState(DictationState.idle);
      }
    }
  }

  String _devWhisperPath(String modelId) {
    switch (modelId) {
      case 'whisper-small':
        return 'models${Platform.pathSeparator}whisper${Platform.pathSeparator}ggml-small.bin';
      case 'whisper-medium':
        return 'models${Platform.pathSeparator}whisper${Platform.pathSeparator}ggml-medium.bin';
      case 'whisper-base':
      default:
        return 'models${Platform.pathSeparator}whisper${Platform.pathSeparator}ggml-base.bin';
    }
  }

  String _devQwenPath() =>
      'models${Platform.pathSeparator}qwen${Platform.pathSeparator}Qwen3-ASR-0.6B';

  String _devMoonshinePath(String modelId) {
    final modelName = modelId == 'moonshine-medium-streaming-en'
        ? 'medium-streaming-en'
        : 'small-streaming-en';
    return 'models${Platform.pathSeparator}moonshine${Platform.pathSeparator}$modelName';
  }

  Future<String?> _findDevPath(
    String relativePath, {
    required bool directory,
  }) async {
    final roots = <Directory>[
      Directory.current,
      File(Platform.resolvedExecutable).parent,
    ];

    for (final root in roots) {
      var dir = root;
      for (var i = 0; i < 8; i++) {
        final path = '${dir.path}${Platform.pathSeparator}$relativePath';
        final exists = directory
            ? await Directory(path).exists()
            : await File(path).exists();
        if (exists) return path;

        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }

    return null;
  }

  Future<String> _resolveSpeechModelPath(String modelId) async {
    // Try dev-tree path first
    if (modelId == 'qwen3-asr-0.6b') {
      final devQwen = await _findDevPath(_devQwenPath(), directory: true);
      if (devQwen != null) return devQwen;
    } else if (modelId == 'moonshine-small-streaming-en' ||
        modelId == 'moonshine-medium-streaming-en') {
      final devMoonshine = await _findDevPath(
        _devMoonshinePath(modelId),
        directory: true,
      );
      if (devMoonshine != null) return devMoonshine;
    } else {
      final devWhisper = await _findDevPath(
        _devWhisperPath(modelId),
        directory: false,
      );
      if (devWhisper != null) return devWhisper;
    }

    // Fall back to app data directory
    final appDir = await getApplicationSupportDirectory();
    final modelsDir = Directory(
      '${appDir.path}${Platform.pathSeparator}models',
    );
    final whisperDir = Directory(
      '${modelsDir.path}${Platform.pathSeparator}whisper',
    );
    final qwenDir = Directory('${modelsDir.path}${Platform.pathSeparator}qwen');
    final moonshineDir = Directory(
      '${modelsDir.path}${Platform.pathSeparator}moonshine${Platform.pathSeparator}${modelId == 'moonshine-medium-streaming-en' ? 'medium-streaming-en' : 'small-streaming-en'}',
    );

    switch (modelId) {
      case 'whisper-small':
        return '${whisperDir.path}${Platform.pathSeparator}ggml-small.bin';
      case 'whisper-medium':
        return '${whisperDir.path}${Platform.pathSeparator}ggml-medium.bin';
      case 'qwen3-asr-0.6b':
        return '${qwenDir.path}${Platform.pathSeparator}Qwen3-ASR-0.6B';
      case 'moonshine-small-streaming-en':
      case 'moonshine-medium-streaming-en':
        return moonshineDir.path;
      case 'whisper-base':
      default:
        return '${whisperDir.path}${Platform.pathSeparator}ggml-base.bin';
    }
  }

  Future<void> refreshSpeechModel() async {
    _selectedSttModel = SettingsStore.getSttModel();
    _selectedLlmModel = SettingsStore.getLlmModel();
    _speechModelExplicitlyUnloaded = false;
    _modelLoadStarted = true;
    _setStatus('Loading speech model...');

    final modelPath = await _resolveSpeechModelPath(_selectedSttModel);
    final modelExists =
        _selectedSttModel == 'qwen3-asr-0.6b' ||
            _selectedSttModel == 'moonshine-small-streaming-en' ||
            _selectedSttModel == 'moonshine-medium-streaming-en'
        ? await Directory(modelPath).exists()
        : await File(modelPath).exists();
    if (!modelExists) {
      _setStatus('Speech model missing: $_selectedSttModel', alert: true);
      _modelLoadStarted = false;
      _pendingDictationStart = false;
      _lockedRecording = false;
      if (_state == DictationState.starting) _setState(DictationState.idle);
      return;
    }

    final operation = _speechModelOperation.then((_) async {
      if (_speechModelExplicitlyUnloaded) {
        _modelLoadStarted = false;
        return;
      }
      try {
        if (sttPipeline.isInitialized &&
            (_state == DictationState.listening ||
                _state == DictationState.processing ||
                _startInFlight)) {
          await cancelDictation();
        }
        if (_pendingDictationStart && !sttPipeline.isInitialized) {
          await sttPipeline.stop();
        }
        if (sttPipeline.isInitialized) await sttPipeline.unloadModel();
        await sttPipeline.init(modelPath);
        if (_pendingDictationStart &&
            sttPipeline.state == SttPipelineState.processing) {
          _pendingDictationStart = false;
          _lockedRecording = false;
        }
        await refreshDictionary();
        _setStatus(
          _hotkeyRegistered
              ? 'Ready to dictate'
              : 'Hotkey unavailable. Choose another shortcut in Settings.',
          alert: !_hotkeyRegistered,
        );
        if (_pendingDictationStart) {
          _pendingDictationStart = false;
          unawaited(_startDictation());
        }
      } catch (error) {
        _setStatus('Could not load speech model', alert: true);
        _pendingDictationStart = false;
        _lockedRecording = false;
        if (_state == DictationState.starting) _setState(DictationState.idle);
        debugPrint('Model load error: $error');
      } finally {
        _modelLoadStarted = false;
      }
    });
    _speechModelOperation = operation;
    await operation;
  }

  Future<String?> _resolveCleanupModelPath(String modelId) async {
    if (modelId == 'none') return null;

    final gaufFile = 'qwen2.5-0.5b-instruct-q4_k_m.gguf';
    // Try dev-tree path first
    final devGauf = await _findDevPath(
      'models${Platform.pathSeparator}qwen${Platform.pathSeparator}$gaufFile',
      directory: false,
    );
    if (devGauf != null) {
      return devGauf;
    }

    // Fall back to app data directory
    final appDir = await getApplicationSupportDirectory();
    final modelsDir = Directory(
      '${appDir.path}${Platform.pathSeparator}models',
    );
    final qwenDir = Directory('${modelsDir.path}${Platform.pathSeparator}qwen');

    switch (modelId) {
      case 'qwen2.5-0.5b':
        return '${qwenDir.path}${Platform.pathSeparator}$gaufFile';
      case 'qwen2.5-1.5b':
        return '${qwenDir.path}${Platform.pathSeparator}qwen2.5-1.5b-instruct-q4_k_m.gguf';
      default:
        return null;
    }
  }

  Future<void> refreshCleanupModel() async {
    _selectedLlmModel = SettingsStore.getLlmModel();
    final modelPath = await _resolveCleanupModelPath(_selectedLlmModel);

    if (modelPath == null) {
      _cleanupModelReady = false;
      dictationPipeline.setLlmEngine(null);
      unawaited(_qwenEngine.dispose());
      return;
    }

    final file = File(modelPath);
    if (!await file.exists()) {
      _cleanupModelReady = false;
      dictationPipeline.setLlmEngine(null);
      unawaited(_qwenEngine.dispose());
      return;
    }

    try {
      if (_cleanupModelReady) {
        await _qwenEngine.dispose();
      }
      await _qwenEngine.init(modelPath);
      dictationPipeline.setLlmEngine(_qwenEngine);
      _cleanupModelReady = true;
    } catch (e) {
      _cleanupModelReady = false;
      dictationPipeline.setLlmEngine(null);
      unawaited(_qwenEngine.dispose());
      debugPrint('Cleanup model load error: $e');
    }
  }

  @override
  void dispose() {
    _hotkeyReleaseWatcher?.cancel();
    _gestureTimer?.cancel();
    _escapeTimer?.cancel();
    _controlEscapeTimer?.cancel();
    _keyboardWatcher?.dispose();
    unawaited(_resumeMediaIfNeeded());
    _finishPronunciationCapture(null);
    hotkeyService.dispose();
    unawaited(sttPipeline.dispose());
    unawaited(_qwenEngine.dispose());
    super.dispose();
  }
}
