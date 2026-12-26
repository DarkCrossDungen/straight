import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:straight/features/bubble/waveform_painter.dart';
import 'package:window_manager/window_manager.dart';

Future<void> runDesktopBubble(int port) async {
  await windowManager.ensureInitialized();
  // The window is a transparent canvas a little larger than the biggest chip,
  // so the pill can grow and shrink smoothly inside it.
  final initialSize = Platform.isLinux
      ? _BubbleChrome.linuxCanvasSize
      : _BubbleChrome.windowSize;
  final options = WindowOptions(
    size: initialSize,
    backgroundColor: Colors.transparent,
    skipTaskbar: true,
    titleBarStyle: TitleBarStyle.hidden,
    windowButtonVisibility: false,
  );
  unawaited(
    windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setAlwaysOnTop(true);
      await windowManager.setPreventClose(true);
      // Geometry hints read the GdkWindow, which only exists once the window is
      // realized, so the chip shows first and is pinned right after.
      await windowManager.show();
      await _lockSize(initialSize);
      await _placeAtBottomCenter(initialSize);
    }),
  );
  runApp(_DesktopBubbleApp(port: port));
}

/// On Linux the native window *is* the chip. A compositor that negotiates the
/// size would stretch an 18px pill back to Flutter's 720p default, so min and
/// max are pinned to the same value. The pins must follow every resize or they
/// would clamp the transcript card shut.
Future<void> _lockSize(Size size) async {
  await windowManager.setMinimumSize(size);
  await windowManager.setMaximumSize(size);
  await windowManager.setSize(size);
}

Future<void> _placeAtBottomCenter(Size size) async {
  final bounds = await _visibleBounds();
  await windowManager.setPosition(
    Offset(
      bounds.left + (bounds.width - size.width) / 2,
      bounds.bottom - size.height - _BubbleChrome.edgeGap,
    ),
  );
}

Future<Rect> _visibleBounds() async {
  final display = await screenRetriever.getPrimaryDisplay();
  final origin = display.visiblePosition ?? Offset.zero;
  final size = display.visibleSize ?? display.size;
  return origin & size;
}

enum _BubblePhase {
  idle,
  starting,
  listening,
  processing,
  copyFallback,
  notice,
}

class _BubbleChrome {
  // The native host stays at the largest visual size from startup. Windows
  // transparent popup windows can clip Flutter content when resized between a
  // small pill and a transcript card during dictation.
  static const windowSize = Size(420, 148);
  static const idleVisualSize = Size(44, 8);
  static const listeningVisualSize = Size(84, 36);
  static const processingVisualSize = Size(60, 14);
  static const edgeGap = 16.0;

  // At rest the chip is a slim glass capsule; after 5 idle seconds it thins to
  // a hairline. Listening bulges to a solid black pill with a live waveform.
  static const linuxCanvasSize = Size(120, 48);
  static const linuxIdleSize = Size(46, 14);
  static const linuxShrunkSize = Size(44, 14);
  static const linuxListeningSize = Size(108, 40);
  static const linuxProcessingSize = Size(76, 28);
  static const linuxCopySize = Size(340, 130);
  static const linuxNoticeSize = Size(340, 70);

  static const idleOpacity = 0.55;
  static const shrunkOpacity = 0.40;
  static const activeOpacity = 0.94;
  static const morph = Duration(milliseconds: 250);

  static const surface = Color(0xFF1C1C1E);
  static const activeSurface = Color(0xFF0A0A0A);
  static const copySurface = Color(0xFF16161A);
  static const accent = Color(0xFFFF6C4C);
}

class _DesktopBubbleApp extends StatelessWidget {
  const _DesktopBubbleApp({required this.port});

  final int port;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: _BubbleChrome.accent),
        useMaterial3: true,
        fontFamily: 'Figtree',
      ),
      home: _DesktopBubble(port: port),
    );
  }
}

class _DesktopBubble extends StatefulWidget {
  const _DesktopBubble({required this.port});

  final int port;

  @override
  State<_DesktopBubble> createState() => _DesktopBubbleState();
}

