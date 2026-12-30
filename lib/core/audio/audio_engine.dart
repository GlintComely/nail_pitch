import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../dsp/dsp_isolate.dart';
import '../dsp/wav_codec.dart';
import '../models/app_settings.dart';
import '../models/pitch_frame.dart';
import '../models/pitch_session.dart';
import '../models/spectrum_frame.dart';
import '../storage/session_repository.dart';

enum MicPermissionState {
  unknown,
  granted,
  denied,
  permanentlyDenied,
}

/// Shared singleton audio capture engine feeding Pitch Roll, Tuner, and Spectrum
/// tabs from a single microphone PCM stream without restarting when tabs switch.
class AudioEngine extends ChangeNotifier {
  AudioEngine({
    required this.sessionRepository,
    required AppSettings initialSettings,
  }) : _settings = initialSettings;

  final SessionRepository sessionRepository;

  AudioRecorder _recorder = AudioRecorder();
  final DspIsolateClient _dsp = DspIsolateClient();

  StreamSubscription<Uint8List>? _pcmSub;
  StreamSubscription<DspOutput>? _dspSub;

  AppSettings _settings;
  MicPermissionState _permissionState = MicPermissionState.unknown;
  bool _isListening = false;
  bool _isRecording = false;
  bool _spectrumEnabled = false;
  bool _starting = false;
  String? _errorMessage;

  StreamingWavWriter? _wavWriter;
  String? _currentRecId;
  String? _currentRecAudioPath;
  int _activeSampleRate = 44100;
  int _totalSamplesReceived = 0;
  int _streamEpoch = 0;
  String? _activeInputLabel;

  // Smooth wall-clock interpolator so 60/120 Hz displays scroll smoothly
  // between PCM callbacks regardless of Android buffer size.
  final Stopwatch _wallClock = Stopwatch()..start();
  double _anchorAudioMs = 0.0;
  int _anchorWallUs = 0;
  double _avgChunkMs = 24.0;
  double _lastDisplayMs = 0.0;

  final List<PitchFrame> _pitchHistory = <PitchFrame>[];
  static const int _maxLiveFrames = 4000;
  double _liveRetentionMs = 6000.0;

  final ValueNotifier<PitchFrame?> latestPitch = ValueNotifier<PitchFrame?>(null);
  final ValueNotifier<SpectrumFrame?> latestSpectrum =
      ValueNotifier<SpectrumFrame?>(null);
  final ValueNotifier<int> historyTick = ValueNotifier<int>(0);
  final ValueNotifier<double> currentTimeMs = ValueNotifier<double>(0.0);

  MicPermissionState get permissionState => _permissionState;
  bool get isListening => _isListening;
  bool get isRecording => _isRecording;
  bool get isSpectrumEnabled => _spectrumEnabled;
  String? get errorMessage => _errorMessage;
  int get activeSampleRate => _activeSampleRate;
  String? get activeInputLabel => _activeInputLabel;
  List<PitchFrame> get pitchHistory => _pitchHistory;
  double get recordingDurationMs => _wavWriter?.durationMs ?? 0.0;

  /// Returns a monotonic, vsync-smooth playhead timestamp (ms) interpolated
  /// between incoming PCM chunks with a tiny adaptive lag (~1 chunk) so the
  /// newest DSP points are already rendered right up to the white playhead.
  double interpolatedTimeMs() {
    if (!_isListening || _anchorAudioMs <= 0.0) {
      return currentTimeMs.value;
    }
    final elapsedMs =
        (_wallClock.elapsedMicroseconds - _anchorWallUs) / 1000.0;
    final visualLagMs = (_avgChunkMs + 6.0).clamp(18.0, 120.0);
    final predicted = (_anchorAudioMs - visualLagMs) +
        elapsedMs.clamp(0.0, visualLagMs + 45.0);
    var out = predicted.clamp(0.0, _anchorAudioMs);
    if (out < _lastDisplayMs && (_lastDisplayMs - out) < 60.0) {
      out = _lastDisplayMs;
    }
    _lastDisplayMs = out;
    return out;
  }

  void _resetClockAnchor() {
    _anchorAudioMs = 0.0;
    _anchorWallUs = _wallClock.elapsedMicroseconds;
    _lastDisplayMs = 0.0;
  }

  Future<bool> checkOrRequestPermission({bool request = true}) async {
    try {
      var status = await Permission.microphone.status;
      if (!status.isGranted && request) {
        status = await Permission.microphone.request();
      }
      if (status.isGranted) {
        _permissionState = MicPermissionState.granted;
      } else if (status.isPermanentlyDenied) {
        _permissionState = MicPermissionState.permanentlyDenied;
      } else {
        _permissionState = MicPermissionState.denied;
      }
    } catch (_) {
      // Fallback via record's own check if permission_handler fails.
      final ok = await _recorder.hasPermission();
      _permissionState =
          ok ? MicPermissionState.granted : MicPermissionState.denied;
    }
    notifyListeners();
    return _permissionState == MicPermissionState.granted;
  }

