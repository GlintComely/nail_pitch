import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../../core/audio/audio_engine.dart';
import '../../../core/audio/pitch_pipe_service.dart';
import '../../../core/audio/playback_service.dart';
import '../../../core/dsp/note_utils.dart';
import '../../../core/models/pitch_frame.dart';
import '../../../core/models/pitch_session.dart';
import '../../../core/storage/session_repository.dart';
import '../../../core/storage/settings_controller.dart';
import '../../../core/theme/acoustic_theme.dart';
import 'widgets/cents_meter_hud.dart';
import 'widgets/piano_roll_canvas.dart';
import 'widgets/transport_bar.dart';

/// Tab 1: Vocal Pitch Monitor-style real-time & playback piano roll.
class PitchRollPage extends StatefulWidget {
  const PitchRollPage({super.key, required this.isActive});

  final bool isActive;

  @override
  State<PitchRollPage> createState() => _PitchRollPageState();
}

class _PitchRollPageState extends State<PitchRollPage>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _centerMidiNotifier = ValueNotifier<double>(60.0);
  double _targetCenterMidi = 60.0;
  double _lowBoundMidi = 40.0;
  double _highBoundMidi = 92.0;
  double _lastCanvasHeight = 600.0;
  double _semitoneHeight = 20.0;
  double? _overrideSecondsPerScreen;

  bool _autoFollow = true;
  int _outOfZoneStreak = 0;
  DateTime _userPanCooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);

  late final Ticker _frameTicker;
  Duration? _lastTickElapsed;
  AudioEngine? _boundEngine;
  PlaybackService? _boundPlayback;

  // Lightweight gated notifiers so hidden tabs never trigger repaints/rebuilds
  // while scrolling Settings or using other tabs.
  final _canvasTick = ValueNotifier<int>(0);
  final _hudTick = ValueNotifier<int>(0);
  final _recSeconds = ValueNotifier<int>(0);

  // Loaded playback session state.
  PitchSession? _loadedSession;
  List<PitchFrame> _playbackFrames = const [];
  bool _inPlaybackMode = false;
  double? _scrubTimeMs;

  @override
  void initState() {
    super.initState();
    _frameTicker = createTicker(_onFrameTick);
  }

  @override
  void didUpdateWidget(covariant PitchRollPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isActive && oldWidget.isActive) {
      if (_frameTicker.isActive) _frameTicker.stop();
    } else if (widget.isActive && !oldWidget.isActive) {
      _canvasTick.value++;
      _hudTick.value++;
      _syncFrameTicker();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final engine = context.read<AudioEngine>();
    final playback = context.read<PlaybackService>();
    if (_boundEngine != engine) {
      _boundEngine?.removeListener(_syncFrameTicker);
      _boundEngine?.latestPitch.removeListener(_onLivePitchForFollow);
      _boundEngine?.historyTick.removeListener(_onEngineHistoryTick);
      _boundEngine?.currentTimeMs.removeListener(_onEngineTimeTick);
      _boundEngine = engine;
      _boundEngine?.addListener(_syncFrameTicker);
      _boundEngine?.latestPitch.addListener(_onLivePitchForFollow);
      _boundEngine?.historyTick.addListener(_onEngineHistoryTick);
      _boundEngine?.currentTimeMs.addListener(_onEngineTimeTick);
    }
    if (_boundPlayback != playback) {
      _boundPlayback?.removeListener(_syncFrameTicker);
      _boundPlayback?.positionMs.removeListener(_onPlaybackPosForFollow);
      _boundPlayback = playback;
      _boundPlayback?.addListener(_syncFrameTicker);
      _boundPlayback?.positionMs.addListener(_onPlaybackPosForFollow);
    }
    _syncFrameTicker();
  }

  bool get _needsSmoothScroll {
    if (!widget.isActive) return false;
    if (_inPlaybackMode) {
      return (_boundPlayback?.isPlaying ?? false) && _scrubTimeMs == null;
    }
    return _boundEngine?.isListening ?? false;
  }

  bool get _needsLazyGlide =>
      widget.isActive && (_targetCenterMidi - _centerMidiNotifier.value).abs() >= 0.02;

  void _syncFrameTicker() {
    if (!mounted) return;
    if (_needsSmoothScroll || _needsLazyGlide) {
      if (!_frameTicker.isActive) {
        _lastTickElapsed = null;
        _frameTicker.start();
      }
    } else if (_frameTicker.isActive) {
      _frameTicker.stop();
    }
  }

  void _onEngineHistoryTick() {
    if (!widget.isActive || _inPlaybackMode) return;
    if (!_frameTicker.isActive) _canvasTick.value++;
  }

  void _onEngineTimeTick() {
    final engine = _boundEngine;
    if (engine == null) return;
    if (engine.isRecording) {
      final sec = (engine.recordingDurationMs / 1000.0).floor();
      if (sec != _recSeconds.value) _recSeconds.value = sec;
    }
    if (!widget.isActive || _inPlaybackMode) return;
    if (!_frameTicker.isActive) _canvasTick.value++;
  }

  void _onLivePitchForFollow() {
    if (!widget.isActive || _inPlaybackMode) return;
    _hudTick.value++;
    _considerLazyFollow(_boundEngine?.latestPitch.value);
  }

  void _onPlaybackPosForFollow() {
    if (!widget.isActive || !_inPlaybackMode || _scrubTimeMs != null) return;
    final pos = _boundPlayback?.positionMs.value ?? 0.0;
    if (!_frameTicker.isActive) _canvasTick.value++;
    _hudTick.value++;
    _considerLazyFollow(_nearestVoicedFrame(_playbackFrames, pos));
  }

  /// Lazy (dead-zone) follow: ignores notes staying inside the calm middle band
  /// and requires 3 consecutive out-of-zone voiced frames before gently gliding
  /// the keyboard so the view never jumps erratically.
  void _considerLazyFollow(PitchFrame? frame) {
    if (!mounted || !widget.isActive || !_autoFollow || frame == null || !frame.voiced) {
      _outOfZoneStreak = 0;
      return;
    }
    if (DateTime.now().isBefore(_userPanCooldownUntil)) {
      _outOfZoneStreak = 0;
      return;
    }

    final halfVisible = (_lastCanvasHeight / 2) / _semitoneHeight;
    final deadHalf = (halfVisible * 0.48).clamp(2.2, math.max(2.2, halfVisible - 1.5));
    final diff = frame.midiFloat - _targetCenterMidi;

    if (diff.abs() <= deadHalf) {
      _outOfZoneStreak = 0;
      return;
    }

    _outOfZoneStreak++;
    if (_outOfZoneStreak < 3) return;
    _outOfZoneStreak = 0;

    final comfyOffset = deadHalf * 0.65;
    final desired = diff > 0
        ? frame.midiFloat - comfyOffset
        : frame.midiFloat + comfyOffset;
    _targetCenterMidi = desired.clamp(_lowBoundMidi, _highBoundMidi);
    _ensureTickerRunning();
  }

  void _ensureTickerRunning() {
    _syncFrameTicker();
  }

  void _onFrameTick(Duration elapsed) {
    final prev = _lastTickElapsed;
    _lastTickElapsed = elapsed;
    final dt = prev == null
        ? 0.016
        : ((elapsed - prev).inMicroseconds / 1e6).clamp(0.001, 0.06);

    final current = _centerMidiNotifier.value;
    final diff = _targetCenterMidi - current;
    if (diff.abs() >= 0.02) {
      final dampingStep = diff * (1.0 - math.exp(-dt * 3.4));
      final maxStep = 10.0 * dt;
      final step = dampingStep.clamp(-maxStep, maxStep);
      _centerMidiNotifier.value =
          (current + step).clamp(_lowBoundMidi, _highBoundMidi);
    } else if (diff != 0.0) {
      _centerMidiNotifier.value = _targetCenterMidi;
    }

    if (_needsSmoothScroll) {
      _canvasTick.value++;
    } else if (!_needsLazyGlide) {
      _frameTicker.stop();
    }
  }

  @override
  void dispose() {
    _boundEngine?.removeListener(_syncFrameTicker);
    _boundEngine?.latestPitch.removeListener(_onLivePitchForFollow);
    _boundEngine?.historyTick.removeListener(_onEngineHistoryTick);
    _boundEngine?.currentTimeMs.removeListener(_onEngineTimeTick);
    _boundPlayback?.removeListener(_syncFrameTicker);
    _boundPlayback?.positionMs.removeListener(_onPlaybackPosForFollow);
    _frameTicker.dispose();
    _centerMidiNotifier.dispose();
    _canvasTick.dispose();
    _hudTick.dispose();
    _recSeconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AcousticPalette.of(context);
    final settingsCtrl = context.watch<SettingsController>();
    final settings = settingsCtrl.settings;
    final engine = context.watch<AudioEngine>();
    final playback = context.watch<PlaybackService>();
    final repo = context.watch<SessionRepository>();
    final pitchPipe = context.read<PitchPipeService>();

    final secPerScreen =
        _overrideSecondsPerScreen ?? settings.scrollSpeedSecondsPerScreen;
    // Keep live unrecorded pitch frames strictly inside the visible plot window
    // (from playhead back to the piano key rail, plus a tiny interpolation margin).
    final liveRetentionMs =
        secPerScreen * PianoRollCanvas.playheadFraction * 1000.0 + 300.0;
    engine.setLiveRetentionMs(liveRetentionMs);

    final activeFrames = _inPlaybackMode ? _playbackFrames : engine.pitchHistory;

    double resolvePlayheadMs() {
      if (_inPlaybackMode) {
        return _scrubTimeMs ?? playback.interpolatedPositionMs();
      }
      return engine.interpolatedTimeMs();
    }

    PitchFrame? resolveHudFrame() {
      if (_inPlaybackMode) {
        return _nearestVoicedFrame(
          _playbackFrames,
          _scrubTimeMs ?? playback.positionMs.value,
        );
      }
      return engine.latestPitch.value;
    }

    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  _lastCanvasHeight = constraints.maxHeight;
                  final halfVisibleSemitones =
                      (constraints.maxHeight / 2) / _semitoneHeight;
                  final minCenter = (NoteUtils.minPianoMidi - 0.5 + halfVisibleSemitones)
                      .clamp(NoteUtils.minPianoMidi.toDouble(), NoteUtils.maxPianoMidi.toDouble());
                  final maxCenter = (NoteUtils.maxPianoMidi + 0.5 - halfVisibleSemitones)
                      .clamp(NoteUtils.minPianoMidi.toDouble(), NoteUtils.maxPianoMidi.toDouble());
                  final lowBound = minCenter <= maxCenter ? minCenter : 60.0;
                  final highBound = minCenter <= maxCenter ? maxCenter : 60.0;
                  _lowBoundMidi = lowBound;
                  _highBoundMidi = highBound;
                  final clampedNow = _centerMidiNotifier.value.clamp(lowBound, highBound);
                  if (clampedNow != _centerMidiNotifier.value) {
                    _centerMidiNotifier.value = clampedNow;
                  }

                  return PianoRollCanvas(
                    frames: activeFrames,
                    repaintListenable: _canvasTick,
                    centerMidiNotifier: _centerMidiNotifier,
                    playheadTimeMs: resolvePlayheadMs,
                    clipAtPlayhead: !_inPlaybackMode,
                    settings: settings,
                    palette: palette,
                    semitoneHeight: _semitoneHeight,
                    secondsPerScreen: secPerScreen,
                    onPanChanged: (deltaTimeMs, deltaMidi) {
                      if (deltaMidi.abs() > 0.001) {
                        _userPanCooldownUntil =
                            DateTime.now().add(const Duration(milliseconds: 2500));
                        _outOfZoneStreak = 0;
                        final next = (_centerMidiNotifier.value + deltaMidi)
                            .clamp(lowBound, highBound);
                        _centerMidiNotifier.value = next;
                        _targetCenterMidi = next;
                      }
                      if (_inPlaybackMode && deltaTimeMs.abs() > 0.01) {
                        final totalMs = playback.durationMs > 0
                            ? playback.durationMs
                            : (_loadedSession?.durationMs ?? 0.0);
                        final base = _scrubTimeMs ?? playback.positionMs.value;
                        _scrubTimeMs = (base + deltaTimeMs).clamp(0.0, totalMs);
                        _syncFrameTicker();
                        _canvasTick.value++;
                        _hudTick.value++;
                      }
                    },
                    onPanEnd: () {
                      final target = _scrubTimeMs;
                      _scrubTimeMs = null;
                      if (_inPlaybackMode && target != null) {
                        playback.seek(target);
                      }
                      _syncFrameTicker();
                    },
                    onZoomChanged: (nextH, nextSec) {
                      setState(() {
                        _semitoneHeight = nextH;
                        _overrideSecondsPerScreen = nextSec;
                      });
                    },
                    onKeyTapped: (midi) {
                      if (settings.playKeyPreviewSound) {
                        pitchPipe.playMidi(midi, a4Frequency: settings.a4Frequency);
                      }
                    },
                  );
                },
              ),

              // Floating top HUD (Note + Hz + Cents + -50C..+50C bar).
              Positioned(
                top: 12,
                left: PianoRollCanvas.keyRailWidth + 10,
                right: 12,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ValueListenableBuilder<int>(
                    valueListenable: _hudTick,
                    builder: (context, _, __) {
                      return CentsMeterHud(
                        frame: resolveHudFrame(),
                        settings: settings,
                        statusLabel: _inPlaybackMode && _loadedSession != null
                            ? '回放 · ${_loadedSession!.name}'
                            : null,
                        onDismissStatus: _inPlaybackMode
                            ? () => _exitPlayback(playback, engine)
                            : null,
                      );
                    },
                  ),
                ),
              ),

              // Permission / monitor prompt pill when mic is not active.
              if (!_inPlaybackMode && !engine.isListening)
                Positioned(
                  bottom: 16,
                  left: PianoRollCanvas.keyRailWidth + 16,
                  right: 16,
                  child: Center(
                    child: _MicPromptBanner(
                      permissionState: engine.permissionState,
                      errorMessage: engine.errorMessage,
                      palette: palette,
                      onAction: () async {
                        if (engine.permissionState ==
                            MicPermissionState.permanentlyDenied) {
                          await openAppSettings();
                        } else {
                          await engine.startListening();
                        }
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_inPlaybackMode && _loadedSession != null)
          _PlaybackScrubberBar(
            playback: playback,
            fallbackDurationMs: _loadedSession!.durationMs,
            palette: palette,
          ),
        ValueListenableBuilder<int>(
          valueListenable: _recSeconds,
          builder: (context, _, __) {
            final hasSession = _loadedSession != null || repo.sessions.isNotEmpty;
            return TransportBar(
              isRecording: engine.isRecording,
              isPlaying: playback.isPlaying,
              hasPlayableSession: hasSession,
              autoFollow: _autoFollow,
              recordingDurationMs: engine.recordingDurationMs,
              sessionCount: repo.sessions.length,
              onOpenSessions: () =>
                  _showSessionsSheet(context, repo, playback, engine, palette),
              onRewind: () {
                if (_inPlaybackMode) {
                  playback.seek(0.0);
                }
              },
              onPlayPause: () => _handlePlayPause(playback, repo),
              onToggleRecord: () => _handleToggleRecord(engine, playback),
              onCenterFollow: () {
                final latest = engine.latestPitch.value;
                setState(() {
                  _userPanCooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);
                  if (_autoFollow && !_inPlaybackMode) {
                    if (latest != null && latest.voiced) {
                      final desired = latest.midiFloat.clamp(_lowBoundMidi, _highBoundMidi);
                      if ((desired - _centerMidiNotifier.value).abs() < 1.5) {
                        _autoFollow = false;
                      } else {
                        _targetCenterMidi = desired;
                        _ensureTickerRunning();
                      }
                    } else {
                      _autoFollow = false;
                    }
                  } else {
                    _autoFollow = true;
                    _targetCenterMidi = (latest != null && latest.voiced)
                        ? latest.midiFloat.clamp(_lowBoundMidi, _highBoundMidi)
                        : 60.0.clamp(_lowBoundMidi, _highBoundMidi);
                    _ensureTickerRunning();
                  }
                });
              },
            );
          },
        ),
      ],
    );
  }

  Future<void> _handleToggleRecord(
    AudioEngine engine,
    PlaybackService playback,
  ) async {
    if (engine.isRecording) {
      final saved = await engine.stopRecording();
      _recSeconds.value = 0;
      if (saved != null && mounted) {
        final frames = await context.read<SessionRepository>().loadFrames(saved);
        try {
          await playback.loadFile(saved.audioPath, fallbackDurationMs: saved.durationMs);
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('录音已保存，但回放加载失败')),
            );
          }
          return;
        }
        double? firstMidi;
        for (final f in frames) {
          if (f.voiced) {
            firstMidi = f.midiFloat;
            break;
          }
        }
        setState(() {
          _loadedSession = saved;
          _playbackFrames = frames;
          _inPlaybackMode = true;
          _autoFollow = true;
          if (firstMidi != null) {
            final c = firstMidi.clamp(_lowBoundMidi, _highBoundMidi);
            _centerMidiNotifier.value = c;
            _targetCenterMidi = c;
          }
        });
        _syncFrameTicker();
        _canvasTick.value++;
        _hudTick.value++;
      }
      return;
    }

    if (playback.isPlaying) {
      await playback.pause();
    }
    _recSeconds.value = 0;
    setState(() {
      _inPlaybackMode = false;
      _autoFollow = true;
    });
    _syncFrameTicker();
    await engine.startRecording();
  }

  Future<void> _handlePlayPause(
    PlaybackService playback,
    SessionRepository repo,
  ) async {
    if (playback.isPlaying) {
      await playback.pause();
      return;
    }
    if (_loadedSession == null) {
      if (repo.sessions.isEmpty) return;
      await _loadSession(repo.sessions.first, repo, playback);
    } else if (!_inPlaybackMode) {
      setState(() => _inPlaybackMode = true);
      _syncFrameTicker();
    }
    await playback.play();
  }

  Future<void> _loadSession(
    PitchSession session,
    SessionRepository repo,
    PlaybackService playback,
  ) async {
    final frames = await repo.loadFrames(session);
    try {
      await playback.loadFile(session.audioPath, fallbackDurationMs: session.durationMs);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('录音文件无法读取或已损坏')),
        );
      }
      return;
    }
    if (!mounted) return;
    double? avgMidi;
    final voiced = frames.where((f) => f.voiced).toList();
    if (voiced.isNotEmpty) {
      avgMidi = voiced.map((f) => f.midiFloat).reduce((a, b) => a + b) / voiced.length;
    }
    setState(() {
      _loadedSession = session;
      _playbackFrames = frames;
      _inPlaybackMode = true;
      if (avgMidi != null) {
        final clamped = avgMidi.clamp(_lowBoundMidi, _highBoundMidi);
        _centerMidiNotifier.value = clamped;
        _targetCenterMidi = clamped;
      }
    });
    _syncFrameTicker();
    _canvasTick.value++;
    _hudTick.value++;
  }

  Future<void> _exitPlayback(
    PlaybackService playback,
    AudioEngine engine,
  ) async {
    await playback.pause();
    if (!engine.isListening && !engine.isRecording) {
      await engine.startListening(requestPermission: false);
    }
    if (!mounted) return;
    setState(() {
      _inPlaybackMode = false;
      _autoFollow = true;
    });
    _syncFrameTicker();
    _canvasTick.value++;
    _hudTick.value++;
  }

  PitchFrame? _nearestVoicedFrame(List<PitchFrame> frames, double targetMs) {
    if (frames.isEmpty) return null;
    int l = 0, r = frames.length - 1;
    while (l < r) {
      final mid = (l + r) >> 1;
      if (frames[mid].timestampMs < targetMs) {
        l = mid + 1;
      } else {
        r = mid;
      }
    }
    final candidate = frames[l];
    if ((candidate.timestampMs - targetMs).abs() <= 140 && candidate.voiced) {
      return candidate;
    }
    if (l > 0 &&
        (frames[l - 1].timestampMs - targetMs).abs() <= 140 &&
        frames[l - 1].voiced) {
      return frames[l - 1];
    }
    return null;
  }

  void _showSessionsSheet(
    BuildContext context,
    SessionRepository repo,
    PlaybackService playback,
    AudioEngine engine,
    AcousticPalette palette,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.panelBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return Consumer<SessionRepository>(
          builder: (ctx, repository, _) {
            final sessions = repository.sessions;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '历史录音',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: palette.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        if (_inPlaybackMode)
                          TextButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _exitPlayback(playback, engine);
                            },
                            child: const Text('返回实时监听'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (sessions.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Text(
                            '还没有录音，点击底部红色按钮开始录制。',
                            style: TextStyle(color: palette.textSecondary),
                          ),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 320),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: sessions.length,
                          separatorBuilder: (_, __) =>
                              Divider(color: palette.dividerColor, height: 1),
                          itemBuilder: (_, i) {
                            final s = sessions[i];
                            final selected = _loadedSession?.id == s.id && _inPlaybackMode;
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                selected
                                    ? Icons.graphic_eq_rounded
                                    : Icons.audiotrack_rounded,
                                color: selected
                                    ? palette.accentColor
                                    : palette.textSecondary,
                              ),
                              title: Text(
                                s.name,
                                style: TextStyle(
                                  color: palette.textPrimary,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                              subtitle: Text(
                                '${NoteUtils.formatDuration(s.durationMs)} · ${s.sampleRate ~/ 1000} kHz',
                                style: TextStyle(color: palette.textSecondary, fontSize: 12),
                              ),
                              trailing: IconButton(
                                icon: Icon(
                                  Icons.delete_outline,
                                  color: palette.textSecondary,
                                  size: 20,
                                ),
                                onPressed: () async {
                                  if (_loadedSession?.id == s.id) {
                                    await playback.stop();
                                    setState(() {
                                      _loadedSession = null;
                                      _playbackFrames = const [];
                                      _inPlaybackMode = false;
                                    });
                                    _syncFrameTicker();
                                  }
                                  await repository.deleteSession(s);
                                },
                              ),
                              onTap: () async {
                                if (engine.isRecording) return;
                                Navigator.pop(ctx);
                                await _loadSession(s, repository, playback);
                                await playback.play();
                              },
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _PlaybackScrubberBar extends StatefulWidget {
  const _PlaybackScrubberBar({
    required this.playback,
    required this.fallbackDurationMs,
    required this.palette,
  });

  final PlaybackService playback;
  final double fallbackDurationMs;
  final AcousticPalette palette;

  @override
  State<_PlaybackScrubberBar> createState() => _PlaybackScrubberBarState();
}

class _PlaybackScrubberBarState extends State<_PlaybackScrubberBar> {
  double? _dragMs;

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final totalMs = math.max(
      1.0,
      widget.playback.durationMs > 0
          ? widget.playback.durationMs
          : widget.fallbackDurationMs,
    );
    return Container(
      color: palette.panelBackground,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: ValueListenableBuilder<double>(
        valueListenable: widget.playback.positionMs,
        builder: (context, posMs, _) {
          final clamped = (_dragMs ?? posMs).clamp(0.0, totalMs);
          return Row(
            children: [
              Text(
                NoteUtils.formatDuration(clamped),
                style: TextStyle(
                  fontSize: 11,
                  color: palette.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2.5,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                  ),
                  child: Slider(
                    value: clamped,
                    min: 0.0,
                    max: totalMs,
                    onChanged: (v) => setState(() => _dragMs = v),
                    onChangeEnd: (v) {
                      setState(() => _dragMs = null);
                      widget.playback.seek(v);
                    },
                  ),
                ),
              ),
              Text(
                NoteUtils.formatDuration(totalMs),
                style: TextStyle(
                  fontSize: 11,
                  color: palette.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MicPromptBanner extends StatelessWidget {
  const _MicPromptBanner({
    required this.permissionState,
    required this.errorMessage,
    required this.palette,
    required this.onAction,
  });

  final MicPermissionState permissionState;
  final String? errorMessage;
  final AcousticPalette palette;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final permDenied = permissionState == MicPermissionState.permanentlyDenied;
    final msg = errorMessage ??
        (permDenied
            ? '麦克风权限被拒绝，请前往系统设置开启'
            : '点击开启麦克风实时音高监测');
    return Material(
      color: palette.hudBackground,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onAction,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: palette.accentColor.withValues(alpha: 0.6)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.mic_rounded, color: palette.accentColor, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  msg,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
