import 'dart:convert';
import '../theme/acoustic_theme.dart';

enum NotationMode {
  scientific, // C4, A4
  solfege, // Do4, La4
  numbered, // 1, 6
}

extension NotationModeX on NotationMode {
  String get displayName => switch (this) {
        NotationMode.scientific => '音名 (A4 / C4)',
        NotationMode.solfege => '唱名 (La4 / Do4)',
        NotationMode.numbered => '简谱 (6 / 1)',
      };
}

enum AccidentalMode {
  sharp, // C#
  flat, // Db
}

extension AccidentalModeX on AccidentalMode {
  String get displayName => switch (this) {
        AccidentalMode.sharp => '升号 (#)',
        AccidentalMode.flat => '降号 (b)',
      };
}

/// Extensible temperament definition (hook for future Just/Pythagorean tunings).
enum TemperamentMode {
  equal12, // 12-tone equal temperament
}

extension TemperamentModeX on TemperamentMode {
  String get displayName => switch (this) {
        TemperamentMode.equal12 => '十二平均律',
      };
}

enum PitchCurveColorMode {
  byTune, // green / yellow / red
  solid, // theme primary line color
}

enum FftWindowType {
  hanning,
  hamming,
  blackman,
  bartlett,
}

extension FftWindowTypeX on FftWindowType {
  String get displayName => switch (this) {
        FftWindowType.hanning => 'Hanning (汉宁窗)',
        FftWindowType.hamming => 'Hamming (汉明窗)',
        FftWindowType.blackman => 'Blackman (布莱克曼)',
        FftWindowType.bartlett => 'Bartlett (三角窗)',
      };
}

enum MicInputMode {
  builtInPreferred, // Avoid Bluetooth SCO call-mode ENC; keep A2DP stereo output
  systemOrBluetooth, // Allow Bluetooth headset SCO microphone
}

extension MicInputModeX on MicInputMode {
  String get displayName => switch (this) {
        MicInputMode.builtInPreferred => '手机内置麦（连蓝牙推荐）',
        MicInputMode.systemOrBluetooth => '跟随系统 / 蓝牙耳机麦',
      };
}

enum DetectionRangePreset {
  voice, // 60 - 1400 Hz
  wideVoice, // 55 - 2200 Hz
  full, // 45 - 4200 Hz
}

extension DetectionRangePresetX on DetectionRangePreset {
  String get displayName => switch (this) {
        DetectionRangePreset.voice => '人声推荐 (60–1400 Hz)',
        DetectionRangePreset.wideVoice => '宽音域人声 (55–2200 Hz)',
        DetectionRangePreset.full => '全音域 (45–4200 Hz)',
      };

  double get minHz => switch (this) {
        DetectionRangePreset.voice => 60.0,
        DetectionRangePreset.wideVoice => 55.0,
        DetectionRangePreset.full => 45.0,
      };

  double get maxHz => switch (this) {
        DetectionRangePreset.voice => 1400.0,
        DetectionRangePreset.wideVoice => 2200.0,
        DetectionRangePreset.full => 4200.0,
      };
}

class AppSettings {
  const AppSettings({
    this.themePreset = AppThemePreset.studioDark,
    this.a4Frequency = 440.0,
    this.temperament = TemperamentMode.equal12,
    this.sampleRate = 44100,
    this.micInputMode = MicInputMode.builtInPreferred,
    this.noiseGateDb = -52.0,
    this.autoSensitivity = true,
    this.dbDisplayOffset = 68.0,
    this.minConfidence = 0.72,
    this.smoothingStrength = 0.35,
    this.octaveGuardEnabled = true,
    this.detectionRange = DetectionRangePreset.voice,
    this.fftSize = 4096,
    this.fftWindow = FftWindowType.hanning,
    this.harmonicCount = 10,
    this.showHarmonicMarkers = true,
    this.showPeakHold = true,
    this.notationMode = NotationMode.scientific,
    this.accidentalMode = AccidentalMode.sharp,
    this.curveColorMode = PitchCurveColorMode.byTune,
    this.scrollSpeedSecondsPerScreen = 6.0,
    this.keepScreenOn = true,
    this.showOctaveNumbers = true,
    this.playKeyPreviewSound = true,
    this.inTuneToleranceCents = 8.0,
  });

