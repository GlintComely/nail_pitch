/// One measured partial in the harmonic series (f0, 2f0, 3f0, ...).
class HarmonicPartial {
  const HarmonicPartial({
    required this.order,
    required this.expectedFreqHz,
    required this.measuredFreqHz,
    required this.magnitudeDb,
    required this.relativeDb,
    required this.centsOffset,
  });

  /// 1 = fundamental (f0), 2 = 2nd harmonic (2f0), etc.
  final int order;
  final double expectedFreqHz;
  final double measuredFreqHz;
  final double magnitudeDb;

  /// Difference vs fundamental magnitude (dB). 0.0 for order 1.
  final double relativeDb;

  /// Deviation from exact integer multiple `order * f0` in cents.
  final double centsOffset;
}
