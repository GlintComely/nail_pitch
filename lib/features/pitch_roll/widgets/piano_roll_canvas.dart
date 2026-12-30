import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/dsp/note_utils.dart';
import '../../../core/models/app_settings.dart';
import '../../../core/models/pitch_frame.dart';
import '../../../core/theme/acoustic_theme.dart';

/// Interactive scrolling piano roll canvas (left keyboard rail + semitone lanes +
/// clipped pitch trace + white vertical playhead + pan/zoom/key-tap gestures).
///
/// Uses cached [TextPainter] labels and a [ValueNotifier] for `centerMidi` so
/// vertical dragging and lazy-following repaint ONLY the isolated canvas at
/// full frame rate without rebuilding surrounding widgets.
class PianoRollCanvas extends StatefulWidget {
  const PianoRollCanvas({
    super.key,
    required this.frames,
    required this.repaintListenable,
    required this.centerMidiNotifier,
    required this.playheadTimeMs,
    this.clipAtPlayhead = false,
    required this.settings,
    required this.palette,
    required this.semitoneHeight,
    required this.secondsPerScreen,
    required this.onPanChanged,
    this.onPanEnd,
    required this.onZoomChanged,
    required this.onKeyTapped,
  });

  final List<PitchFrame> frames;
  final Listenable repaintListenable;
  final ValueNotifier<double> centerMidiNotifier;
  final double Function() playheadTimeMs;
  final bool clipAtPlayhead;
  final AppSettings settings;
  final AcousticPalette palette;
  final double semitoneHeight;
  final double secondsPerScreen;
  final void Function(double deltaTimeMs, double deltaMidi) onPanChanged;
  final VoidCallback? onPanEnd;
  final void Function(double nextSemitoneHeight, double nextSecondsPerScreen)
      onZoomChanged;
  final void Function(int midi) onKeyTapped;

  static const double keyRailWidth = 52.0;
  static const double playheadFraction = 0.78;

  @override
  State<PianoRollCanvas> createState() => _PianoRollCanvasState();
}

enum _DragAxis { none, horizontal, vertical }

class _PianoRollCanvasState extends State<PianoRollCanvas> {
  double _startSemitoneHeight = 20.0;
  double _startSecondsPerScreen = 6.0;
  Offset? _startFocalPoint;
  Offset? _lastFocalPoint;
  _DragAxis _dragAxis = _DragAxis.none;

  final _labelCache = _PianoLabelCache();
  late Listenable _mergedRepaint;

  @override
  void initState() {
    super.initState();
    _mergedRepaint = Listenable.merge([
      widget.repaintListenable,
      widget.centerMidiNotifier,
    ]);
  }