  void setSpectrumEnabled(bool enabled) {
    _spectrumEnabled = enabled;
  }

  void setLockedFundamentalHz(double? hz) {
    _dsp.setLockedFundamentalHz(hz);
  }

  void resetPeakHold() {
    _dsp.resetPeakHold();
  }

  Future<void> updateSettings(AppSettings next) async {
    final srChanged = next.sampleRate != _settings.sampleRate;
    final micModeChanged = next.micInputMode != _settings.micInputMode;
    _settings = next;
    _dsp.updateSettings(next);
    if ((srChanged || micModeChanged) && _isListening && !_isRecording) {
      await stopListening();
      if (micModeChanged) {
        // Recreate AudioRecorder so record_android cleanly tears down or
        // re-registers its cached BluetoothReceiver SCO routing.
        await _recreateRecorder();
      }
      await startListening();
    }
  }

  Future<void> _recreateRecorder() async {
    final old = _recorder;
    _recorder = AudioRecorder();
    try {
      await old.dispose();
    } catch (_) {}
  }

  /// Picks a non-Bluetooth microphone (wired/USB headset or phone built-in mic)
  /// when `MicInputMode.builtInPreferred` is active so Bluetooth headphones stay
  /// in Hi-Fi A2DP output without earbud SCO call-mode ENC muting steady notes.
  Future<InputDevice?> _resolvePreferredInputDevice() async {
    if (_settings.micInputMode != MicInputMode.builtInPreferred) {
      _activeInputLabel = '系统默认 / 蓝牙耳机';
      return null;
    }
    try {
      final devices = await _recorder.listInputDevices();
      InputDevice? wired;
      InputDevice? builtIn;
      for (final d in devices) {
        final lower = d.label.toLowerCase();
        if (lower.contains('bluetooth') || lower.contains('ble ')) continue;
        if (lower.contains('wired headset') || lower.contains('usb headset') || lower.contains('usb device')) {
          wired ??= d;
        } else if (lower.contains('built-in microphone')) {
          builtIn ??= d;
        }
      }
      final chosen = wired ?? builtIn;
      _activeInputLabel = chosen?.label ?? '手机内置麦克风';
      return chosen;
    } catch (_) {
      _activeInputLabel = '手机内置麦克风';
      return null;
    }
  }

