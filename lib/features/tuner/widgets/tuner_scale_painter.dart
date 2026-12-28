import 'package:flutter/material.dart';

import '../../../core/theme/acoustic_theme.dart';

/// DaTuner-inspired precision `-50 ... +50` horizontal cents scale.
class TunerScalePainter extends CustomPainter {
  TunerScalePainter({
    required this.cents,
    required this.active,
    required this.toleranceCents,
    required this.palette,
  });

  final double cents;
  final bool active;
  final double toleranceCents;
  final AcousticPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2;
    final baselineY = size.height - 26;

    // Subtle in-tune band around 0.
    final zoneHalf = (toleranceCents / 50.0) * (size.width / 2);
    canvas.drawRect(
      Rect.fromLTRB(centerX - zoneHalf, 6, centerX + zoneHalf, baselineY),
      Paint()..color = palette.inTuneColor.withValues(alpha: 0.14),
    );

    // Tick marks every 5 cents, tall at 0, ±20, ±50.
    for (int c = -50; c <= 50; c += 5) {
      final frac = (c + 50) / 100.0;
      final x = frac * size.width;
      final isCenter = c == 0;
      final isMajor = c == -50 || c == -20 || c == 0 || c == 20 || c == 50;
      final topY = isCenter ? 6.0 : (isMajor ? 16.0 : 28.0);
      canvas.drawLine(
        Offset(x, topY),
        Offset(x, baselineY),
        Paint()
          ..color = isCenter
              ? palette.inTuneColor
              : palette.textSecondary.withValues(alpha: isMajor ? 0.8 : 0.35)
          ..strokeWidth = isCenter ? 2.2 : (isMajor ? 1.4 : 0.9),
      );
    }

    // Labels: -50, -20, 0, +20, +50.
    for (final c in [-50, -20, 0, 20, 50]) {
      final frac = (c + 50) / 100.0;
      final x = frac * size.width;
      final text = c > 0 ? '+$c' : '$c';
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: 14,
            fontWeight: c == 0 ? FontWeight.w700 : FontWeight.w500,
            color: palette.textSecondary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (x - tp.width / 2).clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(dx, baselineY + 6));
    }

    if (!active) return;
    final clamped = cents.clamp(-50.0, 50.0);
    final x = ((clamped + 50.0) / 100.0) * size.width;
    final color = clamped.abs() <= toleranceCents
        ? palette.inTuneColor
        : palette.tuneColor(clamped.abs());

    // Connecting tint bar from 0 to current cents.
    final left = x < centerX ? x : centerX;
    final right = x < centerX ? centerX : x;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(left, baselineY - 12, right, baselineY - 4),
        const Radius.circular(4),
      ),
      Paint()..color = color.withValues(alpha: 0.45),
    );

    // Moving needle triangle & vertical bar.
    canvas.drawLine(
      Offset(x, 2),
      Offset(x, baselineY),
      Paint()
        ..color = color
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );
    final tri = Path()
      ..moveTo(x, 2)
      ..lineTo(x - 6, -6)
      ..lineTo(x + 6, -6)
      ..close();
    canvas.drawPath(tri, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant TunerScalePainter oldDelegate) {
    return oldDelegate.cents != cents ||
        oldDelegate.active != active ||
        oldDelegate.toleranceCents != toleranceCents ||
        oldDelegate.palette != palette;
  }
}

/// Vertical dB loudness gauge with live floating (A) or draggable fixed (M)
/// noise-gate threshold line.
class DbMeterBar extends StatefulWidget {
  const DbMeterBar({
    super.key,
    required this.rmsDb,
    required this.gateDb,
    required this.displayOffset,
    required this.autoMode,
    required this.active,
    required this.barColor,
    required this.palette,
    required this.onManualGateChanged,
  });

  final double rmsDb;
  final double gateDb;
  final double displayOffset;
  final bool autoMode;
  final bool active;
  final Color barColor;
  final AcousticPalette palette;
  final ValueChanged<double> onManualGateChanged;

  static const double minDbfs = -72.0;
  static const double maxDbfs = -2.0;

  @override
  State<DbMeterBar> createState() => _DbMeterBarState();
}