class _DesktopBubbleState extends State<_DesktopBubble>
    with TickerProviderStateMixin {
  late final AnimationController _motion;
  late final AnimationController _copyCountdown;
  _BubblePhase _phase = _BubblePhase.idle;
  String? _copyText;
  String? _noticeText;
  Timer? _noticeTimer;
  Socket? _socket;
  double _speechLevel = 0;
  bool _copyConfirmed = false;
  bool _copyCollapsing = false;
  bool _shrunk = false;
  Timer? _shrinkTimer;

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1180),
    )..repeat();
    _copyCountdown =
        AnimationController(vsync: this, duration: const Duration(seconds: 5))
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed) {
              unawaited(_dismissCopy());
            }
          });
    unawaited(_registerCommands());
  }

  @override
  void dispose() {
    _motion.dispose();
    _copyCountdown.dispose();
    _noticeTimer?.cancel();
    _shrinkTimer?.cancel();
    _socket?.destroy();
    super.dispose();
  }

  Future<void> _registerCommands() async {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      widget.port,
    );
    _socket = socket;
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            final data = jsonDecode(line) as Map<String, dynamic>;
            switch (data['method'] as String?) {
              case 'state':
                final value = data['value'] as String? ?? 'idle';
                _setPhase(switch (value) {
                  'starting' => _BubblePhase.starting,
                  'listening' => _BubblePhase.listening,
                  'processing' => _BubblePhase.processing,
                  _ => _BubblePhase.idle,
                });
              case 'copy':
                final text = data['text'] as String?;
                if (text != null && text.trim().isNotEmpty) _showCopy(text);
              case 'notice':
                final text = data['text'] as String?;
                if (text != null && text.trim().isNotEmpty) _showNotice(text);
              case 'level':
                final value = (data['value'] as num?)?.toDouble();
                if (value != null &&
                    mounted &&
                    _phase == _BubblePhase.listening) {
                  _cancelShrink();
                  setState(() => _speechLevel = value.clamp(0, 1).toDouble());
                }
              case 'hide':
                unawaited(windowManager.hide());
              case 'show':
                _showIdle();
            }
          },
          onDone: _quit,
          onError: (Object _) => _quit(),
        );
    _sendToMain('bubble_ready');
  }

  /// The main process owns this window. If its control socket closes, the
  /// bubble is an orphan and would keep covering the desktop.
  void _quit() {
    unawaited(windowManager.hide());
    exit(0);
  }

  void _sendToMain(String method, [Map<String, dynamic>? arguments]) {
    _socket?.write('${jsonEncode({'method': method, ...?arguments})}\n');
  }

  void _setPhase(_BubblePhase phase) {
    if (!mounted) return;
    _cancelShrink();
    final wasCopyFallback = _phase == _BubblePhase.copyFallback;
    _copyCountdown.stop();
    _noticeTimer?.cancel();
    setState(() {
      _phase = phase;
      _copyText = null;
      _noticeText = null;
      _copyConfirmed = false;
      _copyCollapsing = false;
      if (phase != _BubblePhase.listening) _speechLevel = 0;
    });
    unawaited(_resizeForPhase());
    if (phase == _BubblePhase.idle) {
      // Wispr Flow auto-shrinks the bubble after 5 seconds of inactivity so
      // it stays out of the way when no dictation is happening.
      _shrinkTimer = Timer(const Duration(seconds: 5), () {
        if (mounted && _phase == _BubblePhase.idle) {
          setState(() => _shrunk = true);
          unawaited(_resizeForPhase());
        }
      });
    }
    if (wasCopyFallback && phase != _BubblePhase.copyFallback) {
      unawaited(_placeAtBottomCenter(_windowSize));
      unawaited(windowManager.setOpacity(1));
    } else if (phase != _BubblePhase.copyFallback) {
      unawaited(_keepAboveOtherWindows());
    }
  }

  void _cancelShrink() {
    _shrinkTimer?.cancel();
    _shrinkTimer = null;
    if (_shrunk) {
      setState(() => _shrunk = false);
    }
  }

  Size get _visualSize => Platform.isLinux
      ? switch (_phase) {
          _BubblePhase.idle =>
            _shrunk
                ? _BubbleChrome.linuxShrunkSize
                : _BubbleChrome.linuxIdleSize,
          _BubblePhase.starting => _BubbleChrome.linuxListeningSize,
          _BubblePhase.listening => _BubbleChrome.linuxListeningSize,
          _BubblePhase.processing => _BubbleChrome.linuxProcessingSize,
          _BubblePhase.copyFallback => _BubbleChrome.linuxCopySize,
          _BubblePhase.notice => _BubbleChrome.linuxNoticeSize,
        }
      : switch (_phase) {
          _BubblePhase.idle => _BubbleChrome.idleVisualSize,
          _BubblePhase.starting => _BubbleChrome.listeningVisualSize,
          _BubblePhase.listening => _BubbleChrome.listeningVisualSize,
          _BubblePhase.processing => _BubbleChrome.processingVisualSize,
          _BubblePhase.copyFallback => _BubbleChrome.windowSize,
          _BubblePhase.notice => _BubbleChrome.windowSize,
        };

  /// Compact phases share one fixed canvas so the chip can morph inside it
  /// without the window jumping; only the cards need a bigger window.
  Size get _windowSize => switch (_phase) {
    _BubblePhase.copyFallback => _BubbleChrome.linuxCopySize,
    _BubblePhase.notice => _BubbleChrome.linuxNoticeSize,
    _ => _BubbleChrome.linuxCanvasSize,
  };

  Size? _appliedWindowSize;

  Future<void> _resizeForPhase() async {
    if (!Platform.isLinux) return;
    final size = _windowSize;
    if (size == _appliedWindowSize) return;
    _appliedWindowSize = size;
    await _lockSize(size);
    await _placeAtBottomCenter(size);
  }

  double get _chipOpacity => switch (_phase) {
    _BubblePhase.idle =>
      _shrunk ? _BubbleChrome.shrunkOpacity : _BubbleChrome.idleOpacity,
    _ => _BubbleChrome.activeOpacity,
  };

  void _showCopy(String text) {
    if (!mounted) return;
    setState(() {
      _phase = _BubblePhase.copyFallback;
      _copyText = text;
      _copyConfirmed = false;
      _copyCollapsing = false;
    });
    unawaited(_resizeForPhase());
    unawaited(windowManager.setOpacity(1));
    unawaited(_keepAboveOtherWindows());
    _copyCountdown.forward(from: 0);
  }

  void _showIdle() => _setPhase(_BubblePhase.idle);

  /// Failures used to be written to a status field no widget ever read, so a
  /// dead microphone looked exactly like a dead shortcut.
  void _showNotice(String text) {
    if (!mounted) return;
    _noticeTimer?.cancel();
    setState(() {
      _phase = _BubblePhase.notice;
      _noticeText = text;
    });
    unawaited(_resizeForPhase());
    unawaited(windowManager.setOpacity(1));
    unawaited(_keepAboveOtherWindows());
    _noticeTimer = Timer(const Duration(seconds: 7), () {
      if (mounted && _phase == _BubblePhase.notice) _showIdle();
    });
  }

  Future<void> _keepAboveOtherWindows() async {
    await windowManager.setAlwaysOnTop(true);
    // Re-showing would raise and focus the chip on some desktops, taking the
    // caret away from the app being dictated into.
    if (Platform.isLinux) return;
    await windowManager.show();
  }

  Future<void> _toggleDictation() async {
    if (_phase != _BubblePhase.copyFallback) {
      _sendToMain('toggle_dictation');
    }
  }

  Future<void> _openSettings() async => _sendToMain('show_settings');

  Future<void> _copyAndDismiss() async {
    final text = _copyText;
    if (text == null || _copyCollapsing) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copyConfirmed = true);
    await Future<void>.delayed(const Duration(milliseconds: 420));
    await _dismissCopy();
  }

  Future<void> _dismissCopy() async {
    if (!mounted || _phase != _BubblePhase.copyFallback || _copyCollapsing) {
      return;
    }
    _copyCountdown.stop();
    setState(() => _copyCollapsing = true);
    await Future<void>.delayed(const Duration(milliseconds: 320));
    if (mounted && _phase == _BubblePhase.copyFallback) _showIdle();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Align(
        alignment: Alignment.bottomCenter,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _toggleDictation,
          onSecondaryTap: _openSettings,
          child: AnimatedBuilder(
            animation: _motion,
            builder: (context, _) => switch (_phase) {
              _BubblePhase.idle => _idle(),
              _BubblePhase.starting => _starting(),
              _BubblePhase.listening => _listening(),
              _BubblePhase.processing => _processing(),
              _BubblePhase.copyFallback => _copyCard(),
              _BubblePhase.notice => _noticeCard(),
            },
          ),
        ),
      ),
    );
  }

  Widget _noticeCard() {
    final size = Platform.isLinux ? _visualSize : const Size(400, 62);
    return Container(
      width: size.width,
      height: size.height,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: _BubbleChrome.copySurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        _noticeText ?? '',
        textAlign: TextAlign.center,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontFamily: 'Figtree',
          color: Color(0xFFE3E3E3),
          fontSize: 12.5,
          height: 1.25,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _pill({
    required Size size,
    Widget child = const SizedBox.shrink(),
    Color surface = _BubbleChrome.surface,
    bool glass = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: AnimatedOpacity(
        opacity: _chipOpacity,
        duration: _BubbleChrome.morph,
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: _BubbleChrome.morph,
          curve: Curves.easeOutCubic,
          width: size.width,
          height: size.height,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(size.height / 2),
            // A hairline rim keeps the resting capsule legible on dark and
            // light wallpapers alike without adding visual weight.
            border: Border.all(
              color: Colors.white.withValues(alpha: glass ? 0.28 : 0.10),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _idle() => _pill(size: _visualSize, glass: true);

  Widget _starting() {
    return _pill(
      size: _visualSize,
      surface: _BubbleChrome.activeSurface,
      child: _wave(
        width: Platform.isLinux ? 44 : 36,
        height: Platform.isLinux ? 22 : 14,
        count: 3,
        range: 0.8,
        mode: _WaveMode.starting,
        color: _BubbleChrome.accent,
      ),
    );
  }

  Widget _listening() {
    return _pill(
      size: _visualSize,
      surface: _BubbleChrome.activeSurface,
      child: _wave(
        width: Platform.isLinux ? 80 : 54,
        height: Platform.isLinux ? 24 : 14,
        count: Platform.isLinux ? 9 : 7,
        range: 0.78,
        speechLevel: _speechLevel,
        mode: _WaveMode.speech,
      ),
    );
  }

  Widget _processing() {
    return _pill(
      size: _visualSize,
      child: _wave(
        width: Platform.isLinux ? 56 : 31,
        height: Platform.isLinux ? 8 : 5,
        count: 9,
        range: 0.04,
        opacity: 0.72,
        mode: _WaveMode.processing,
      ),
    );
  }

  Widget _wave({
    required double width,
    required double height,
    required int count,
    required double range,
    required _WaveMode mode,
    double opacity = 1,
    double speechLevel = 0,
    Color? color,
  }) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: WaveformPainter(
          amplitudes: _amplitudes(count, range, mode, speechLevel),
          color: (color ?? Colors.white).withValues(alpha: opacity),
        ),
      ),
    );
  }

  Widget _copyCard() {
    return AnimatedScale(
      scale: _copyCollapsing ? 0.11 : 1,
      alignment: Alignment.bottomCenter,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeInOutCubic,
      child: AnimatedOpacity(
        opacity: _copyCollapsing ? 0.18 : 1,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
        child: Container(
          width: _visualSize.width,
          height: _visualSize.height,
          decoration: BoxDecoration(
            color: _BubbleChrome.copySurface,
            borderRadius: BorderRadius.circular(24),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          padding: EdgeInsets.fromLTRB(18, 13, 18, Platform.isLinux ? 13 : 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.graphic_eq_rounded,
                    color: Colors.white70,
                    size: 16,
                  ),
                  const SizedBox(width: 9),
                  const Expanded(
                    child: Text(
                      'No text field focused',
                      style: TextStyle(
                        fontFamily: 'Figtree',
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: IconButton(
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                      tooltip: 'Dismiss (Esc)',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.white.withValues(alpha: 0.10),
                        padding: EdgeInsets.zero,
                      ),
                      onPressed: _dismissCopy,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Expanded(
                child: Text(
                  _copyText ?? '',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Figtree',
                    color: Color(0xFFE3E3E3),
                    fontSize: 15,
                    height: 1.28,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomRight,
                child: TextButton.icon(
                  onPressed: _copyAndDismiss,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: const Color(0xFF949494),
                    minimumSize: const Size(64, 33),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    child: Icon(
                      _copyConfirmed ? Icons.check_rounded : Icons.copy_rounded,
                      key: ValueKey(_copyConfirmed),
                      size: 15,
                    ),
                  ),
                  label: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    child: Text(
                      _copyConfirmed ? 'Copied' : 'Copy',
                      key: ValueKey(_copyConfirmed),
                      style: const TextStyle(
                        fontFamily: 'Figtree',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Voice level, eased so the bars breathe with the speaker instead of
  /// snapping on every jump in input volume.
  double _level = 0;

  List<double> _amplitudes(
    int count,
    double range,
    _WaveMode mode,
    double speechLevel,
  ) {
    final wanted = mode == _WaveMode.speech ? speechLevel : 0;
    // Fast on the way up, slow on the way down: bars that collapse the instant a
    // word ends read as a glitch rather than as somebody speaking.
    _level += (wanted - _level) * (wanted > _level ? 0.42 : 0.14);
    final t = _motion.value * math.pi * 2;
    final voice = 0.22 + _level * 1.35;
    return List<double>.generate(count, (index) {
      // Mirrored about the centre bar, the way a level meter actually sits.
      final mirrored = math.min(index, count - 1 - index);
      final centerBias = 1 - mirrored / count;
      final drift = math.sin(t * 1.3 + mirrored * 0.55) * 0.5 + 0.5;
      return switch (mode) {
        _WaveMode.idle => 0.16 + drift * range,
        _WaveMode.starting =>
          0.38 + math.sin(t * 2.2 + index * 1.1).abs() * 0.55,
        _WaveMode.speech =>
          _level <= 0.02
              ? (0.18 + centerBias * 0.26) * (0.85 + drift * 0.15)
              : (voice * (0.34 + centerBias * 0.66) * (0.55 + drift * 0.45)).clamp(0.20, 1.0),
        _WaveMode.processing => 0.16 + drift * range + centerBias * 0.05,
      };
    });
  }
}

enum _WaveMode { idle, starting, speech, processing }