  final AppThemePreset themePreset;
  final double a4Frequency;
  final TemperamentMode temperament;
  final int sampleRate;
  final MicInputMode micInputMode;
  final double noiseGateDb;
  final bool autoSensitivity;
  /// Offset added to dBFS when displaying the Tuner dB meter (default 68 matches
  /// typical phone mic levels; set to 0 for raw dBFS).
  final double dbDisplayOffset;
  final double minConfidence;
  final double smoothingStrength;
  final bool octaveGuardEnabled;
  final DetectionRangePreset detectionRange;
  final int fftSize;
  final FftWindowType fftWindow;
  final int harmonicCount;
  final bool showHarmonicMarkers;
  final bool showPeakHold;
  final NotationMode notationMode;
  final AccidentalMode accidentalMode;
  final PitchCurveColorMode curveColorMode;
  final double scrollSpeedSecondsPerScreen;
  final bool keepScreenOn;
  final bool showOctaveNumbers;
  final bool playKeyPreviewSound;
  final double inTuneToleranceCents;

  AppSettings copyWith({
    AppThemePreset? themePreset,
    double? a4Frequency,
    TemperamentMode? temperament,
    int? sampleRate,
    MicInputMode? micInputMode,
    double? noiseGateDb,
    bool? autoSensitivity,
    double? dbDisplayOffset,
    double? minConfidence,
    double? smoothingStrength,
    bool? octaveGuardEnabled,
    DetectionRangePreset? detectionRange,
    int? fftSize,
    FftWindowType? fftWindow,
    int? harmonicCount,
    bool? showHarmonicMarkers,
    bool? showPeakHold,
    NotationMode? notationMode,
    AccidentalMode? accidentalMode,
    PitchCurveColorMode? curveColorMode,
    double? scrollSpeedSecondsPerScreen,
    bool? keepScreenOn,
    bool? showOctaveNumbers,
    bool? playKeyPreviewSound,
    double? inTuneToleranceCents,
  }) {
    return AppSettings(
      themePreset: themePreset ?? this.themePreset,
      a4Frequency: a4Frequency ?? this.a4Frequency,
      temperament: temperament ?? this.temperament,
      sampleRate: sampleRate ?? this.sampleRate,
      micInputMode: micInputMode ?? this.micInputMode,
      noiseGateDb: noiseGateDb ?? this.noiseGateDb,
      autoSensitivity: autoSensitivity ?? this.autoSensitivity,
      dbDisplayOffset: dbDisplayOffset ?? this.dbDisplayOffset,
      minConfidence: minConfidence ?? this.minConfidence,
      smoothingStrength: smoothingStrength ?? this.smoothingStrength,
      octaveGuardEnabled: octaveGuardEnabled ?? this.octaveGuardEnabled,
      detectionRange: detectionRange ?? this.detectionRange,
      fftSize: fftSize ?? this.fftSize,
      fftWindow: fftWindow ?? this.fftWindow,
      harmonicCount: harmonicCount ?? this.harmonicCount,
      showHarmonicMarkers: showHarmonicMarkers ?? this.showHarmonicMarkers,
      showPeakHold: showPeakHold ?? this.showPeakHold,
      notationMode: notationMode ?? this.notationMode,
      accidentalMode: accidentalMode ?? this.accidentalMode,
      curveColorMode: curveColorMode ?? this.curveColorMode,
      scrollSpeedSecondsPerScreen:
          scrollSpeedSecondsPerScreen ?? this.scrollSpeedSecondsPerScreen,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      showOctaveNumbers: showOctaveNumbers ?? this.showOctaveNumbers,
      playKeyPreviewSound: playKeyPreviewSound ?? this.playKeyPreviewSound,
      inTuneToleranceCents: inTuneToleranceCents ?? this.inTuneToleranceCents,
    );
  }

  Map<String, dynamic> toJson() => {
        'themePreset': themePreset.id,
        'a4Frequency': a4Frequency,
        'temperament': temperament.name,
        'sampleRate': sampleRate,
        'micInputMode': micInputMode.name,
        'noiseGateDb': noiseGateDb,
        'autoSensitivity': autoSensitivity,
        'dbDisplayOffset': dbDisplayOffset,
        'minConfidence': minConfidence,
        'smoothingStrength': smoothingStrength,
        'octaveGuardEnabled': octaveGuardEnabled,
        'detectionRange': detectionRange.name,
        'fftSize': fftSize,
        'fftWindow': fftWindow.name,
        'harmonicCount': harmonicCount,
        'showHarmonicMarkers': showHarmonicMarkers,
        'showPeakHold': showPeakHold,
        'notationMode': notationMode.name,
        'accidentalMode': accidentalMode.name,
        'curveColorMode': curveColorMode.name,
        'scrollSpeedSecondsPerScreen': scrollSpeedSecondsPerScreen,
        'keepScreenOn': keepScreenOn,
        'showOctaveNumbers': showOctaveNumbers,
        'playKeyPreviewSound': playKeyPreviewSound,
        'inTuneToleranceCents': inTuneToleranceCents,
      };

