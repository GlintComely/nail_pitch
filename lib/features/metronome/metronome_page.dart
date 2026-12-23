import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/audio/metronome_service.dart';
import '../../../core/dsp/wav_codec.dart';
import '../../../core/theme/acoustic_theme.dart';

/// Tab 4: Low-latency synthesized metronome with BPM control, time signatures,
/// per-beat accent editing, subdivisions, timbre selection, and Tap Tempo.
class MetronomePage extends StatelessWidget {
  const MetronomePage({super.key});

  String _tempoLabel(int bpm) {
    if (bpm < 60) return 'Largo 广板';
    if (bpm < 76) return 'Adagio 柔板';
    if (bpm < 108) return 'Andante 行板';
    if (bpm < 120) return 'Moderato 中板';
    if (bpm < 156) return 'Allegro 快板';
    if (bpm < 176) return 'Vivace 活泼';
    return 'Presto 急板';
  }

  @override
  Widget build(BuildContext context) {
    final palette = AcousticPalette.of(context);
    final metro = context.watch<MetronomeService>();

    return ColoredBox(
      color: palette.canvasBackground,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 20),
          child: Column(
            children: [
              // BPM circular dial readout.
              AnimatedContainer(
                duration: const Duration(milliseconds: 90),
                width: 176,
                height: 176,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: palette.cardBackground,
                  border: Border.all(
                    color: metro.isPlaying && metro.currentBeatIndex >= 0
                        ? (metro.pattern[metro.currentBeatIndex] ==
                                BeatAccent.accent
                            ? palette.accentColor
                            : palette.pitchLineColor)
                        : palette.dividerColor,
                    width: metro.isPlaying && metro.currentBeatIndex >= 0 ? 4.0 : 2.0,
                  ),
                  boxShadow: metro.isPlaying && metro.currentBeatIndex == 0
                      ? [
                          BoxShadow(
                            color: palette.accentColor.withValues(alpha: 0.28),
                            blurRadius: 24,
                            spreadRadius: 2,
                          ),
                        ]
                      : null,
                ),
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${metro.bpm}',
                      style: TextStyle(
                        fontSize: 56,
                        height: 1.0,
                        fontWeight: FontWeight.w800,
                        color: palette.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'BPM',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                        color: palette.accentColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _tempoLabel(metro.bpm),
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Beat indicator pills (tap each beat to cycle accent / normal / mute).
              Text(
                '点击拍点可切换：强拍 / 弱拍 / 静音',
                style: TextStyle(fontSize: 11.5, color: palette.textSecondary),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: List.generate(metro.beatsPerBar, (i) {
                  final accent = metro.pattern[i];
                  final isCurrent = metro.isPlaying && metro.currentBeatIndex == i;
                  final baseColor = switch (accent) {
                    BeatAccent.accent => palette.accentColor,
                    BeatAccent.normal => palette.textPrimary,
                    BeatAccent.mute => palette.textSecondary.withValues(alpha: 0.3),
                  };
                  return GestureDetector(
                    onTap: () => metro.cycleBeatAccent(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 90),
                      width: 44,
                      height: accent == BeatAccent.accent ? 54 : 44,
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? baseColor
                            : baseColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isCurrent
                              ? baseColor
                              : baseColor.withValues(alpha: 0.55),
                          width: accent == BeatAccent.accent ? 2.0 : 1.2,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: isCurrent
                                  ? (palette.isDark ? Colors.black : Colors.white)
                                  : palette.textPrimary,
                            ),
                          ),
                          if (accent == BeatAccent.accent)
                            Text(
                              '强',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: isCurrent
                                    ? (palette.isDark ? Colors.black87 : Colors.white)
                                    : palette.accentColor,
                              ),
                            )
                          else if (accent == BeatAccent.mute)
                            Text(
                              '静',
                              style: TextStyle(
                                fontSize: 9.5,
                                color: palette.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 18),

              // BPM step controls + slider.
              Row(
                children: [
                  _BpmStepButton(label: '-5', onTap: () => metro.stepBpm(-5)),
                  const SizedBox(width: 6),
                  _BpmStepButton(label: '-1', onTap: () => metro.stepBpm(-1)),
                  Expanded(
                    child: Slider(
                      value: metro.bpm.toDouble(),
                      min: 30,
                      max: 260,
                      divisions: 230,
                      onChanged: (v) => metro.setBpm(v.round()),
                    ),
                  ),
                  _BpmStepButton(label: '+1', onTap: () => metro.stepBpm(1)),
                  const SizedBox(width: 6),
                  _BpmStepButton(label: '+5', onTap: () => metro.stepBpm(5)),
                ],
              ),
              const SizedBox(height: 14),

              // Config card: time signature, subdivision, timbre, volume.
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: palette.cardBackground,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: palette.dividerColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '拍号',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: palette.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: MetronomeService.timeSignatures.map((sig) {
                        final selected = metro.timeSignatureLabel == sig;
                        return ChoiceChip(
                          label: Text(sig),
                          selected: selected,
                          onSelected: (_) => metro.setTimeSignature(sig),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '细分拍',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: palette.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<int>(
                        showSelectedIcon: false,
                        style: ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          padding: WidgetStateProperty.all(
                            const EdgeInsets.symmetric(horizontal: 6),
                          ),
                        ),
                        segments: const [
                          ButtonSegment(value: 1, label: Text('1分')),
                          ButtonSegment(value: 2, label: Text('2分')),
                          ButtonSegment(value: 3, label: Text('3连')),
                          ButtonSegment(value: 4, label: Text('4分')),
                        ],
                        selected: {metro.subdivision},
                        onSelectionChanged: (s) => metro.setSubdivision(s.first),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '节拍音色',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: palette.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: MetronomeTimbre.values.map((t) {
                        return ChoiceChip(
                          label: Text(t.displayName),
                          selected: metro.timbre == t,
                          onSelected: (_) => metro.setTimbre(t),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(Icons.volume_up_rounded,
                            size: 18, color: palette.textSecondary),
                        Expanded(
                          child: Slider(
                            value: metro.volume,
                            min: 0.0,
                            max: 1.0,
                            onChanged: metro.setVolume,
                          ),
                        ),
                        SizedBox(
                          width: 38,
                          child: Text(
                            '${(metro.volume * 100).round()}%',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.textSecondary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Primary actions: TAP Tempo & Start/Stop.
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: palette.accentColor, width: 1.5),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: metro.tapTempo,
                        icon: Icon(Icons.touch_app_rounded,
                            color: palette.accentColor),
                        label: Text(
                          'TAP 测速',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: palette.accentColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: metro.isPlaying
                              ? palette.recordColor
                              : palette.accentColor,
                          foregroundColor: palette.isDark && !metro.isPlaying
                              ? Colors.black
                              : Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: metro.toggle,
                        icon: Icon(
                          metro.isPlaying
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                          size: 26,
                        ),
                        label: Text(
                          metro.isPlaying ? '停止节拍器' : '开始节拍器',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BpmStepButton extends StatelessWidget {
  const _BpmStepButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AcousticPalette.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: palette.cardBackground,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: palette.dividerColor),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: palette.textPrimary,
          ),
        ),
      ),
    );
  }
}
