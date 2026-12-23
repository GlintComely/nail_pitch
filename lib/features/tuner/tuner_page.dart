import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/audio/audio_engine.dart';
import '../../../core/audio/pitch_pipe_service.dart';
import '../../../core/dsp/note_utils.dart';
import '../../../core/storage/settings_controller.dart';
import '../../../core/theme/acoustic_theme.dart';
import 'widgets/tuner_scale_painter.dart';

/// Tab 2: DaTuner-inspired precision chromatic tuner view.
class TunerPage extends StatefulWidget {
  const TunerPage({super.key, required this.isActive});

  final bool isActive;

  @override
  State<TunerPage> createState() => _TunerPageState();
}

class _TunerPageState extends State<TunerPage> {
  int? _lockedMidi;
  bool _showDbMeter = true;
  final _pitchTick = ValueNotifier<int>(0);
  AudioEngine? _boundEngine;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final engine = context.read<AudioEngine>();
    if (_boundEngine != engine) {
      _boundEngine?.latestPitch.removeListener(_onPitch);
      _boundEngine = engine;
      _boundEngine?.latestPitch.addListener(_onPitch);
    }
  }

  void _onPitch() {
    if (!widget.isActive) return;
    _pitchTick.value++;
  }

  @override
  void didUpdateWidget(covariant TunerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _pitchTick.value++;
    }
  }

  @override
  void dispose() {
    _boundEngine?.latestPitch.removeListener(_onPitch);
    _pitchTick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AcousticPalette.of(context);
    final settingsCtrl = context.watch<SettingsController>();
    final settings = settingsCtrl.settings;
    final engine = context.watch<AudioEngine>();
    final pitchPipe = context.read<PitchPipeService>();

    return ColoredBox(
      color: palette.canvasBackground,
      child: ValueListenableBuilder<int>(
        valueListenable: _pitchTick,
        builder: (context, _, __) {
          final frame = engine.latestPitch.value;
          final voiced = frame != null && frame.voiced;
          final rmsDb = frame?.rmsDb ?? -90.0;
          final effectiveGateDb = settings.autoSensitivity
              ? (frame?.effectiveGateDb ?? settings.noiseGateDb)
              : settings.noiseGateDb;
          final dbOffset = settings.dbDisplayOffset;
          final displayDb = dbOffset == 0
              ? rmsDb.clamp(-90.0, 0.0)
              : (rmsDb + dbOffset).clamp(0.0, 120.0);
          final displayGateDb = dbOffset == 0
              ? effectiveGateDb.clamp(-90.0, 0.0)
              : (effectiveGateDb + dbOffset).clamp(0.0, 120.0);
          final dbUnit = dbOffset == 0 ? 'dBFS' : 'dB';
          final belowGate = frame != null && rmsDb < effectiveGateDb;

          final displayMidi = _lockedMidi ?? (voiced ? frame.nearestMidi : 69);
          final targetHz = NoteUtils.midiToFrequency(
            displayMidi.toDouble(),
            a4Frequency: settings.a4Frequency,
            temperament: settings.temperament,
          );

          final double cents = voiced
              ? (_lockedMidi != null
                  ? NoteUtils.centsBetween(frame.frequencyHz, targetHz)
                  : frame.cents)
              : 0.0;
          final clampedCents = cents.clamp(-50.0, 50.0);
          final inTune = voiced && cents.abs() <= settings.inTuneToleranceCents;
          final noteColor = !voiced
              ? palette.textSecondary.withValues(alpha: 0.55)
              : (inTune
                  ? palette.inTuneColor
                  : palette.tuneColor(clampedCents.abs()));

          final parts = NoteUtils.midiToNoteParts(
            displayMidi,
            notation: settings.notationMode,
            accidental: settings.accidentalMode,
          );

          final neighbors = [
            displayMidi - 2,
            displayMidi - 1,
            displayMidi,
            displayMidi + 1,
            displayMidi + 2,
          ];

          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
              child: Column(
                children: [
                  // Top row: dB toggle, A4 summary, tuning fork (Pitch Pipe).
                  Row(
                    children: [
                      InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => setState(() => _showDbMeter = !_showDbMeter),
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _showDbMeter
                                ? palette.topBarBackground
                                : palette.cardBackground,
                            border: Border.all(color: palette.dividerColor),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            'dB',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: _showDbMeter
                                  ? Colors.white
                                  : palette.textSecondary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '半音调音 · A4 = ${settings.a4Frequency.toStringAsFixed(settings.a4Frequency == settings.a4Frequency.roundToDouble() ? 0 : 1)} Hz',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: palette.textPrimary,
                              ),
                            ),
                            Text(
                              _lockedMidi != null
                                  ? '锁定 ${NoteUtils.formatMidi(_lockedMidi!, notation: settings.notationMode, accidental: settings.accidentalMode)} · ${settings.autoSensitivity ? '自动门限' : '固定门限'} ${displayGateDb.toStringAsFixed(0)} $dbUnit'
                                  : (engine.isListening
                                      ? (settings.autoSensitivity
                                          ? '自动浮动门限 ${displayGateDb.toStringAsFixed(0)} $dbUnit'
                                          : '手动固定门限 ${displayGateDb.toStringAsFixed(0)} $dbUnit（可拖动左侧条）')
                                      : '已暂停监测'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: _lockedMidi != null
                                    ? palette.accentColor
                                    : (settings.autoSensitivity
                                        ? palette.textSecondary
                                        : palette.nearTuneColor),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '播放参考音（音叉）',
                        iconSize: 28,
                        color: palette.textPrimary,
                        onPressed: () {
                          pitchPipe.playMidi(
                            displayMidi,
                            a4Frequency: settings.a4Frequency,
                            durationSec: 1.1,
                          );
                        },
                        icon: const Icon(Icons.graphic_eq_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Middle stage: dB meter (left), big note display (center), neighbors (right).
                  Expanded(
                    child: Row(
                      children: [
                        if (_showDbMeter)
                          DbMeterBar(
                            rmsDb: rmsDb,
                            gateDb: effectiveGateDb,
                            displayOffset: dbOffset,
                            autoMode: settings.autoSensitivity,
                            active: voiced,
                            barColor: voiced ? noteColor : palette.inTuneColor,
                            palette: palette,
                            onManualGateChanged: (nextGateDbfs) {
                              if ((nextGateDbfs - settings.noiseGateDb).abs() >= 0.5) {
                                settingsCtrl.update(
                                  settings.copyWith(noiseGateDb: nextGateDbfs.roundToDouble()),
                                );
                              }
                            },
                          )
                        else
                          const SizedBox(width: 58),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              // Direction cue chip.
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: voiced
                                      ? noteColor.withValues(alpha: 0.14)
                                      : palette.cardBackground,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  !voiced
                                      ? (belowGate ? '低于门限' : '请发声...')
                                      : (inTune
                                          ? '✓ 音准稳定'
                                          : (cents < 0 ? '♭ 偏低' : '♯ 偏高')),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: noteColor,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              // Big DaTuner-style note name with superscript accidental & subscript octave.
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      parts.base,
                                      style: TextStyle(
                                        fontSize: 112,
                                        height: 0.92,
                                        fontWeight: FontWeight.w700,
                                        fontStyle: FontStyle.italic,
                                        color: noteColor,
                                      ),
                                    ),
                                    if (parts.accidental.isNotEmpty ||
                                        settings.showOctaveNumbers)
                                      Padding(
                                        padding: const EdgeInsets.only(left: 4, bottom: 10),
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              parts.accidental,
                                              style: TextStyle(
                                                fontSize: 42,
                                                height: 1.0,
                                                fontWeight: FontWeight.w700,
                                                color: noteColor,
                                              ),
                                            ),
                                            const SizedBox(height: 18),
                                            if (settings.showOctaveNumbers)
                                              Text(
                                                '${parts.octave}',
                                                style: TextStyle(
                                                  fontSize: 34,
                                                  height: 1.0,
                                                  fontWeight: FontWeight.w700,
                                                  color: noteColor,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (voiced) ...[
                                const SizedBox(height: 12),
                                Text(
                                  '置信度 ${(frame.confidence * 100).round()}% · ${displayDb.toStringAsFixed(0)} $dbUnit',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.textSecondary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        // Right neighboring note rail.
                        SizedBox(
                          width: 56,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: neighbors.map((m) {
                              if (m < NoteUtils.minPianoMidi ||
                                  m > NoteUtils.maxPianoMidi) {
                                return const SizedBox(height: 28);
                              }
                              final p = NoteUtils.midiToNoteParts(
                                m,
                                notation: settings.notationMode,
                                accidental: settings.accidentalMode,
                              );
                              final isCenter = m == displayMidi;
                              return InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  pitchPipe.playMidi(
                                    m,
                                    a4Frequency: settings.a4Frequency,
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 4,
                                  ),
                                  child: Text(
                                    p.format(showOctave: settings.showOctaveNumbers),
                                    style: TextStyle(
                                      fontSize: isCenter ? 22 : 17,
                                      fontWeight: isCenter
                                          ? FontWeight.w800
                                          : FontWeight.w500,
                                      fontStyle: FontStyle.italic,
                                      color: isCenter
                                          ? (voiced ? noteColor : palette.accentColor)
                                          : palette.textPrimary.withValues(alpha: 0.72),
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 8),

                  // Readout row: Hz (left) and Cents (right).
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          voiced ? NoteUtils.formatHz(frame.frequencyHz) : '--.- Hz',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: palette.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          voiced ? NoteUtils.formatCents(cents) : '--.- C',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: voiced ? noteColor : palette.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // -50 ... +50 precision scale + corner buttons.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () {
                              settingsCtrl.update(
                                settings.copyWith(autoSensitivity: true),
                              );
                            },
                            child: Tooltip(
                              message: 'A：自动浮动分贝门限（随环境底噪自适应）',
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: settings.autoSensitivity
                                      ? palette.accentColor.withValues(alpha: 0.22)
                                      : Colors.transparent,
                                  border: Border.all(
                                    color: settings.autoSensitivity
                                        ? palette.accentColor
                                        : palette.dividerColor,
                                    width: 1.5,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  'A',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                    color: settings.autoSensitivity
                                        ? palette.accentColor
                                        : palette.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () {
                              settingsCtrl.update(
                                settings.copyWith(autoSensitivity: false),
                              );
                            },
                            child: Tooltip(
                              message: 'M：手动固定分贝门限（可拖动左侧音量条调整）',
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: !settings.autoSensitivity
                                      ? palette.nearTuneColor.withValues(alpha: 0.22)
                                      : Colors.transparent,
                                  border: Border.all(
                                    color: !settings.autoSensitivity
                                        ? palette.nearTuneColor
                                        : palette.dividerColor,
                                    width: 1.5,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  'M',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                    color: !settings.autoSensitivity
                                        ? palette.nearTuneColor
                                        : palette.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: engine.isListening ? '暂停监测' : '开启监测',
                            onPressed: () {
                              if (engine.isListening) {
                                engine.stopListening();
                              } else {
                                engine.startListening();
                              }
                            },
                            icon: Icon(
                              engine.isListening
                                  ? Icons.pause_circle_outline_rounded
                                  : Icons.mic_rounded,
                              color: engine.isListening
                                  ? palette.textSecondary
                                  : palette.accentColor,
                            ),
                          ),
                        ],
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: SizedBox(
                            height: 82,
                            child: CustomPaint(
                              painter: TunerScalePainter(
                                cents: clampedCents,
                                active: voiced,
                                toleranceCents: settings.inTuneToleranceCents,
                                palette: palette,
                              ),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: _lockedMidi == null ? '锁定当前音高' : '解除锁定',
                        iconSize: 30,
                        color: _lockedMidi != null
                            ? palette.accentColor
                            : palette.textPrimary,
                        onPressed: () {
                          setState(() {
                            if (_lockedMidi != null) {
                              _lockedMidi = null;
                            } else {
                              _lockedMidi = voiced ? frame.nearestMidi : 69;
                            }
                          });
                        },
                        icon: Icon(
                          _lockedMidi != null
                              ? Icons.lock_rounded
                              : Icons.lock_open_rounded,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