  Future<bool> startListening({bool requestPermission = true}) async {
    if (_isListening || _starting) return _isListening;
    _starting = true;
    _errorMessage = null;
    try {
      final granted = await checkOrRequestPermission(request: requestPermission);
      if (!granted) {
        return false;
      }

      await _dsp.start(_settings);
      _dspSub ??= _dsp.stream.listen(_handleDspOutput);

      _activeSampleRate = _settings.sampleRate;
      final allowBtSco =
          _settings.micInputMode == MicInputMode.systemOrBluetooth;
      final preferredDevice = await _resolvePreferredInputDevice();

      // Prefer low-latency 2048-byte chunks (~23 ms = 43 Hz) on built-in mic
      // so both Pitch Roll and Harmonics waterfall stay crisp and responsive,
      // with automatic fallback to larger buffers if a device/BT HAL rejects it.
      final bufferCandidates = allowBtSco
          ? const <int?>[4096, null]
          : const <int?>[2048, 4096, null];

      Stream<Uint8List>? stream;
      Object? lastErr;
      for (final bufSize in bufferCandidates) {
        final config = RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: _activeSampleRate,
          numChannels: 1,
          device: preferredDevice,
          autoGain: false,
          echoCancel: false,
          noiseSuppress: false,
          streamBufferSize: bufSize,
          // Keep capturing uninterrupted when playback/metronome plays alongside.
          audioInterruption: AudioInterruptionMode.none,
          androidConfig: AndroidRecordConfig(
            audioSource: AndroidAudioSource.mic,
            manageBluetooth: allowBtSco,
          ),
        );
        try {
          stream = await _recorder.startStream(config);
          break;
        } catch (e) {
          lastErr = e;
        }
      }
      if (stream == null) {
        throw lastErr ?? Exception('无法启动音频采集流');
      }

      _isListening = true;
      _resetClockAnchor();
      _streamEpoch++;
      _dsp.resetState(_streamEpoch);

      await _pcmSub?.cancel();
      _pcmSub = stream.listen(
        _handlePcmChunk,
        onError: (Object err) {
          _errorMessage = '音频采集异常: $err';
          notifyListeners();
        },
        onDone: () {
          if (_isListening) {
            _isListening = false;
            notifyListeners();
          }
        },
      );

      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = '无法启动麦克风: $e';
      _isListening = false;
      notifyListeners();
      return false;
    } finally {
      _starting = false;
    }
  }

  Future<void> stopListening() async {
    if (_isRecording) {
      await stopRecording();
    }
    await _pcmSub?.cancel();
    _pcmSub = null;
    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (_) {}
    _isListening = false;
    latestPitch.value = null;
    notifyListeners();
  }

  /// Sets how long unrecorded live pitch history is retained before frames
  /// scrolling past the piano keys are discarded.
  void setLiveRetentionMs(double retentionMs) {
    _liveRetentionMs = retentionMs.clamp(1500.0, 25000.0);
    if (!_isRecording) {
      _pruneLiveHistory(currentTimeMs.value);
    }
  }

  void _pruneLiveHistory(double nowMs) {
    if (_pitchHistory.isEmpty) return;
    final cutoffMs = nowMs - _liveRetentionMs;
    if (_pitchHistory.first.timestampMs >= cutoffMs) return;
    int removeCount = 0;
    while (removeCount < _pitchHistory.length &&
        _pitchHistory[removeCount].timestampMs < cutoffMs) {
      removeCount++;
    }
    if (removeCount > 0) {
      _pitchHistory.removeRange(0, removeCount);
    }
  }

  Future<bool> startRecording() async {
    if (_isRecording) return true;
    if (!_isListening) {
      final started = await startListening();
      if (!started) return false;
    }

    final id = 'rec_${DateTime.now().millisecondsSinceEpoch}';
    final audioPath = await sessionRepository.createAudioPath(id);
    final writer = StreamingWavWriter(
      path: audioPath,
      sampleRate: _activeSampleRate,
    );
    await writer.open();

    _currentRecId = id;
    _currentRecAudioPath = audioPath;
    _wavWriter = writer;
    _pitchHistory.clear();
    _totalSamplesReceived = 0;
    currentTimeMs.value = 0.0;
    _resetClockAnchor();
    historyTick.value++;
    _streamEpoch++;
    _dsp.resetState(_streamEpoch);
    _isRecording = true;
    notifyListeners();
    return true;
  }

  Future<PitchSession?> stopRecording() async {
    if (!_isRecording) return null;
    // Snapshot the full recorded pitch trace BEFORE flipping _isRecording or
    // awaiting writer.close(), otherwise live-history pruning would delete
    // everything older than one screen window during the async flush.
    final recordedFrames = List<PitchFrame>.from(_pitchHistory);
    _isRecording = false;

    final writer = _wavWriter;
    final recId = _currentRecId;
    final audioPath = _currentRecAudioPath;
    _wavWriter = null;
    _currentRecId = null;
    _currentRecAudioPath = null;

    PitchSession? saved;
    if (writer != null && recId != null && audioPath != null) {
      final durationMs = writer.durationMs;
      await writer.close();
      if (durationMs >= 200) {
        final now = DateTime.now();
        final name =
            '人声 ${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
            '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
        recordedFrames.sort((a, b) => a.timestampMs.compareTo(b.timestampMs));
        saved = await sessionRepository.saveSession(
          id: recId,
          name: name,
          sampleRate: _activeSampleRate,
          durationMs: durationMs,
          audioPath: audioPath,
          frames: recordedFrames,
        );
      }
    }
    notifyListeners();
    return saved;
  }

  void _handlePcmChunk(Uint8List bytes) {
    final samples = bytes.length ~/ 2;
    if (samples <= 0) return;
    _totalSamplesReceived += samples;
    final chunkDurationMs = (samples / _activeSampleRate) * 1000.0;
    final tsMs = (_totalSamplesReceived / _activeSampleRate) * 1000.0;
    _avgChunkMs = _avgChunkMs * 0.85 + chunkDurationMs.clamp(8.0, 140.0) * 0.15;
    _anchorAudioMs = tsMs;
    _anchorWallUs = _wallClock.elapsedMicroseconds;
    currentTimeMs.value = tsMs;

    final writer = _wavWriter;
    if (writer != null) {
      writer.enqueueChunk(bytes);
    }

    _dsp.pushPcm(
      bytes: bytes,
      timestampMs: tsMs,
      computeSpectrum: _spectrumEnabled,
    );
  }

  void _handleDspOutput(DspOutput output) {
    // Discard stale frames computed before the latest reset/recording epoch.
    if (output.epoch != _streamEpoch) return;
    final frame = output.pitch;
    latestPitch.value = frame;

    _pitchHistory.add(frame);
    if (!_isRecording) {
      _pruneLiveHistory(frame.timestampMs);
      if (_pitchHistory.length > _maxLiveFrames) {
        _pitchHistory.removeRange(0, _pitchHistory.length - _maxLiveFrames);
      }
    }
    historyTick.value++;

    if (output.spectrum != null) {
      latestSpectrum.value = output.spectrum;
    }
  }

  @override
  void dispose() {
    final writer = _wavWriter;
    _wavWriter = null;
    if (writer != null) {
      unawaited(writer.close());
    }
    unawaited(_pcmSub?.cancel());
    unawaited(_dspSub?.cancel());
    unawaited(_recorder.dispose());
    unawaited(_dsp.dispose());
    latestPitch.dispose();
    latestSpectrum.dispose();
    historyTick.dispose();
    currentTimeMs.dispose();
    super.dispose();
  }
}
