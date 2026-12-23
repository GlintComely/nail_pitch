import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/theme/acoustic_theme.dart';

/// Paints a pre-rendered waterfall spectrogram [ui.Image] aligned with the
/// upper FFT spectrum's logarithmic frequency axis, plus a dB color scale gutter.
class SpectrogramPainter extends CustomPainter {
  SpectrogramPainter({
    required this.image,
    required this.palette,
    this.leftGutter = 40.0,
    this.minDb = -120.0,
    this.maxDb = 0.0,
  });

  final ui.Image? image;
  final AcousticPalette palette;
  final double leftGutter;
  final double minDb;
  final double maxDb;

  @override
  void paint(Canvas canvas, Size size) {
    final plotLeft = leftGutter;
    final plotWidth = math.max(1.0, size.width - plotLeft - 8.0);
    final plotRect = Rect.fromLTWH(plotLeft, 0, plotWidth, size.height);

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = palette.isDark ? const Color(0xFF040507) : palette.canvasBackground,
    );

    final img = image;
    if (img != null) {
      canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        plotRect,
        Paint()..filterQuality = FilterQuality.low,
      );
    }

    // Vertical dB color legend along the left gutter (matching Spectroid).
    const steps = 6;
    for (int i = 0; i <= steps; i++) {
      final frac = i / steps;
      final db = maxDb - frac * (maxDb - minDb);
      final y = frac * (size.height - 12);
      final norm = (1.0 - frac).clamp(0.0, 1.0);
      final color = db == maxDb ? palette.textSecondary : palette.sampleSpectrogram(norm);
      final label = db == minDb ? 'dB' : db.toInt().toString();
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: i == 0 ? palette.textSecondary : color,
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(plotLeft - tp.width - 5, y));
    }

    canvas.drawRect(
      plotRect,
      Paint()
        ..color = palette.dividerColor.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
  }

  @override
  bool shouldRepaint(covariant SpectrogramPainter oldDelegate) {
    return oldDelegate.image != image || oldDelegate.palette != palette;
  }
}