  String toJsonString() => jsonEncode(toJson());

  static AppSettings fromJson(Map<String, dynamic> json) {
    T enumByName<T extends Enum>(List<T> values, Object? raw, T fallback) {
      if (raw is String) {
        for (final v in values) {
          if (v.name == raw) return v;
        }
      }
      return fallback;
    }

    double numField(String key, double fallback, double min, double max) {
      final raw = json[key];
      if (raw is num) return raw.toDouble().clamp(min, max);
      return fallback;
    }

    int intField(String key, int fallback, int min, int max) {
      final raw = json[key];
      if (raw is num) return raw.toInt().clamp(min, max);
      return fallback;
    }

    bool boolField(String key, bool fallback) {
      final raw = json[key];
      return raw is bool ? raw : fallback;
    }

    final rawSampleRate = intField('sampleRate', 44100, 16000, 48000);
    final sampleRate = rawSampleRate == 48000 ? 48000 : 44100;
    final rawFft = intField('fftSize', 4096, 1024, 8192);
    final fftSize = switch (rawFft) {
      1024 || 2048 || 4096 || 8192 => rawFft,
      _ => 4096,
    };

    return AppSettings(
      themePreset: AppThemePresetX.fromId(json['themePreset'] as String?),
      a4Frequency: numField('a4Frequency', 440.0, 415.0, 466.0),
      temperament: enumByName(
        TemperamentMode.values,
        json['temperament'],
        TemperamentMode.equal12,
      ),
      sampleRate: sampleRate,
      micInputMode: enumByName(
        MicInputMode.values,
        json['micInputMode'],
        MicInputMode.builtInPreferred,
      ),
      noiseGateDb: numField('noiseGateDb', -52.0, -85.0, -10.0),
      autoSensitivity: boolField('autoSensitivity', true),
      dbDisplayOffset: numField('dbDisplayOffset', 68.0, 0.0, 100.0),
      minConfidence: numField('minConfidence', 0.72, 0.35, 0.95),
      smoothingStrength: numField('smoothingStrength', 0.35, 0.0, 0.85),
      octaveGuardEnabled: boolField('octaveGuardEnabled', true),
      detectionRange: enumByName(
        DetectionRangePreset.values,
        json['detectionRange'],
        DetectionRangePreset.voice,
      ),
      fftSize: fftSize,
      fftWindow: enumByName(
        FftWindowType.values,
        json['fftWindow'],
        FftWindowType.hanning,
      ),
      harmonicCount: intField('harmonicCount', 10, 4, 16),
      showHarmonicMarkers: boolField('showHarmonicMarkers', true),
      showPeakHold: boolField('showPeakHold', true),
      notationMode: enumByName(
        NotationMode.values,
        json['notationMode'],
        NotationMode.scientific,
      ),
      accidentalMode: enumByName(
        AccidentalMode.values,
        json['accidentalMode'],
        AccidentalMode.sharp,
      ),
      curveColorMode: enumByName(
        PitchCurveColorMode.values,
        json['curveColorMode'],
        PitchCurveColorMode.byTune,
      ),
      scrollSpeedSecondsPerScreen:
          numField('scrollSpeedSecondsPerScreen', 6.0, 2.0, 16.0),
      keepScreenOn: boolField('keepScreenOn', true),
      showOctaveNumbers: boolField('showOctaveNumbers', true),
      playKeyPreviewSound: boolField('playKeyPreviewSound', true),
      inTuneToleranceCents: numField('inTuneToleranceCents', 8.0, 2.0, 25.0),
    );
  }

  static AppSettings fromJsonString(String? raw) {
    if (raw == null || raw.isEmpty) return const AppSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return fromJson(decoded);
      }
    } catch (_) {}
    return const AppSettings();
  }
}
