import 'dart:math' as math;
import 'package:flutter/material.dart';

class WaveformPainter extends CustomPainter {
  final List<double> amplitudes;
  final Color color;

  WaveformPainter({required this.amplitudes, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (amplitudes.isEmpty) return;
    final stroke = (size.width / (amplitudes.length * 2.2)).clamp(2.0, 3.4);
    final paint = Paint()
      ..color = color
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    final barWidth = size.width / (amplitudes.length * 2);
    for (var i = 0; i < amplitudes.length; i++) {
      final x = i * barWidth * 2 + barWidth / 2;
      final rawHeight = amplitudes[i] * size.height * 0.85;
      final height = math.max(stroke, rawHeight);
      canvas.drawLine(
        Offset(x, size.height / 2 - height / 2),
        Offset(x, size.height / 2 + height / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant WaveformPainter oldDelegate) => true;
}
