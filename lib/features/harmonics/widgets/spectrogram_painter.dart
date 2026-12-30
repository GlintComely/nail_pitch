import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/theme/acoustic_theme.dart';

/// Paints a pre-rendered waterfall spectrogram [ui.Image] aligned with the
/// upper FFT spectrum's logarithmic frequency axis, plus a dB color scale gutter.
class SpectrogramPainter extends CustomPainter {
  static const int _legendSteps = 6;
  static List<TextPainter>? _legendCache;
  static Object? _legendCachePreset;
  static double _legendMinDb = double.nan;
  static double _legendMaxDb = double.nan;

  static List<TextPainter> _getLegendPainters(
    AcousticPalette palette,
    double minDb,
    double maxDb,
  ) {
    if (_legendCache != null &&
        _legendCachePreset == palette.preset &&
        _legendMinDb == minDb &&
        _legendMaxDb == maxDb) {
      return _legendCache!;
    }
    _legendCachePreset = palette.preset;
    _legendMinDb = minDb;
    _legendMaxDb = maxDb;
    _legendCache = List<TextPainter>.generate(_legendSteps + 1, (i) {
      final frac = i / _legendSteps;
      final db = maxDb - frac * (maxDb - minDb);
      final norm = (1.0 - frac).clamp(0.0, 1.0);
      final color = db == maxDb ? palette.textSecondary : palette.sampleSpectrogram(norm);
      final label = db == minDb ? 'dB' : db.toInt().toString();
      return TextPainter(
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
    });
    return _legendCache!;
  }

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
    final legend = _getLegendPainters(palette, minDb, maxDb);
    for (int i = 0; i <= _legendSteps; i++) {
      final frac = i / _legendSteps;
      final y = frac * (size.height - 12);
      final tp = legend[i];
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
