import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// Wraps `audioplayers` to play back saved WAV recordings and expose an accurate
/// playback clock (`positionMs`) that drives the Pitch Roll playhead.
class PlaybackService extends ChangeNotifier {
  PlaybackService() {
    _configure();
  }

  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<PlayerState>? _stateSub;

  String? _loadedPath;
  bool _isPlaying = false;
  double _durationMs = 0.0;
  final ValueNotifier<double> positionMs = ValueNotifier<double>(0.0);

  String? get loadedPath => _loadedPath;
  bool get isPlaying => _isPlaying;
  double get durationMs => _durationMs;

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
      positionMs.value = d.inMilliseconds.toDouble();
    });
    _durSub = _player.onDurationChanged.listen((d) {
      _durationMs = d.inMilliseconds.toDouble();
      notifyListeners();
    });
    _stateSub = _player.onPlayerStateChanged.listen((state) {
      _isPlaying = state == PlayerState.playing;
      if (state == PlayerState.completed) {
        positionMs.value = 0.0;
      }
      notifyListeners();
    });
  }

  Future<void> loadFile(String path, {double fallbackDurationMs = 0.0}) async {
    _loadedPath = path;
    _durationMs = fallbackDurationMs;
    positionMs.value = 0.0;
    await _player.setSource(DeviceFileSource(path));
    notifyListeners();
  }

  Future<void> play() async {
    if (_loadedPath == null) return;
    await _player.resume();
  }

  Future<void> pause() async {
    await _player.pause();
  }

  Future<void> stop() async {
    await _player.stop();
    positionMs.value = 0.0;
    notifyListeners();
  }

  Future<void> seek(double targetMs) async {
    final clamped = _durationMs > 0
        ? targetMs.clamp(0.0, _durationMs)
        : targetMs.clamp(0.0, double.infinity);
    positionMs.value = clamped;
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
