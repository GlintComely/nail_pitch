import 'package:flutter/material.dart';

import '../../../core/dsp/note_utils.dart';
import '../../../core/theme/acoustic_theme.dart';

/// Bottom transport bar matching Screenshot 1 (Rewind, Play/Pause, Record) plus
/// practical Sessions, Auto-Center, and Clear shortcuts instead of an Upgrade ad.
class TransportBar extends StatelessWidget {
  const TransportBar({
    super.key,
    required this.isRecording,
    required this.isPlaying,
    required this.hasPlayableSession,
    required this.autoFollow,
    required this.recordingDurationMs,
    required this.sessionCount,
    required this.onOpenSessions,
    required this.onRewind,
    required this.onPlayPause,
    required this.onToggleRecord,
    required this.onCenterFollow,
  });

  final bool isRecording;
  final bool isPlaying;
  final bool hasPlayableSession;
  final bool autoFollow;
  final double recordingDurationMs;
  final int sessionCount;
  final VoidCallback onOpenSessions;
  final VoidCallback onRewind;
  final VoidCallback onPlayPause;
  final VoidCallback onToggleRecord;
  final VoidCallback onCenterFollow;

  @override
  Widget build(BuildContext context) {
    final palette = AcousticPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.panelBackground,
        border: Border(top: BorderSide(color: palette.dividerColor, width: 1)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            // Sessions button replacing the old Upgrade slot.
            _SideChipButton(
              icon: Icons.library_music_outlined,
              label: sessionCount > 0 ? '录音($sessionCount)' : '录音',
              color: palette.textPrimary,
              background: palette.cardBackground,
              borderColor: palette.dividerColor,
              onTap: onOpenSessions,
            ),
            const Spacer(),
            IconButton(
              tooltip: '回到开头',
              iconSize: 28,
              color: (hasPlayableSession || !autoFollow)
                  ? palette.textPrimary
                  : palette.textSecondary.withValues(alpha: 0.45),
              onPressed: onRewind,
              icon: const Icon(Icons.skip_previous_rounded),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: isPlaying ? '暂停回放' : '回放录音',
              iconSize: 34,
              color: hasPlayableSession && !isRecording
                  ? palette.textPrimary
                  : palette.textSecondary.withValues(alpha: 0.45),
              onPressed: (!isRecording && hasPlayableSession) ? onPlayPause : null,
              icon: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              ),
            ),
            const SizedBox(width: 8),
            // Record / stop button (red dot).
            GestureDetector(
              onTap: onToggleRecord,
              child: Tooltip(
                message: isRecording ? '停止并保存录音' : '开始录音',
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isRecording
                          ? palette.recordColor
                          : palette.recordColor.withValues(alpha: 0.45),
                      width: 2.5,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: isRecording ? 18 : 28,
                    height: isRecording ? 18 : 28,
                    decoration: BoxDecoration(
                      color: palette.recordColor,
                      borderRadius: BorderRadius.circular(isRecording ? 4 : 14),
                    ),
                  ),
                ),
              ),
            ),
            const Spacer(),
            if (isRecording)
              SizedBox(
                width: 72,
                child: Text(
                  NoteUtils.formatDuration(recordingDurationMs),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: palette.recordColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              )
            else
              IconButton(
                tooltip: autoFollow ? '已开启跟随音高' : '回到当前游标与音高',
                color: autoFollow ? palette.accentColor : palette.textSecondary,
                onPressed: onCenterFollow,
                icon: Icon(
                  autoFollow
                      ? Icons.my_location_rounded
                      : Icons.location_searching_rounded,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SideChipButton extends StatelessWidget {
  const _SideChipButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.background,
    required this.borderColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color background;
  final Color borderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
