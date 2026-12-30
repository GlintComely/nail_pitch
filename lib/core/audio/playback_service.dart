import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// Wraps `audioplayers` to play back saved WAV recordings and expose an accurate
/// playback clock (`positionMs`) that drives the Pitch Roll playhead.
class PlaybackService extends ChangeNotifier {
  PlaybackService() {
    _configFuture = _configure();
  }

  final AudioPlayer _player = AudioPlayer();
  late final Future<void> _configFuture;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<PlayerState>? _stateSub;

  String? _loadedPath;
  bool _isPlaying = false;
  bool _completed = false;
  double _durationMs = 0.0;
  final ValueNotifier<double> positionMs = ValueNotifier<double>(0.0);

  final Stopwatch _wallClock = Stopwatch()..start();
  double _anchorPosMs = 0.0;
  int _anchorWallUs = 0;

  String? get loadedPath => _loadedPath;
  bool get isPlaying => _isPlaying;
  double get durationMs => _durationMs;

  /// Smoothly interpolates playback position between Android MediaPlayer's
  /// ~200 ms position callbacks so Pitch Roll scrolls at 60/120 fps.
  double interpolatedPositionMs() {
    if (!_isPlaying) return positionMs.value;
    final elapsedMs =
        (_wallClock.elapsedMicroseconds - _anchorWallUs) / 1000.0;
    final maxMs = _durationMs > 0 ? _durationMs : double.infinity;
    return (_anchorPosMs + elapsedMs.clamp(0.0, 260.0)).clamp(0.0, maxMs);
  }

  Future<void> _configure() async {
    await _player.setPlayerMode(PlayerMode.mediaPlayer);
    await _player.setAudioContext(
      AudioContext(
        android: const AudioContextAndroid(
          usageType: AndroidUsageType.media,
          contentType: AndroidContentType.music,
          // Do not steal AudioFocus from the live microphone stream.
          audioFocus: AndroidAudioFocus.none,
        ),
      ),
    );
    _posSub = _player.onPositionChanged.listen((d) {
      final ms = d.inMilliseconds.toDouble();
      _anchorPosMs = ms;
      _anchorWallUs = _wallClock.elapsedMicroseconds;
      positionMs.value = ms;
    });
    _durSub = _player.onDurationChanged.listen((d) {
      _durationMs = d.inMilliseconds.toDouble();
      notifyListeners();
    });
    _stateSub = _player.onPlayerStateChanged.listen((state) {
      _isPlaying = state == PlayerState.playing;
      _anchorPosMs = positionMs.value;
      _anchorWallUs = _wallClock.elapsedMicroseconds;
      if (state == PlayerState.completed) {
        _completed = true;
        _anchorPosMs = 0.0;
        positionMs.value = 0.0;
      } else if (state == PlayerState.playing) {
        _completed = false;
      }
      notifyListeners();
    });
  }

  Future<void> loadFile(String path, {double fallbackDurationMs = 0.0}) async {
    await _configFuture;
    _loadedPath = path;
    _completed = false;
    _durationMs = fallbackDurationMs;
    positionMs.value = 0.0;
    await _player.setSource(DeviceFileSource(path));
    notifyListeners();
  }

  Future<void> play() async {
    await _configFuture;
    final path = _loadedPath;
    if (path == null) return;
    if (_completed) {
      _completed = false;
      positionMs.value = 0.0;
      await _player.play(DeviceFileSource(path));
      return;
    }
    await _player.resume();
  }

  Future<void> pause() async {
    await _configFuture;
    await _player.pause();
  }

  Future<void> stop() async {
    await _configFuture;
    _completed = false;
    await _player.stop();
    positionMs.value = 0.0;
    notifyListeners();
  }

  Future<void> seek(double targetMs) async {
    await _configFuture;
    _completed = false;
    final clamped = _durationMs > 0
        ? targetMs.clamp(0.0, _durationMs)
        : targetMs.clamp(0.0, double.infinity);
    positionMs.value = clamped;
    _anchorPosMs = clamped;
    _anchorWallUs = _wallClock.elapsedMicroseconds;
    await _player.seek(Duration(milliseconds: clamped.round()));
  }

  @override
  void dispose() {
    unawaited(_posSub?.cancel());
    unawaited(_durSub?.cancel());
    unawaited(_stateSub?.cancel());
    unawaited(_player.dispose());
    positionMs.dispose();
    super.dispose();
  }
}
