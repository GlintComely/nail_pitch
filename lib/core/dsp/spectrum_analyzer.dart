import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';

import '../models/app_settings.dart';
import '../models/harmonic_partial.dart';
import '../models/spectrum_frame.dart';
import 'note_utils.dart';

/// Wraps `fftea` to produce log-ready dBFS spectra, decaying peak-hold curves,
/// and measured harmonic series partials relative to the fundamental `f0`.
class SpectrumAnalyzer {
  SpectrumAnalyzer({
    required int sampleRate,
    required int fftSize,
    required FftWindowType windowType,
  })  : _sampleRate = sampleRate,
        _fftSize = fftSize,
        _windowType = windowType {
    _rebuild();
  }

  int _sampleRate;
  int _fftSize;
  FftWindowType _windowType;

  late FFT _fft;
  late Float64List _window;
  late double _windowCoherentGain;
  late Float32List _peakHoldDb;

  int get fftSize => _fftSize;
  int get sampleRate => _sampleRate;

  void configure({
    required int sampleRate,
    required int fftSize,
    required FftWindowType windowType,
  }) {
    final needsRebuild =
        _fftSize != fftSize || _windowType != windowType || _sampleRate != sampleRate;
    _sampleRate = sampleRate;
    _fftSize = fftSize;
    _windowType = windowType;
    if (needsRebuild) {
      _rebuild();
    }
  }

  void _rebuild() {
    _fft = FFT(_fftSize);
    _window = switch (_windowType) {
      FftWindowType.hanning => Window.hanning(_fftSize),
      FftWindowType.hamming => Window.hamming(_fftSize),
      FftWindowType.blackman => Window.blackman(_fftSize),
      FftWindowType.bartlett => Window.bartlett(_fftSize),
    };
    double sum = 0.0;
    for (int i = 0; i < _window.length; i++) {
      sum += _window[i];
    }
    _windowCoherentGain = sum <= 0 ? 1.0 : sum;
    _peakHoldDb = Float32List(_fftSize ~/ 2 + 1)..fillRange(0, _fftSize ~/ 2 + 1, -120.0);
  }

  void resetPeakHold() {
    _peakHoldDb.fillRange(0, _peakHoldDb.length, -120.0);
  }

  SpectrumFrame analyze({
    required Float64List samples,
    required double timestampMs,
    required double fundamentalHz,
    required int harmonicCount,
    double peakDecayDbPerFrame = 0.12,
  }) {
    final windowed = Float64List(_fftSize);
    final copyLen = math.min(samples.length, _fftSize);
    for (int i = 0; i < copyLen; i++) {
      windowed[i] = samples[i] * _window[i];
    }

    final complex = _fft.realFft(windowed);
    final binCount = _fftSize ~/ 2 + 1;
    final magDb = Float32List(binCount);
    final invGain = 2.0 / _windowCoherentGain;
    final binWidth = _sampleRate / _fftSize;

    double peakDb = -120.0;
    int peakBin = 0;
    final minPeakBin = math.max(1, (40.0 / binWidth).ceil());

    for (int i = 0; i < binCount; i++) {
      final re = complex[i].x;
      final im = complex[i].y;
      final rawMag = math.sqrt(re * re + im * im);
      final scale = (i == 0 || i == binCount - 1) ? (1.0 / _windowCoherentGain) : invGain;
      final amp = rawMag * scale;
      final db = amp <= 1e-6
          ? -120.0
          : (20.0 * (math.log(amp) / math.ln10)).clamp(-120.0, 0.0);

      magDb[i] = db;

      final decayed = math.max(-120.0, _peakHoldDb[i] - peakDecayDbPerFrame);
      _peakHoldDb[i] = db > decayed ? db : decayed;

      if (i >= minPeakBin && db > peakDb) {
        peakDb = db;
        peakBin = i;
      }
    }

    final peak = _refineBinPeak(magDb, peakBin, binWidth);
    final peakFreqHz = peak.freqHz;
    peakDb = peak.db;

    // Only extract harmonics when an explicit fundamental (locked or voiced pitch)
    // is supplied, preventing ambient room noise from flickering the table.
    final f0 = fundamentalHz > 0 ? fundamentalHz : 0.0;
    final harmonics = f0 > 0
        ? _extractHarmonics(
            magDb: magDb,
            binWidth: binWidth,
            fundamentalHz: f0,
            maxOrder: harmonicCount,
          )
        : const <HarmonicPartial>[];

    return SpectrumFrame(
      timestampMs: timestampMs,
      sampleRate: _sampleRate,
      fftSize: _fftSize,
      magnitudesDb: magDb,
      peakHoldDb: Float32List.fromList(_peakHoldDb),
      peakFreqHz: peakFreqHz,
      peakDb: peakDb,
      fundamentalHz: f0,
      harmonics: harmonics,
    );
  }

  List<HarmonicPartial> _extractHarmonics({
    required Float32List magDb,
    required double binWidth,
    required double fundamentalHz,
    required int maxOrder,
  }) {
    final nyquist = _sampleRate * 0.5;
    final maxBin = magDb.length - 1;
    final partials = <HarmonicPartial>[];
    double? f0Db;

    for (int order = 1; order <= maxOrder; order++) {
      final expectedFreq = fundamentalHz * order;
      if (expectedFreq >= nyquist - binWidth * 2) break;

      final centerBin = expectedFreq / binWidth;
      final searchRadius = math.max(1.8, centerBin * 0.045);
      final lo = (centerBin - searchRadius).floor().clamp(1, maxBin - 1);
      final hi = (centerBin + searchRadius).ceil().clamp(1, maxBin - 1);

      int bestBin = lo;
      double bestDb = magDb[lo];
      for (int b = lo + 1; b <= hi; b++) {
        if (magDb[b] > bestDb) {
          bestDb = magDb[b];
          bestBin = b;
        }
      }

      final peak = _refineBinPeak(magDb, bestBin, binWidth);
      final measuredFreq = peak.freqHz;
      final measuredDb = peak.db;
      f0Db ??= measuredDb;
      final relativeDb = order == 1 ? 0.0 : (measuredDb - f0Db);
      final cents = NoteUtils.centsBetween(measuredFreq, expectedFreq);

      partials.add(
        HarmonicPartial(
          order: order,
          expectedFreqHz: expectedFreq,
          measuredFreqHz: measuredFreq,
          magnitudeDb: measuredDb,
          relativeDb: relativeDb,
          centsOffset: cents,
        ),
      );
    }

    return partials;
  }

  /// 3-point parabolic interpolation around a spectral peak bin (in dB domain)
  /// to recover both sub-bin frequency and scalloping-compensated amplitude.
  ({double freqHz, double db}) _refineBinPeak(
    Float32List magDb,
    int bin,
    double binWidth,
  ) {
    if (bin <= 0 || bin >= magDb.length - 1) {
      return (freqHz: bin * binWidth, db: magDb[bin]);
    }
    final s0 = magDb[bin - 1];
    final s1 = magDb[bin];
    final s2 = magDb[bin + 1];
    final denom = s0 - 2.0 * s1 + s2;
    if (denom.abs() < 1e-6) {
      return (freqHz: bin * binWidth, db: s1);
    }
    final delta = (0.5 * (s0 - s2) / denom).clamp(-0.5, 0.5);
    final peakDb = (s1 - 0.25 * (s0 - s2) * delta).clamp(-120.0, 0.0);
    return (freqHz: (bin + delta) * binWidth, db: peakDb);
  }
}
