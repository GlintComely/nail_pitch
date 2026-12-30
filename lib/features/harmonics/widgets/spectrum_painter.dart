import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/dsp/note_utils.dart';
import '../../../core/models/spectrum_frame.dart';
import '../../../core/theme/acoustic_theme.dart';

class _SpectrumColumnCache {
  int maxCols = 0;
  int binCount = 0;
  double binWidth = 0;
  double plotLeft = 0;
  double plotWidth = 0;
  double minHz = 0;
  double maxHz = 0;

  Int32List startBins = Int32List(0);
  Int32List endBins = Int32List(0);
  Float64List colX = Float64List(0);

  void ensure({
    required int maxCols,
    required int binCount,
    required double binWidth,
    required double plotLeft,
    required double plotWidth,
    required double minHz,
    required double maxHz,
  }) {
    if (this.maxCols == maxCols &&
        this.binCount == binCount &&
        this.binWidth == binWidth &&
        this.plotLeft == plotLeft &&
        this.plotWidth == plotWidth &&
        this.minHz == minHz &&
        this.maxHz == maxHz) {
      return;
    }
    this.maxCols = maxCols;
    this.binCount = binCount;
    this.binWidth = binWidth;
    this.plotLeft = plotLeft;
    this.plotWidth = plotWidth;
    this.minHz = minHz;
    this.maxHz = maxHz;

    final starts = Int32List(maxCols);
    final ends = Int32List(maxCols);
    final xs = Float64List(maxCols);
    final logMin = math.log(minHz) / math.ln10;
    final logMax = math.log(maxHz) / math.ln10;
    final logSpan = logMax - logMin;
    final lastBin = binCount - 1;

    for (int col = 0; col < maxCols; col++) {
      final f0 = math.pow(10, logMin + (col / maxCols) * logSpan).toDouble();
      final f1 = math.pow(10, logMin + ((col + 1) / maxCols) * logSpan).toDouble();
      final i0 = (f0 / binWidth).floor().clamp(1, lastBin);
      final i1 = (f1 / binWidth).ceil().clamp(i0, lastBin);
      starts[col] = i0;
      ends[col] = i1;
      xs[col] = plotLeft + ((col + 0.5) / maxCols) * plotWidth;
    }
    startBins = starts;
    endBins = ends;
    colX = xs;
  }
}

/// Spectroid-inspired logarithmic FFT spectrum graph with peak-hold trace,
/// peak callout marker, and optional harmonic series vertical lines (`f0, 2f0...`).
class SpectrumPainter extends CustomPainter {
  static final _SpectrumColumnCache _colCache = _SpectrumColumnCache();
  static final Map<String, TextPainter> _axisLabelCache = {};
  static int _axisLabelColorValue = 0;

  static TextPainter _getAxisLabel(String text, Color color) {
    final cv = color.toARGB32();
    if (_axisLabelColorValue != cv) {
      _axisLabelCache.clear();
      _axisLabelColorValue = cv;
    }
    return _axisLabelCache.putIfAbsent(text, () {
      return TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: color,
            fontSize: 10.5,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    });
  }
  SpectrumPainter({
    required this.frame,
    required this.palette,
    required this.showPeakHold,
    required this.showHarmonicMarkers,
    this.minHz = 20.0,
    this.maxHz = 16000.0,
    this.minDb = -120.0,
    this.maxDb = 0.0,
    this.leftGutter = 40.0,
    this.bottomGutter = 22.0,
  });

  final SpectrumFrame? frame;
  final AcousticPalette palette;
  final bool showPeakHold;
  final bool showHarmonicMarkers;
  final double minHz;
  final double maxHz;
  final double minDb;
  final double maxDb;
  final double leftGutter;
  final double bottomGutter;

  @override
  void paint(Canvas canvas, Size size) {
    final plotLeft = leftGutter;
    final plotTop = 8.0;
    final plotWidth = math.max(1.0, size.width - plotLeft - 8.0);
    final plotHeight = math.max(1.0, size.height - plotTop - bottomGutter);
    final plotRect = Rect.fromLTWH(plotLeft, plotTop, plotWidth, plotHeight);

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = palette.isDark ? const Color(0xFF0A0C0F) : palette.canvasBackground,
    );

