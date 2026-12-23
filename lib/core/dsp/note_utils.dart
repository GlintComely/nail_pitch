import 'dart:math' as math;

import '../models/app_settings.dart';

class NoteParts {
  const NoteParts({
    required this.base,
    required this.accidental,
    required this.octave,
    required this.midi,
  });

  final String base;
  final String accidental;
  final int octave;
  final int midi;

  String format({bool showOctave = true}) {
    if (!showOctave) return '$base$accidental';
    return '$base$accidental$octave';
  }
}

/// Musical pitch conversion utilities (MIDI, Hz, Cents, Notation formatting).
class NoteUtils {
  NoteUtils._();

  static const int minPianoMidi = 24; // C1 (~32.7 Hz)
  static const int maxPianoMidi = 108; // C8 (~4186 Hz)

  static const List<bool> _isBlack = [
    false, // C
    true, // C#
    false, // D
    true, // D#
    false, // E
    false, // F
    true, // F#
    false, // G
    true, // G#
    false, // A
    true, // A#
    false, // B
  ];

  static const List<String> _sharpBase = [
    'C', 'C', 'D', 'D', 'E', 'F', 'F', 'G', 'G', 'A', 'A', 'B',
  ];
  static const List<String> _sharpAcc = [
    '', '#', '', '#', '', '', '#', '', '#', '', '#', '',
  ];
  static const List<String> _flatBase = [
    'C', 'D', 'D', 'E', 'E', 'F', 'G', 'G', 'A', 'A', 'B', 'B',
  ];
  static const List<String> _flatAcc = [
    '', 'b', '', 'b', '', '', 'b', '', 'b', '', 'b', '',
  ];

  static const List<String> _solfegeSharpBase = [
    'Do', 'Do', 'Re', 'Re', 'Mi', 'Fa', 'Fa', 'Sol', 'Sol', 'La', 'La', 'Si',
  ];
  static const List<String> _solfegeFlatBase = [
    'Do', 'Re', 'Re', 'Mi', 'Mi', 'Fa', 'Sol', 'Sol', 'La', 'La', 'Si', 'Si',
  ];

  static const List<String> _numSharpBase = [
    '1', '1', '2', '2', '3', '4', '4', '5', '5', '6', '6', '7',
  ];
  static const List<String> _numFlatBase = [
    '1', '2', '2', '3', '3', '4', '5', '5', '6', '6', '7', '7',
  ];

  static bool isBlackKey(int midi) => _isBlack[midi % 12];

  static bool isC(int midi) => midi % 12 == 0;

  static double frequencyToMidi(
    double frequencyHz, {
    double a4Frequency = 440.0,
    TemperamentMode temperament = TemperamentMode.equal12,
  }) {
    if (frequencyHz <= 0 || a4Frequency <= 0) return 0.0;
    // Equal temperament default; future temperaments can remap here.
    return 69.0 + 12.0 * (math.log(frequencyHz / a4Frequency) / math.ln2);
  }

  static double midiToFrequency(
    double midi, {
    double a4Frequency = 440.0,
    TemperamentMode temperament = TemperamentMode.equal12,
  }) {
    return a4Frequency * math.pow(2.0, (midi - 69.0) / 12.0).toDouble();
  }

  static double centsBetween(double measuredHz, double targetHz) {
    if (measuredHz <= 0 || targetHz <= 0) return 0.0;
    return 1200.0 * (math.log(measuredHz / targetHz) / math.ln2);
  }

  static NoteParts midiToNoteParts(
    int midi, {
    NotationMode notation = NotationMode.scientific,
    AccidentalMode accidental = AccidentalMode.sharp,
  }) {
    final pitchClass = ((midi % 12) + 12) % 12;
    final octave = (midi ~/ 12) - 1;
    final useFlat = accidental == AccidentalMode.flat;
    final acc = useFlat ? _flatAcc[pitchClass] : _sharpAcc[pitchClass];

    final base = switch (notation) {
      NotationMode.scientific =>
        useFlat ? _flatBase[pitchClass] : _sharpBase[pitchClass],
      NotationMode.solfege =>
        useFlat ? _solfegeFlatBase[pitchClass] : _solfegeSharpBase[pitchClass],
      NotationMode.numbered =>
        useFlat ? _numFlatBase[pitchClass] : _numSharpBase[pitchClass],
    };

    return NoteParts(
      base: base,
      accidental: acc,
      octave: octave,
      midi: midi,
    );
  }

  static String formatMidi(
    int midi, {
    NotationMode notation = NotationMode.scientific,
    AccidentalMode accidental = AccidentalMode.sharp,
    bool showOctave = true,
  }) {
    return midiToNoteParts(
      midi,
      notation: notation,
      accidental: accidental,
    ).format(showOctave: showOctave);
  }

  static String formatCents(double cents, {int decimals = 1}) {
    final rounded = cents.clamp(-50.0, 50.0);
    final sign = rounded >= 0 ? '+' : '';
    return '$sign${rounded.toStringAsFixed(decimals)} C';
  }

  static String formatHz(double hz) {
    if (hz <= 0) return '--.- Hz';
    if (hz >= 1000) return '${hz.toStringAsFixed(1)} Hz';
    return '${hz.toStringAsFixed(1)} Hz';
  }

  static String formatShortFreq(double hz) {
    if (hz >= 1000) {
      final khz = hz / 1000.0;
      return khz >= 10
          ? '${khz.toStringAsFixed(0)}k'
          : '${khz.toStringAsFixed(khz == khz.roundToDouble() ? 0 : 1)}k';
    }
    return hz.toStringAsFixed(0);
  }

  static String formatDuration(double ms) {
    final totalSeconds = (ms / 1000.0).floor().clamp(0, 359999);
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}