  @override
  void didUpdateWidget(covariant PianoRollCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repaintListenable != widget.repaintListenable ||
        oldWidget.centerMidiNotifier != widget.centerMidiNotifier) {
      _mergedRepaint = Listenable.merge([
        widget.repaintListenable,
        widget.centerMidiNotifier,
      ]);
    }
    if (oldWidget.settings.notationMode != widget.settings.notationMode ||
        oldWidget.settings.accidentalMode != widget.settings.accidentalMode ||
        oldWidget.settings.showOctaveNumbers != widget.settings.showOctaveNumbers ||
        oldWidget.palette.whiteKeyText != widget.palette.whiteKeyText) {
      _labelCache.clear();
    }
  }

  void _handleScaleStart(ScaleStartDetails details) {
    _startSemitoneHeight = widget.semitoneHeight;
    _startSecondsPerScreen = widget.secondsPerScreen;
    _startFocalPoint = details.localFocalPoint;
    _lastFocalPoint = details.localFocalPoint;
    _dragAxis = _DragAxis.none;
  }

  void _handleScaleUpdate(ScaleUpdateDetails details, Size size) {
    if (details.pointerCount >= 2) {
      _dragAxis = _DragAxis.none;
      final nextKeyH =
          (_startSemitoneHeight * details.verticalScale).clamp(10.0, 48.0);
      final nextSec =
          (_startSecondsPerScreen / details.horizontalScale).clamp(2.0, 20.0);
      widget.onZoomChanged(nextKeyH, nextSec);
      return;
    }

    final prev = _lastFocalPoint;
    final start = _startFocalPoint;
    _lastFocalPoint = details.localFocalPoint;
    if (prev == null || start == null) return;

    // Lock drag intent so vertical octave scrolling never disturbs playback time.
    if (_dragAxis == _DragAxis.none) {
      final totalDx = (details.localFocalPoint.dx - start.dx).abs();
      final totalDy = (details.localFocalPoint.dy - start.dy).abs();
      if (totalDx < 6 && totalDy < 6) return;
      _dragAxis = totalDx > totalDy ? _DragAxis.horizontal : _DragAxis.vertical;
    }

    final dx = details.localFocalPoint.dx - prev.dx;
    final dy = details.localFocalPoint.dy - prev.dy;

    final plotWidth = math.max(1.0, size.width - PianoRollCanvas.keyRailWidth);
    final msPerPixel = (widget.secondsPerScreen * 1000.0) / plotWidth;
    final deltaTimeMs = _dragAxis == _DragAxis.horizontal ? -dx * msPerPixel : 0.0;
    final deltaMidi = _dragAxis == _DragAxis.vertical ? dy / widget.semitoneHeight : 0.0;
    widget.onPanChanged(deltaTimeMs, deltaMidi);
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    final wasHorizontal = _dragAxis == _DragAxis.horizontal;
    _dragAxis = _DragAxis.none;
    _startFocalPoint = null;
    _lastFocalPoint = null;
    if (wasHorizontal) {
      widget.onPanEnd?.call();
    }
  }

  void _handleTapDown(TapDownDetails details, Size size) {
    if (details.localPosition.dx > PianoRollCanvas.keyRailWidth) return;
    final centerY = size.height / 2;
    final midiFloat = widget.centerMidiNotifier.value +
        (centerY - details.localPosition.dy) / widget.semitoneHeight;
    final midi =
        midiFloat.round().clamp(NoteUtils.minPianoMidi, NoteUtils.maxPianoMidi);
    widget.onKeyTapped(midi);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        return ClipRect(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _handleTapDown(d, size),
            onScaleStart: _handleScaleStart,
            onScaleUpdate: (d) => _handleScaleUpdate(d, size),
            onScaleEnd: _handleScaleEnd,
            child: RepaintBoundary(
              child: CustomPaint(
                size: size,
                painter: _PianoRollPainter(
                  frames: widget.frames,
                  repaintListenable: _mergedRepaint,
                  centerMidiNotifier: widget.centerMidiNotifier,
                  playheadTimeMs: widget.playheadTimeMs,
                  clipAtPlayhead: widget.clipAtPlayhead,
                  settings: widget.settings,
                  palette: widget.palette,
                  semitoneHeight: widget.semitoneHeight,
                  secondsPerScreen: widget.secondsPerScreen,
                  labelCache: _labelCache,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PianoLabelCache {
  final Map<int, TextPainter> _painters = {};
  int _lastFontBucket = -1;

  void clear() {
    _painters.clear();
  }

  TextPainter get({
    required int midi,
    required double fontSize,
    required AppSettings settings,
    required Color color,
  }) {
    final bucket = (fontSize * 2).round();
    if (bucket != _lastFontBucket) {
      _painters.clear();
      _lastFontBucket = bucket;
    }
    return _painters.putIfAbsent(midi, () {
      final isC = NoteUtils.isC(midi);
      final label = NoteUtils.formatMidi(
        midi,
        notation: settings.notationMode,
        accidental: settings.accidentalMode,
        showOctave: settings.showOctaveNumbers,
      );
      return TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: color,
            fontSize: bucket / 2.0,
            fontWeight: isC ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    });
  }
}

class _PianoRollPainter extends CustomPainter {
  _PianoRollPainter({
    required this.frames,
    required this.repaintListenable,
    required this.centerMidiNotifier,
    required this.playheadTimeMs,
    required this.clipAtPlayhead,
    required this.settings,
    required this.palette,
    required this.semitoneHeight,
    required this.secondsPerScreen,
    required this.labelCache,
  }) : super(repaint: repaintListenable);

  final List<PitchFrame> frames;
  final Listenable repaintListenable;
  final ValueNotifier<double> centerMidiNotifier;
  final double Function() playheadTimeMs;
  final bool clipAtPlayhead;
  final AppSettings settings;
  final AcousticPalette palette;
  final double semitoneHeight;
  final double secondsPerScreen;
  final _PianoLabelCache labelCache;

  // Reused Paint instances to avoid GC churn at 60/120fps.
  final Paint _bgPaint = Paint();
  final Paint _lanePaint = Paint();
  final Paint _keyPaint = Paint();
  final Paint _gridPaint = Paint()..strokeWidth = 0.7;
  final Paint _octavePaint = Paint()..strokeWidth = 1.3;
  final Paint _keyBorderPaint = Paint()..strokeWidth = 0.8;
  final Paint _dividerPaint = Paint()..strokeWidth = 1.2;
  final Paint _timeGridPaint = Paint()..strokeWidth = 0.8;
  final Paint _playheadPaint = Paint()..strokeWidth = 1.8;
  final Paint _dotPaint = Paint();
  final Paint _linePaint = Paint()
    ..strokeWidth = 2.6
    ..strokeCap = StrokeCap.round
    ..style = PaintingStyle.stroke;

  @override
  void paint(Canvas canvas, Size size) {
    const keyW = PianoRollCanvas.keyRailWidth;
    final plotLeft = keyW;
    final plotWidth = math.max(1.0, size.width - keyW);
    final playheadX = plotLeft + plotWidth * PianoRollCanvas.playheadFraction;
    final centerY = size.height / 2;
    final centerMidi = centerMidiNotifier.value;

    _bgPaint.color = palette.canvasBackground;
    _gridPaint.color = palette.gridLine;
    _octavePaint.color = palette.octaveLine;
    _keyBorderPaint.color = palette.dividerColor;
    _dividerPaint.color = palette.dividerColor;
    _timeGridPaint.color = palette.gridLine.withValues(alpha: 0.35);
    _playheadPaint.color = palette.playheadColor;

    // Clip everything to canvas bounds so nothing bleeds onto top tab bar.
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, _bgPaint);

    final visibleHalfSemitones = (size.height / 2) / semitoneHeight + 1.5;
    final minMidi = math.max(
      NoteUtils.minPianoMidi,
      (centerMidi - visibleHalfSemitones).floor(),
    );
    final maxMidi = math.min(
      NoteUtils.maxPianoMidi,
      (centerMidi + visibleHalfSemitones).ceil(),
    );

    double midiToY(double m) => centerY - (m - centerMidi) * semitoneHeight;
    final fontSize = (semitoneHeight * 0.62).clamp(9.0, 14.0);

    // 1. Semitone horizontal lanes & piano key rows.
    for (int m = minMidi; m <= maxMidi; m++) {
      final isBlack = NoteUtils.isBlackKey(m);
      final top = midiToY(m + 0.5);
      final bottom = top + semitoneHeight;
      final isC = NoteUtils.isC(m);

      _lanePaint.color = isBlack ? palette.blackLaneBg : palette.whiteLaneBg;
      canvas.drawRect(
        Rect.fromLTWH(plotLeft, top, plotWidth, semitoneHeight),
        _lanePaint,
      );
      canvas.drawLine(
        Offset(plotLeft, bottom),
        Offset(size.width, bottom),
        isC ? _octavePaint : _gridPaint,
      );

      _keyPaint.color = isBlack ? palette.blackKeyBg : palette.whiteKeyBg;
      canvas.drawRect(
        Rect.fromLTWH(0, top, keyW - 1, semitoneHeight),
        _keyPaint,
      );
      canvas.drawLine(
        Offset(0, bottom),
        Offset(keyW - 1, bottom),
        _keyBorderPaint,
      );

      if (!isBlack && (semitoneHeight >= 13 || isC)) {
        final tp = labelCache.get(
          midi: m,
          fontSize: fontSize,
          settings: settings,
          color: palette.whiteKeyText,
        );
        tp.paint(
          canvas,
          Offset(
            (keyW - 1 - tp.width) / 2,
            top + (semitoneHeight - tp.height) / 2,
          ),
        );
      }
    }

    canvas.drawLine(
      Offset(keyW - 1, 0),
      Offset(keyW - 1, size.height),
      _dividerPaint,
    );

    // 2. Time grid (1-second vertical lines).
    final headMs = playheadTimeMs();
    final visibleMs = secondsPerScreen * 1000.0;
    final pxPerMs = plotWidth / visibleMs;
    final startMs = headMs - (playheadX - plotLeft) / pxPerMs;
    final endMs = headMs + (size.width - playheadX) / pxPerMs;

    final firstSec = (startMs / 1000.0).floor();
    final lastSec = (endMs / 1000.0).ceil();
    for (int s = firstSec; s <= lastSec; s++) {
      if (s < 0) continue;
      final x = playheadX + (s * 1000.0 - headMs) * pxPerMs;
      if (x < plotLeft || x > size.width) continue;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), _timeGridPaint);
    }

    // 3. Clipped pitch trace (in live mode clip strictly at the playhead so
    // buffered ~1-chunk lookahead glides right into the line with zero overhang).
    final traceClipWidth =
        clipAtPlayhead ? math.max(0.0, playheadX - plotLeft) : plotWidth;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(plotLeft, 0, traceClipWidth, size.height));
    final headDot = _drawPitchTrace(
      canvas: canvas,
      headMs: headMs,
      startMs: startMs,
      endMs: endMs,
      playheadX: playheadX,
      pxPerMs: pxPerMs,
      midiToY: midiToY,
    );
    canvas.restore();

    // 4. Vertical playhead line.
    canvas.drawLine(
      Offset(playheadX, 0),
      Offset(playheadX, size.height),
      _playheadPaint,
    );

    // 5. Glowing playhead indicator dot rendered cleanly on top of the line.
    if (headDot != null) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(plotLeft, 0, plotWidth, size.height));
      _dotPaint.color = headDot.color.withValues(alpha: 0.28);
      canvas.drawCircle(headDot.offset, 8.5, _dotPaint);
      _dotPaint.color = headDot.color;
      canvas.drawCircle(headDot.offset, 4.2, _dotPaint);
      canvas.restore();
    }
    canvas.restore();
  }

  ({Offset offset, Color color})? _drawPitchTrace({
    required Canvas canvas,
    required double headMs,
    required double startMs,
    required double endMs,
    required double playheadX,
    required double pxPerMs,
    required double Function(double) midiToY,
  }) {
    if (frames.isEmpty) return null;

    final lo = _lowerBound(frames, startMs - 100);
    final hi = _upperBound(frames, endMs + 100);
    if (lo >= hi) return null;

    PitchFrame? prev;
    Offset? prevPt;
    PitchFrame? headNearest;
    double bestHeadDist = 60.0;
    ({Offset offset, Color color})? interpolatedDot;

    for (int i = lo; i < hi; i++) {
      final f = frames[i];
      if (f.voiced && (!clipAtPlayhead || f.timestampMs <= headMs + 1.0)) {
        final d = (f.timestampMs - headMs).abs();
        if (d < bestHeadDist) {
          bestHeadDist = d;
          headNearest = f;
        }
      }

      if (!f.voiced) {
        prev = null;
        prevPt = null;
        continue;
      }

      final x = playheadX + (f.timestampMs - headMs) * pxPerMs;
      final y = midiToY(f.midiFloat);
      final pt = Offset(x, y);
      final color = _frameColor(f);

      if (prev != null && prevPt != null) {
        final gapMs = f.timestampMs - prev.timestampMs;
        final jumpSemitones = (f.midiFloat - prev.midiFloat).abs();
        if (gapMs <= 140 && jumpSemitones <= 6.0) {
          _linePaint.color = color;
          canvas.drawLine(prevPt, pt, _linePaint);
          if (prev.timestampMs <= headMs && f.timestampMs >= headMs && gapMs > 0.01) {
            final frac = ((headMs - prev.timestampMs) / gapMs).clamp(0.0, 1.0);
            final interpMidi = prev.midiFloat + (f.midiFloat - prev.midiFloat) * frac;
            interpolatedDot = (
              offset: Offset(playheadX, midiToY(interpMidi)),
              color: frac < 0.5 ? _frameColor(prev) : color,
            );
          }
        } else {
          _dotPaint.color = color;
          canvas.drawCircle(pt, 1.5, _dotPaint);
        }
      } else {
        _dotPaint.color = color;
        canvas.drawCircle(pt, 1.5, _dotPaint);
      }

      prev = f;
      prevPt = pt;
    }

    if (interpolatedDot != null) return interpolatedDot;
    if (headNearest != null) {
      final hx = playheadX + (headNearest.timestampMs - headMs) * pxPerMs;
      final hy = midiToY(headNearest.midiFloat);
      return (offset: Offset(hx, hy), color: _frameColor(headNearest));
    }
    return null;
  }

  Color _frameColor(PitchFrame f) {
    if (settings.curveColorMode == PitchCurveColorMode.solid) {
      return palette.pitchLineColor;
    }
    final absCents = f.cents.abs();
    if (absCents <= settings.inTuneToleranceCents) {
      return palette.inTuneColor;
    }
    return palette.tuneColor(absCents);
  }

  int _lowerBound(List<PitchFrame> list, double targetMs) {
    int l = 0, r = list.length;
    while (l < r) {
      final mid = (l + r) >> 1;
      if (list[mid].timestampMs < targetMs) {
        l = mid + 1;
      } else {
        r = mid;
      }
    }
    return l;
  }

  int _upperBound(List<PitchFrame> list, double targetMs) {
    int l = 0, r = list.length;
    while (l < r) {
      final mid = (l + r) >> 1;
      if (list[mid].timestampMs <= targetMs) {
        l = mid + 1;
      } else {
        r = mid;
      }
    }
    return l;
  }

  @override
  bool shouldRepaint(covariant _PianoRollPainter oldDelegate) {
    return oldDelegate.frames != frames ||
        oldDelegate.clipAtPlayhead != clipAtPlayhead ||
        oldDelegate.settings != settings ||
        oldDelegate.palette != palette ||
        oldDelegate.semitoneHeight != semitoneHeight ||
        oldDelegate.secondsPerScreen != secondsPerScreen;
  }
}