    final logMin = math.log(minHz) / math.ln10;
    final logMax = math.log(maxHz) / math.ln10;
    double freqToX(double hz) {
      final f = hz.clamp(minHz, maxHz);
      final t = (math.log(f) / math.ln10 - logMin) / (logMax - logMin);
      return plotLeft + t * plotWidth;
    }

    double dbToY(double db) {
      final clamped = db.clamp(minDb, maxDb);
      final t = (clamped - minDb) / (maxDb - minDb);
      return plotTop + (1.0 - t) * plotHeight;
    }

    // Horizontal dB grid lines.
    final majorGrid = Paint()
      ..color = palette.gridLine.withValues(alpha: 0.65)
      ..strokeWidth = 0.8;
    final minorGrid = Paint()
      ..color = palette.gridLine.withValues(alpha: 0.28)
      ..strokeWidth = 0.5;

    for (double db = maxDb; db >= minDb; db -= 20) {
      final y = dbToY(db);
      canvas.drawLine(Offset(plotLeft, y), Offset(plotRect.right, y), majorGrid);
      final label = db == maxDb ? 'dB' : db.toInt().toString();
      final tp = _getAxisLabel(label, palette.textSecondary);
      tp.paint(canvas, Offset(plotLeft - tp.width - 5, y - tp.height / 2));
    }

    // Logarithmic vertical frequency grid lines.
    for (int decade = 1; decade <= 4; decade++) {
      final base = math.pow(10, decade).toDouble();
      for (int m = 1; m <= 9; m++) {
        final f = base * m;
        if (f < minHz || f > maxHz) continue;
        final x = freqToX(f);
        final isMajor = m == 1;
        canvas.drawLine(
          Offset(x, plotTop),
          Offset(x, plotRect.bottom),
          isMajor ? majorGrid : minorGrid,
        );
        if (isMajor && f >= 100 && f <= 10000) {
          final label = f >= 10000 ? '10kHz' : (f >= 1000 ? '1000' : '${f.toInt()}');
          final tp = _getAxisLabel(label, palette.textSecondary);
          final dx = (x - tp.width / 2).clamp(plotLeft, size.width - tp.width - 2);
          tp.paint(canvas, Offset(dx, plotRect.bottom + 4));
        }
      }
    }

