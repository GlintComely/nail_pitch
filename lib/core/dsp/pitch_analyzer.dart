import 'dart:typed_data';

import 'package:pitch_detector_dart/pitch_detector.dart';

import '../models/app_settings.dart';
import '../models/pitch_frame.dart';
import 'note_utils.dart';
import 'wav_codec.dart';

/// Wraps `pitch_detector_dart` (YIN) with noise gating, vocal range filtering,
/// octave-jump suppression, and EMA MIDI smoothing.
class PitchAnalyzer {
  PitchAnalyzer({
    required int sampleRate,
    this.bufferSize = 2048,
  })  : _sampleRate = sampleRate,
        _detector = PitchDetector(
          audioSampleRate: sampleRate.toDouble(),
          bufferSize: bufferSize,
        );

  final int bufferSize;
  int _sampleRate;
  PitchDetector _detector;

  double _noiseFloorDb = -68.0;
  double? _smoothedMidi;
  double? _lastRawMidi;
  int _pendingOctaveJumpCount = 0;

  void updateSampleRate(int sampleRate) {
    if (_sampleRate == sampleRate) return;
    _sampleRate = sampleRate;
    _detector = PitchDetector(
      audioSampleRate: sampleRate.toDouble(),
      bufferSize: bufferSize,
    );
    reset();
  }

  void reset() {
    _smoothedMidi = null;
    _lastRawMidi = null;
    _pendingOctaveJumpCount = 0;
  }

  Future<PitchFrame> analyze({
    required Float64List samples,
    required double timestampMs,
    required AppSettings settings,
  }) async {
    final rmsDb = PcmUtils.computeRmsDb(samples);

    // Track quiet ambient floor for automatic floating threshold mode.
    if (rmsDb < _noiseFloorDb) {
      _noiseFloorDb = _noiseFloorDb * 0.80 + rmsDb * 0.20;
    } else if (rmsDb < -32.0) {
      _noiseFloorDb = _noiseFloorDb * 0.985 + rmsDb * 0.015;
    }

    final effectiveGateDb = settings.autoSensitivity
        ? (_noiseFloorDb + 12.0).clamp(-66.0, -28.0)
        : settings.noiseGateDb;

    if (rmsDb < effectiveGateDb || samples.length < bufferSize) {
      _pendingOctaveJumpCount = 0;
      _smoothedMidi = null;
      _lastRawMidi = null;
      return PitchFrame.unvoiced(
        timestampMs: timestampMs,
        rmsDb: rmsDb,
        effectiveGateDb: effectiveGateDb,
      );
    }

    final result = await _detector.getPitchFromFloatBuffer(samples);
    final hz = result.pitch;
    final conf = result.probability.clamp(0.0, 1.0);
    final range = settings.detectionRange;

    if (!result.pitched ||
        hz <= 0 ||
        hz < range.minHz ||
        hz > range.maxHz ||
        conf < settings.minConfidence) {
      _pendingOctaveJumpCount = 0;
      return PitchFrame.unvoiced(
        timestampMs: timestampMs,
        rmsDb: rmsDb,
        confidence: conf,
        effectiveGateDb: effectiveGateDb,
      );
    }

    var rawMidi = NoteUtils.frequencyToMidi(
      hz,
      a4Frequency: settings.a4Frequency,
      temperament: settings.temperament,
    );

    // Guard against sudden transient single-frame octave errors common in voice.
    if (settings.octaveGuardEnabled && _lastRawMidi != null) {
      final delta = (rawMidi - _lastRawMidi!).abs();
      final nearOctave = (delta - 12.0).abs() < 1.2 || (delta - 24.0).abs() < 1.5;
      if (nearOctave && _pendingOctaveJumpCount < 2) {
        _pendingOctaveJumpCount++;
        return PitchFrame.unvoiced(
          timestampMs: timestampMs,
          rmsDb: rmsDb,
          confidence: conf,
          effectiveGateDb: effectiveGateDb,
        );
      }
    }
    _pendingOctaveJumpCount = 0;
    _lastRawMidi = rawMidi;

    final alpha = (1.0 - settings.smoothingStrength).clamp(0.15, 1.0);
    if (_smoothedMidi == null || (rawMidi - _smoothedMidi!).abs() > 2.5) {
      _smoothedMidi = rawMidi;
    } else {
      _smoothedMidi = _smoothedMidi! + alpha * (rawMidi - _smoothedMidi!);
    }

    final midiFloat = _smoothedMidi!;
    final smoothedHz = NoteUtils.midiToFrequency(
      midiFloat,
      a4Frequency: settings.a4Frequency,
      temperament: settings.temperament,
    );
    final nearestMidi = midiFloat.round();
    final cents = (midiFloat - nearestMidi) * 100.0;

    return PitchFrame(
      timestampMs: timestampMs,
      frequencyHz: smoothedHz,
      midiFloat: midiFloat,
      nearestMidi: nearestMidi,
      cents: cents.clamp(-50.0, 50.0),
      confidence: conf,
      rmsDb: rmsDb,
      voiced: true,
      effectiveGateDb: effectiveGateDb,
    );
  }
}
