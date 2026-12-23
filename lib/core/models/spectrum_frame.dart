import 'dart:typed_data';

import 'harmonic_partial.dart';

/// Output frame of the FFT spectrum + harmonic series analyzer.
class SpectrumFrame {
  const SpectrumFrame({
    required this.timestampMs,
    required this.sampleRate,
    required this.fftSize,
    required this.magnitudesDb,
    required this.peakHoldDb,
    required this.peakFreqHz,
    required this.peakDb,
    required this.fundamentalHz,
    required this.harmonics,
  });

  final double timestampMs;
  final int sampleRate;
  final int fftSize;

  /// Length = fftSize ~/ 2 + 1, values in dBFS (typically -120..0).
  final Float32List magnitudesDb;

  /// Decaying peak-hold envelope matching [magnitudesDb].
  final Float32List peakHoldDb;

  final double peakFreqHz;
  final double peakDb;

  /// Detected (or locked) fundamental used to compute [harmonics]. 0 if none.
  final double fundamentalHz;
  final List<HarmonicPartial> harmonics;

  double get binWidthHz => sampleRate / fftSize;
}
