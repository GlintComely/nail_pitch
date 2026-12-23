import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../dsp/wav_codec.dart';

enum BeatAccent {
  mute,
  normal,
  accent,
}

/// Low-latency synthesized metronome using `audioplayers` SoundPool mode with
/// `AndroidAudioFocus.none` so clicks can run concurrently with mic pitch tracking.
class MetronomeService extends ChangeNotifier {
  MetronomeService();

  static const List<String> timeSignatures = [
    '2/4',
    '3/4',
    '4/4',
    '5/4',
    '6/8',
    '7/8',
  ];

  final AudioPlayer _accentPlayer = AudioPlayer();
  final AudioPlayer _normalPlayer = AudioPlayer();
  final AudioPlayer _subPlayer = AudioPlayer();

  bool _initialized = false;
  Future<void>? _initFuture;
  bool _starting = false;
  bool _isPlaying = false;
  int _bpm = 100;
  int _beatsPerBar = 4;
  int _beatUnit = 4;
  int _subdivision = 1; // 1, 2, 3, 4
  double _volume = 0.85;
  MetronomeTimbre _timbre = MetronomeTimbre.woodblock;

  List<BeatAccent> _pattern = [
    BeatAccent.accent,
    BeatAccent.normal,
    BeatAccent.normal,
    BeatAccent.normal,
  ];

  int _currentBeatIndex = -1;
  int _currentSubIndex = 0;

  Timer? _schedulerTimer;
  final Stopwatch _clock = Stopwatch();
  double _nextTickUs = 0.0;
  final List<int> _tapTimestampsMs = [];

  final Map<String, String> _cachedPaths = {};

  bool get isPlaying => _isPlaying;
  int get bpm => _bpm;
  int get beatsPerBar => _beatsPerBar;
  int get beatUnit => _beatUnit;
  int get subdivision => _subdivision;
  double get volume => _volume;
  MetronomeTimbre get timbre => _timbre;
  List<BeatAccent> get pattern => _pattern;
  int get currentBeatIndex => _currentBeatIndex;
  int get currentSubIndex => _currentSubIndex;
  String get timeSignatureLabel => '$_beatsPerBar/$_beatUnit';

  Future<void> _ensureInitialized() {
    if (_initialized) return Future<void>.value();
    return _initFuture ??= _doInit();
  }

  Future<void> _doInit() async {
    try {
      final ctx = AudioContext(
        android: const AudioContextAndroid(
          usageType: AndroidUsageType.game,
          contentType: AndroidContentType.sonification,
          audioFocus: AndroidAudioFocus.none,
        ),
      );
      for (final p in [_accentPlayer, _normalPlayer, _subPlayer]) {
        await p.setPlayerMode(PlayerMode.lowLatency);
        await p.setAudioContext(ctx);
        await p.setReleaseMode(ReleaseMode.stop);
        await p.setVolume(_volume);
      }

      await _prepareTimbreFiles(_timbre);
      _initialized = true;
    } finally {
      if (!_initialized) {
        _initFuture = null;
      }
    }
  }

  Future<void> _prepareTimbreFiles(MetronomeTimbre timbre) async {
    final dir = await getTemporaryDirectory();
    final base = Directory('${dir.path}${Platform.pathSeparator}metronome');
    await base.create(recursive: true);

    Future<String> writeIfMissing(MetronomeBeatRole role) async {
      final key = '${timbre.name}_${role.name}';
      final cached = _cachedPaths[key];
      if (cached != null && await File(cached).exists()) return cached;
      final path = '${base.path}${Platform.pathSeparator}$key.wav';
      final file = File(path);
      if (!await file.exists()) {
        final bytes = MetronomeSynth.generateClickWav(timbre: timbre, role: role);
        await file.writeAsBytes(bytes, flush: true);
      }
      _cachedPaths[key] = path;
      return path;
    }

    final accentPath = await writeIfMissing(MetronomeBeatRole.accent);
    final normalPath = await writeIfMissing(MetronomeBeatRole.normal);
    final subPath = await writeIfMissing(MetronomeBeatRole.subdivision);

    await _accentPlayer.setSource(DeviceFileSource(accentPath));
    await _normalPlayer.setSource(DeviceFileSource(normalPath));
    await _subPlayer.setSource(DeviceFileSource(subPath));
  }

  void setBpm(int value) {
    final clamped = value.clamp(30, 260);
    if (_bpm == clamped) return;
    _bpm = clamped;
    notifyListeners();
  }

  void stepBpm(int delta) => setBpm(_bpm + delta);

  void setTimeSignature(String sig) {
    final parts = sig.split('/');
    if (parts.length != 2) return;
    final beats = int.tryParse(parts[0]) ?? 4;
    final unit = int.tryParse(parts[1]) ?? 4;
    _beatsPerBar = beats.clamp(1, 12);
    _beatUnit = unit;
    _pattern = List<BeatAccent>.generate(_beatsPerBar, (i) {
      if (i == 0) return BeatAccent.accent;
      if (_beatsPerBar == 6 && i == 3) return BeatAccent.accent;
      return BeatAccent.normal;
    });
    _currentBeatIndex = -1;
    _currentSubIndex = 0;
    notifyListeners();
  }