class _DbMeterBarState extends State<DbMeterBar> {
  bool _dragging = false;
  double? _dragGateDb;

  double _normFromDbfs(double db) {
    return ((db - DbMeterBar.minDbfs) / (DbMeterBar.maxDbfs - DbMeterBar.minDbfs))
        .clamp(0.0, 1.0);
  }

  double _dbfsFromLocalY(double localY, double height) {
    final topPad = 8.0;
    final bottomPad = 8.0;
    final usable = (height - topPad - bottomPad).clamp(1.0, double.infinity);
    final normFromBottom = (1.0 - (localY - topPad) / usable).clamp(0.0, 1.0);
    return (DbMeterBar.minDbfs +
            normFromBottom * (DbMeterBar.maxDbfs - DbMeterBar.minDbfs))
        .clamp(-70.0, -10.0);
  }

  String _formatDb(double dbfs) {
    final v = dbfs + widget.displayOffset;
    if (widget.displayOffset == 0) {
      return dbfs.toStringAsFixed(0);
    }
    return v.clamp(0.0, 120.0).toStringAsFixed(0);
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final levelNorm = _normFromDbfs(widget.rmsDb);
    final effectiveGate = _dragging && _dragGateDb != null
        ? _dragGateDb!
        : widget.gateDb;
    final gateNorm = _normFromDbfs(effectiveGate);
    final aboveGate = widget.rmsDb >= effectiveGate;

    // Generate 7 clean tick values across [-72, -2] dBFS.
    const dbfsTicks = [-12.0, -22.0, -32.0, -42.0, -52.0, -62.0, -72.0];

    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        final topPad = 8.0;
        final bottomPad = 8.0;
        final usable = (h - topPad - bottomPad).clamp(1.0, double.infinity);
        final gateY = topPad + (1.0 - gateNorm) * usable;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: widget.autoMode
              ? null
              : (d) {
                  final next = _dbfsFromLocalY(d.localPosition.dy, h);
                  setState(() {
                    _dragging = true;
                    _dragGateDb = next;
                  });
                  widget.onManualGateChanged(next);
                },
          onVerticalDragUpdate: widget.autoMode
              ? null
              : (d) {
                  final next = _dbfsFromLocalY(d.localPosition.dy, h);
                  setState(() => _dragGateDb = next);
                  widget.onManualGateChanged(next);
                },
          onVerticalDragEnd: widget.autoMode
              ? null
              : (_) {
                  setState(() {
                    _dragging = false;
                    _dragGateDb = null;
                  });
                },
          onVerticalDragCancel: () {
            if (_dragging) {
              setState(() {
                _dragging = false;
                _dragGateDb = null;
              });
            }
          },
          child: SizedBox(
            width: 64,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // Track + fill bar + labels.
                Padding(
                  padding: EdgeInsets.symmetric(vertical: topPad),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(width: 4),
                      Container(
                        width: 12,
                        decoration: BoxDecoration(
                          color: palette.dividerColor.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        alignment: Alignment.bottomCenter,
                        child: FractionallySizedBox(
                          heightFactor: levelNorm,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 55),
                            decoration: BoxDecoration(
                              color: widget.active && aboveGate
                                  ? widget.barColor
                                  : palette.textSecondary.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: dbfsTicks
                            .map(
                              (v) => Text(
                                _formatDb(v),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: palette.textSecondary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ],
                  ),
                ),

                // Horizontal threshold marker line (floating in A, draggable in M).
                Positioned(
                  left: 1,
                  top: gateY - 11,
                  child: IgnorePointer(
                    child: SizedBox(
                      height: 22,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 16,
                            height: widget.autoMode ? 2.0 : 2.6,
                            color: widget.autoMode
                                ? palette.accentColor
                                : palette.nearTuneColor,
                          ),
                          if (!widget.autoMode)
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: palette.nearTuneColor,
                                border: Border.all(
                                  color: palette.canvasBackground,
                                  width: 1.5,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Live mode + dB threshold pill while dragging or gently shown.
                if (_dragging)
                  Positioned(
                    left: 36,
                    top: (gateY - 12).clamp(0.0, (h - 24).clamp(0.0, h)),
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: palette.nearTuneColor,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '门限 ${_formatDb(effectiveGate)} dB',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.black,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