    final spec = frame;
    if (spec == null) {
      final tp = TextPainter(
        text: TextSpan(
          text: '等待麦克风输入频谱数据...',
          style: TextStyle(color: palette.textSecondary, fontSize: 13),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(plotLeft + (plotWidth - tp.width) / 2, plotTop + (plotHeight - tp.height) / 2),
      );
      return;
    }

    canvas.save();
    canvas.clipRect(plotRect);

    // Harmonic series vertical dashed markers (`f0, 2f0, 3f0...`).
    if (showHarmonicMarkers && spec.harmonics.isNotEmpty) {
      double lastLabelRight = -1e9;
      for (final h in spec.harmonics) {
        if (h.expectedFreqHz < minHz || h.expectedFreqHz > maxHz) continue;
        final x = freqToX(h.expectedFreqHz);
        final isF0 = h.order == 1;
        final color = isF0 ? palette.fundamentalMarker : palette.harmonicMarker;
        _drawDashedLine(
          canvas,
          Offset(x, plotTop),
          Offset(x, plotRect.bottom),
          Paint()
            ..color = color.withValues(alpha: isF0 ? 0.78 : 0.45)
            ..strokeWidth = isF0 ? 1.5 : 1.0,
        );

        final tag = isF0 ? 'f0' : '${h.order}f';
        final tp = TextPainter(
          text: TextSpan(
            text: tag,
            style: TextStyle(
              color: color,
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final labelX = x + 2;
        if (labelX >= lastLabelRight + 3 && labelX + tp.width <= plotRect.right - 2) {
          tp.paint(canvas, Offset(labelX, plotTop + 3));
          lastLabelRight = labelX + tp.width;
        }
      }
    }

    final binWidth = spec.binWidthHz;
    final maxCols = plotWidth.ceil().clamp(64, 900);
    _colCache.ensure(
      maxCols: maxCols,
      binCount: spec.magnitudesDb.length,
      binWidth: binWidth,
      plotLeft: plotLeft,
      plotWidth: plotWidth,
      minHz: minHz,
      maxHz: maxHz,
    );

    // Draw peak-hold curve (red) behind live curve.
    if (showPeakHold) {
      final peakPath = _buildCurvePath(spec.peakHoldDb, dbToY);
      canvas.drawPath(
        peakPath,
        Paint()
          ..color = palette.peakHoldLine.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25,
      );
    }

    // Draw instantaneous FFT curve (yellow / theme spectrum color).
    final livePath = _buildCurvePath(spec.magnitudesDb, dbToY);
    canvas.drawPath(
      livePath,
      Paint()
        ..color = palette.spectrumLine
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    // Peak circle & callout label (e.g. `-48 dB / 440 Hz`).
    if (spec.peakDb > -95.0 && spec.peakFreqHz >= minHz && spec.peakFreqHz <= maxHz) {
      final px = freqToX(spec.peakFreqHz);
      final py = dbToY(spec.peakDb);
      final accent = palette.harmonicMarker;
      canvas.drawCircle(
        Offset(px, py),
        4.5,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );

      final callout = '${spec.peakDb.toStringAsFixed(0)} dB\n${NoteUtils.formatShortFreq(spec.peakFreqHz)} Hz';
      final tp = TextPainter(
        text: TextSpan(
          text: callout,
          style: TextStyle(
            color: accent,
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            height: 1.15,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout();
      final labelX = (px - tp.width / 2).clamp(plotLeft + 2, plotRect.right - tp.width - 2);
      final preferredY = py - tp.height - 8;
      // Avoid overlapping the harmonic `f0` tags near the top edge.
      final labelY = preferredY < plotTop + 16
          ? (py + 10).clamp(plotTop + 16, plotRect.bottom - tp.height - 2)
          : preferredY.clamp(plotTop + 16, plotRect.bottom - tp.height - 2);
      final pill = RRect.fromRectAndRadius(
        Rect.fromLTWH(labelX - 4, labelY - 2, tp.width + 8, tp.height + 4),
        const Radius.circular(5),
      );
      canvas.drawRRect(pill, Paint()..color = palette.hudBackground);
      tp.paint(canvas, Offset(labelX, labelY));
    }

    canvas.restore();
    canvas.drawRect(
      plotRect,
      Paint()
        ..color = palette.dividerColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
  }

  /// Downsamples dense high-frequency FFT bins per pixel column using max-pooling
  /// over the precomputed logarithmic bin lookup table.
  Path _buildCurvePath(
    List<double> dbBins,
    double Function(double) dbToY,
  ) {
    final path = Path();
    final cols = _colCache.maxCols;
    final starts = _colCache.startBins;
    final ends = _colCache.endBins;
    final xs = _colCache.colX;

    for (int col = 0; col < cols; col++) {
      final i0 = starts[col];
      final i1 = ends[col];
      double maxDb = dbBins[i0];
      for (int i = i0 + 1; i <= i1; i++) {
        if (dbBins[i] > maxDb) maxDb = dbBins[i];
      }
      final x = xs[col];
      final y = dbToY(maxDb);
      if (col == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    return path;
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    const dash = 5.0;
    const gap = 4.0;
    var y = a.dy;
    while (y < b.dy) {
      final next = math.min(y + dash, b.dy);
      canvas.drawLine(Offset(a.dx, y), Offset(a.dx, next), paint);
      y += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant SpectrumPainter oldDelegate) {
    return oldDelegate.frame != frame ||
        oldDelegate.palette != palette ||
        oldDelegate.showPeakHold != showPeakHold ||
        oldDelegate.showHarmonicMarkers != showHarmonicMarkers;
  }
}