  void cycleBeatAccent(int index) {
    if (index < 0 || index >= _pattern.length) return;
    final next = switch (_pattern[index]) {
      BeatAccent.accent => BeatAccent.normal,
      BeatAccent.normal => BeatAccent.mute,
      BeatAccent.mute => BeatAccent.accent,
    };
    _pattern = List<BeatAccent>.from(_pattern)..[index] = next;
    notifyListeners();
  }

  void setSubdivision(int value) {
    _subdivision = value.clamp(1, 4);
    _currentSubIndex = 0;
    notifyListeners();
  }

  Future<void> setVolume(double value) async {
    _volume = value.clamp(0.0, 1.0);
    for (final p in [_accentPlayer, _normalPlayer, _subPlayer]) {
      await p.setVolume(_volume);
    }
    notifyListeners();
  }

  Future<void> setTimbre(MetronomeTimbre value) async {
    if (_timbre == value) return;
    _timbre = value;
    if (_initialized) {
      await _prepareTimbreFiles(value);
    }
    notifyListeners();
  }

  /// Estimates BPM from recent tap intervals (keeps up to 5 intervals).
  void tapTempo() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_tapTimestampsMs.isNotEmpty && now - _tapTimestampsMs.last > 2400) {
      _tapTimestampsMs.clear();
    }
    _tapTimestampsMs.add(now);
    if (_tapTimestampsMs.length > 6) {
      _tapTimestampsMs.removeAt(0);
    }
    if (_tapTimestampsMs.length >= 2) {
      var sum = 0;
      for (int i = 1; i < _tapTimestampsMs.length; i++) {
        sum += _tapTimestampsMs[i] - _tapTimestampsMs[i - 1];
      }
      final avgMs = sum / (_tapTimestampsMs.length - 1);
      if (avgMs > 0) {
        setBpm((60000.0 / avgMs).round());
      }
    }
  }

  Future<void> toggle() async {
    if (_isPlaying) {
      stop();
    } else {
      await start();
    }
  }

  Future<void> start() async {
    if (_isPlaying || _starting) return;
    _starting = true;
    try {
      try {
        await _ensureInitialized();
      } catch (_) {
        // Keep visual pulsing usable even if audio backend fails in tests.
      }
      _isPlaying = true;
      _currentBeatIndex = -1;
      _currentSubIndex = 0;
      _clock
        ..reset()
        ..start();
      _nextTickUs = 0.0;
      notifyListeners();

      _schedulerTimer?.cancel();
      _schedulerTimer = Timer.periodic(
        const Duration(milliseconds: 4),
        (_) => _onSchedulerTick(),
      );
    } finally {
      _starting = false;
    }
  }

  void stop() {
    _schedulerTimer?.cancel();
    _schedulerTimer = null;
    _clock.stop();
    _isPlaying = false;
    _currentBeatIndex = -1;
    _currentSubIndex = 0;
    notifyListeners();
  }

  void _onSchedulerTick() {
    if (!_isPlaying) return;
    final nowUs = _clock.elapsedMicroseconds.toDouble();
    if (nowUs < _nextTickUs) return;

    final beatUs = 60000000.0 / _bpm;
    final stepUs = beatUs / _subdivision;

    final isMainBeat = _currentSubIndex == 0;
    if (isMainBeat) {
      _currentBeatIndex = (_currentBeatIndex + 1) % _beatsPerBar;
      final accent = _pattern[_currentBeatIndex];
      _triggerSound(
        isMainBeat: true,
        accent: accent,
      );
    } else {
      _triggerSound(
        isMainBeat: false,
        accent: BeatAccent.normal,
      );
    }

    _currentSubIndex = (_currentSubIndex + 1) % _subdivision;
    _nextTickUs += stepUs;
    if (_nextTickUs < nowUs - stepUs) {
      // Recover cleanly after app stall/backgrounding.
      _nextTickUs = nowUs + stepUs;
    }
    notifyListeners();
  }

  void _triggerSound({required bool isMainBeat, required BeatAccent accent}) {
    if (!_initialized || accent == BeatAccent.mute) return;
    final player = isMainBeat
        ? (accent == BeatAccent.accent ? _accentPlayer : _normalPlayer)
        : _subPlayer;
    unawaited(
      player.stop().then((_) => player.resume()).catchError((Object _) {}),
    );
  }

  @override
  void dispose() {
    stop();
    unawaited(_accentPlayer.dispose());
    unawaited(_normalPlayer.dispose());
    unawaited(_subPlayer.dispose());
    super.dispose();
  }
}
