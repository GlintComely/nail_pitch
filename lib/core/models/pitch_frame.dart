/// Single frame emitted by the pitch analysis pipeline.
class PitchFrame {
  const PitchFrame({
    required this.timestampMs,
    required this.frequencyHz,
    required this.midiFloat,
    required this.nearestMidi,
    required this.cents,
    required this.confidence,
    required this.rmsDb,
    required this.voiced,
    this.effectiveGateDb = -52.0,
  });

  const PitchFrame.unvoiced({
    required this.timestampMs,
    required this.rmsDb,
    this.confidence = 0.0,
    this.effectiveGateDb = -52.0,
  })  : frequencyHz = 0.0,
        midiFloat = 0.0,
        nearestMidi = -1,
        cents = 0.0,
        voiced = false;

  final double timestampMs;
  final double frequencyHz;
  final double midiFloat;
  final int nearestMidi;
  final double cents;
  final double confidence;
  final double rmsDb;
  final bool voiced;
  final double effectiveGateDb;

  Map<String, dynamic> toJson() => {
        't': double.parse(timestampMs.toStringAsFixed(1)),
        'f': voiced ? double.parse(frequencyHz.toStringAsFixed(2)) : 0,
        'm': voiced ? double.parse(midiFloat.toStringAsFixed(4)) : 0,
        'n': nearestMidi,
        'c': voiced ? double.parse(cents.toStringAsFixed(2)) : 0,
        'p': double.parse(confidence.toStringAsFixed(3)),
        'd': double.parse(rmsDb.toStringAsFixed(1)),
        'v': voiced ? 1 : 0,
      };

  factory PitchFrame.fromJson(Map<String, dynamic> json) {
    final voiced = (json['v'] as num?)?.toInt() == 1;
    final t = (json['t'] as num?)?.toDouble() ?? 0.0;
    final d = (json['d'] as num?)?.toDouble() ?? -90.0;
    if (!voiced) {
      return PitchFrame.unvoiced(timestampMs: t, rmsDb: d);
    }
    return PitchFrame(
      timestampMs: t,
      frequencyHz: (json['f'] as num?)?.toDouble() ?? 0.0,
      midiFloat: (json['m'] as num?)?.toDouble() ?? 0.0,
      nearestMidi: (json['n'] as num?)?.toInt() ?? 69,
      cents: (json['c'] as num?)?.toDouble() ?? 0.0,
      confidence: (json['p'] as num?)?.toDouble() ?? 0.0,
      rmsDb: d,
      voiced: true,
    );
  }
}
