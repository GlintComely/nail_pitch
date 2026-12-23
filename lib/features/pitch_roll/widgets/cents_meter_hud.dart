import 'package:flutter/material.dart';

import '../../../core/dsp/note_utils.dart';
import '../../../core/models/app_settings.dart';
import '../../../core/models/pitch_frame.dart';
import '../../../core/theme/acoustic_theme.dart';

/// Top floating translucent HUD matching Screenshot 1, upgraded to display
/// Note Name + Frequency (Hz) + exact Cents + `-50C ... +50C` indicator bar.
class CentsMeterHud extends StatelessWidget {
  const CentsMeterHud({
    super.key,
    required this.frame,
    required this.settings,
    this.statusLabel,
    this.onDismissStatus,
  });

  final PitchFrame? frame;
  final AppSettings settings;
  final String? statusLabel;
  final VoidCallback? onDismissStatus;

  @override
  Widget build(BuildContext context) {
    final palette = AcousticPalette.of(context);
    final voiced = frame != null && frame!.voiced;
    final cents = voiced ? frame!.cents.clamp(-50.0, 50.0) : 0.0;
    final absCents = cents.abs();
    final tuneColor = !voiced
        ? palette.textSecondary
        : (absCents <= settings.inTuneToleranceCents
            ? palette.inTuneColor
            : palette.tuneColor(absCents));

    final noteText = voiced
        ? NoteUtils.formatMidi(
            frame!.nearestMidi,
            notation: settings.notationMode,
            accidental: settings.accidentalMode,
            showOctave: settings.showOctaveNumbers,
          )
        : '--';
    final hzText = voiced ? NoteUtils.formatHz(frame!.frequencyHz) : '--.- Hz';
    final centsText = voiced ? NoteUtils.formatCents(cents) : '--.- C';

    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: palette.hudBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.hudBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: palette.isDark ? 0.35 : 0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (statusLabel != null) ...[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.play_circle_outline, size: 14, color: palette.accentColor),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    statusLabel!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: palette.accentColor,
                    ),
                  ),
                ),
                if (onDismissStatus != null) ...[
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: onDismissStatus,
                    child: Icon(Icons.close, size: 14, color: palette.textSecondary),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
          ],
          Row(
            children: [
              Text(
                noteText,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: tuneColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hzText,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      centsText,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: tuneColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '-50C',
                style: TextStyle(fontSize: 10.5, color: palette.textSecondary),
              ),
              Text(
                '0',
                style: TextStyle(fontSize: 10.5, color: palette.textSecondary),
              ),
              Text(
                '+50C',
                style: TextStyle(fontSize: 10.5, color: palette.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 3),
          SizedBox(
            height: 8,
            width: double.infinity,
            child: CustomPaint(
              painter: _CentsBarPainter(
                cents: cents,
                active: voiced,
                toleranceCents: settings.inTuneToleranceCents,
                trackColor: palette.dividerColor,
                markerColor: tuneColor,
                centerColor: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CentsBarPainter extends CustomPainter {
  _CentsBarPainter({
    required this.cents,
    required this.active,
    required this.toleranceCents,
    required this.trackColor,
    required this.markerColor,
    required this.centerColor,
  });

  final double cents;
  final bool active;
  final double toleranceCents;
  final Color trackColor;
  final Color markerColor;
  final Color centerColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final trackRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, cy - 2, size.width, 4),
      const Radius.circular(2),
    );
    canvas.drawRRect(trackRect, Paint()..color = trackColor);

    final centerX = size.width / 2;
    // Highlight in-tune zone faintly around center.
    final zoneHalf = (toleranceCents / 50.0) * (size.width / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(centerX - zoneHalf, cy - 2, centerX + zoneHalf, cy + 2),
        const Radius.circular(2),
      ),
      Paint()..color = centerColor.withValues(alpha: 0.35),
    );

    canvas.drawLine(
      Offset(centerX, 0),
      Offset(centerX, size.height),
      Paint()
        ..color = centerColor
        ..strokeWidth = 1.2,
    );

    if (!active) return;
    final frac = (cents.clamp(-50.0, 50.0) + 50.0) / 100.0;
    final x = frac * size.width;
    final left = x < centerX ? x : centerX;
    final right = x < centerX ? centerX : x;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(left, cy - 2.5, right, cy + 2.5),
        const Radius.circular(2),
      ),
      Paint()..color = markerColor.withValues(alpha: 0.65),
    );
    canvas.drawCircle(
      Offset(x, cy),
      4.5,
      Paint()..color = markerColor,
    );
  }

  @override
  bool shouldRepaint(covariant _CentsBarPainter old) {
    return old.cents != cents ||
        old.active != active ||
        old.markerColor != markerColor ||
        old.trackColor != trackColor;
  }
}
