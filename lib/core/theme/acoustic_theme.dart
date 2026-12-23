import 'package:flutter/material.dart';

enum AppThemePreset {
  studioDark,
  datunerLight,
  midnightOcean,
  warmPaper,
}

extension AppThemePresetX on AppThemePreset {
  String get id => name;

  String get displayName => switch (this) {
        AppThemePreset.studioDark => '专业深色',
        AppThemePreset.datunerLight => '翠绿浅色',
        AppThemePreset.midnightOcean => '深海幽蓝',
        AppThemePreset.warmPaper => '暖纸琥珀',
      };

  String get subtitle => switch (this) {
        AppThemePreset.studioDark => '深灰卷帘监听风格',
        AppThemePreset.datunerLight => '清爽绿白仪表风格',
        AppThemePreset.midnightOcean => '低对比暗蓝护眼风格',
        AppThemePreset.warmPaper => '柔和米白日间练习风格',
      };

  static AppThemePreset fromId(String? id) {
    return AppThemePreset.values.firstWhere(
      (e) => e.name == id,
      orElse: () => AppThemePreset.studioDark,
    );
  }
}

/// Semantic color tokens shared by widgets and CustomPainters so every canvas
/// (piano roll, tuner gauge, FFT spectrum, waterfall spectrogram) responds
/// instantly when switching themes.
@immutable
class AcousticPalette extends ThemeExtension<AcousticPalette> {
  const AcousticPalette({
    required this.preset,
    required this.isDark,
    required this.topBarBackground,
    required this.topBarForeground,
    required this.topBarActive,
    required this.topBarIndicator,
    required this.canvasBackground,
    required this.panelBackground,
    required this.cardBackground,
    required this.dividerColor,
    required this.textPrimary,
    required this.textSecondary,
    required this.whiteKeyBg,
    required this.whiteKeyText,
    required this.blackKeyBg,
    required this.whiteLaneBg,
    required this.blackLaneBg,
    required this.gridLine,
    required this.octaveLine,
    required this.playheadColor,
    required this.pitchLineColor,
    required this.inTuneColor,
    required this.nearTuneColor,
    required this.offTuneColor,
    required this.hudBackground,
    required this.hudBorder,
    required this.spectrumLine,
    required this.peakHoldLine,
    required this.harmonicMarker,
    required this.fundamentalMarker,
    required this.spectrogramStops,
    required this.accentColor,
    required this.recordColor,
  });

  final AppThemePreset preset;
  final bool isDark;
  final Color topBarBackground;
  final Color topBarForeground;
  final Color topBarActive;
  final Color topBarIndicator;
  final Color canvasBackground;
  final Color panelBackground;
  final Color cardBackground;
  final Color dividerColor;
  final Color textPrimary;
  final Color textSecondary;
  final Color whiteKeyBg;
  final Color whiteKeyText;
  final Color blackKeyBg;
  final Color whiteLaneBg;
  final Color blackLaneBg;
  final Color gridLine;
  final Color octaveLine;
  final Color playheadColor;
  final Color pitchLineColor;
  final Color inTuneColor;
  final Color nearTuneColor;
  final Color offTuneColor;
  final Color hudBackground;
  final Color hudBorder;
  final Color spectrumLine;
  final Color peakHoldLine;
  final Color harmonicMarker;
  final Color fundamentalMarker;
  final List<Color> spectrogramStops;
  final Color accentColor;
  final Color recordColor;

  /// Picks tuning feedback color by absolute cents error.
  Color tuneColor(double absCents) {
    if (absCents <= 8) return inTuneColor;
    if (absCents <= 22) return nearTuneColor;
    return offTuneColor;
  }

  /// Samples the spectrogram colormap for normalized intensity t in [0, 1].
  Color sampleSpectrogram(double t) {
    final clamped = t.clamp(0.0, 1.0);
    if (spectrogramStops.length == 1) return spectrogramStops.first;
    final scaled = clamped * (spectrogramStops.length - 1);
    final i = scaled.floor().clamp(0, spectrogramStops.length - 2);
    final frac = scaled - i;
    return Color.lerp(spectrogramStops[i], spectrogramStops[i + 1], frac)!;
  }

  static AcousticPalette of(BuildContext context) {
    return Theme.of(context).extension<AcousticPalette>() ?? studioDark;
  }

  static const studioDark = AcousticPalette(
    preset: AppThemePreset.studioDark,
    isDark: true,
    topBarBackground: Color(0xFF23272D),
    topBarForeground: Color(0xFF9EA7B3),
    topBarActive: Color(0xFFFFFFFF),
    topBarIndicator: Color(0xFF4ADE80),
    canvasBackground: Color(0xFF171A1E),
    panelBackground: Color(0xFF20242A),
    cardBackground: Color(0xFF262B33),
    dividerColor: Color(0xFF343B45),
    textPrimary: Color(0xFFF1F5F9),
    textSecondary: Color(0xFF94A3B8),
    whiteKeyBg: Color(0xFFD6DCE2),
    whiteKeyText: Color(0xFF12161B),
    blackKeyBg: Color(0xFF121518),
    whiteLaneBg: Color(0xFF2B3036),
    blackLaneBg: Color(0xFF1C2025),
    gridLine: Color(0xFF3A414A),
    octaveLine: Color(0xFF56606D),
    playheadColor: Color(0xFFF8FAFC),
    pitchLineColor: Color(0xFF38BDF8),
    inTuneColor: Color(0xFF4ADE80),
    nearTuneColor: Color(0xFFFACC15),
    offTuneColor: Color(0xFFF87171),
    hudBackground: Color(0xF21E2329),
    hudBorder: Color(0xFF3D4552),
    spectrumLine: Color(0xFFFDE047),
    peakHoldLine: Color(0xFFE11D48),
    harmonicMarker: Color(0xFF38BDF8),
    fundamentalMarker: Color(0xFF4ADE80),
    spectrogramStops: [
      Color(0xFF040508),
      Color(0xFF142A3D),
      Color(0xFF4B2E7B),
      Color(0xFFA855A3),
      Color(0xFFF5A97F),
      Color(0xFFFFF5CC),
    ],
    accentColor: Color(0xFF4ADE80),
    recordColor: Color(0xFFEF4444),
  );

  static const datunerLight = AcousticPalette(
    preset: AppThemePreset.datunerLight,
    isDark: false,
    topBarBackground: Color(0xFF3BA546),
    topBarForeground: Color(0xCCFFFFFF),
    topBarActive: Color(0xFFFFEB3B),
    topBarIndicator: Color(0xFFFFEB3B),
    canvasBackground: Color(0xFFFBFDFB),
    panelBackground: Color(0xFFFFFFFF),
    cardBackground: Color(0xFFF1F6F1),
    dividerColor: Color(0xFFD9E4DA),
    textPrimary: Color(0xFF1B2B1E),
    textSecondary: Color(0xFF5D7060),
    whiteKeyBg: Color(0xFFFFFFFF),
    whiteKeyText: Color(0xFF1E2A20),
    blackKeyBg: Color(0xFF2E3A30),
    whiteLaneBg: Color(0xFFF4F8F4),
    blackLaneBg: Color(0xFFE4ECE5),
    gridLine: Color(0xFFCBD8CC),
    octaveLine: Color(0xFF91AE94),
    playheadColor: Color(0xFF1E3A24),
    pitchLineColor: Color(0xFF16A34A),
    inTuneColor: Color(0xFF2E7D32),
    nearTuneColor: Color(0xFFD97706),
    offTuneColor: Color(0xFFDC2626),
    hudBackground: Color(0xE8FFFFFF),
    hudBorder: Color(0xFFC2D6C4),
    spectrumLine: Color(0xFF15803D),
    peakHoldLine: Color(0xFFDC2626),
    harmonicMarker: Color(0xFF0284C7),
    fundamentalMarker: Color(0xFF16A34A),
    spectrogramStops: [
      Color(0xFFF4F7F4),
      Color(0xFFC7E9C0),
      Color(0xFF41AB5D),
      Color(0xFF006D2C),
      Color(0xFF0B3D91),
      Color(0xFF2D0A4E),
    ],
    accentColor: Color(0xFF3BA546),
    recordColor: Color(0xFFDC2626),
  );

  static const midnightOcean = AcousticPalette(
    preset: AppThemePreset.midnightOcean,
    isDark: true,
    topBarBackground: Color(0xFF0D1B2A),
    topBarForeground: Color(0xFF7FA3C2),
    topBarActive: Color(0xFF38BDF8),
    topBarIndicator: Color(0xFF38BDF8),
    canvasBackground: Color(0xFF07111C),
    panelBackground: Color(0xFF0C1826),
    cardBackground: Color(0xFF122336),
    dividerColor: Color(0xFF1F3854),
    textPrimary: Color(0xFFE0F2FE),
    textSecondary: Color(0xFF7CA4C7),
    whiteKeyBg: Color(0xFFC7DDF0),
    whiteKeyText: Color(0xFF0A1929),
    blackKeyBg: Color(0xFF09131F),
    whiteLaneBg: Color(0xFF112438),
    blackLaneBg: Color(0xFF0A1624),
    gridLine: Color(0xFF1D354F),
    octaveLine: Color(0xFF335C85),
    playheadColor: Color(0xFFE0F2FE),
    pitchLineColor: Color(0xFF2DD4BF),
    inTuneColor: Color(0xFF2DD4BF),
    nearTuneColor: Color(0xFFFBBF24),
    offTuneColor: Color(0xFFFB7185),
    hudBackground: Color(0xF20C1928),
    hudBorder: Color(0xFF26496E),
    spectrumLine: Color(0xFF38BDF8),
    peakHoldLine: Color(0xFFF59E0B),
    harmonicMarker: Color(0xFFA78BFA),
    fundamentalMarker: Color(0xFF2DD4BF),
    spectrogramStops: [
      Color(0xFF040914),
      Color(0xFF0C2B4D),
      Color(0xFF0D7377),
      Color(0xFF14B8A6),
      Color(0xFFFBBF24),
      Color(0xFFFFFBEB),
    ],
    accentColor: Color(0xFF38BDF8),
    recordColor: Color(0xFFFB7185),
  );

  static const warmPaper = AcousticPalette(
    preset: AppThemePreset.warmPaper,
    isDark: false,
    topBarBackground: Color(0xFF4A3B32),
    topBarForeground: Color(0xFFD6C7BC),
    topBarActive: Color(0xFFFDE68A),
    topBarIndicator: Color(0xFFF59E0B),
    canvasBackground: Color(0xFFF7F2E8),
    panelBackground: Color(0xFFEDE5D6),
    cardBackground: Color(0xFFFFFFFF),
    dividerColor: Color(0xFFD5C8B5),
    textPrimary: Color(0xFF2F241D),
    textSecondary: Color(0xFF6E5C50),
    whiteKeyBg: Color(0xFFFFFCF5),
    whiteKeyText: Color(0xFF31251E),
    blackKeyBg: Color(0xFF3A2D26),
    whiteLaneBg: Color(0xFFF3ECE0),
    blackLaneBg: Color(0xFFE5DAC8),
    gridLine: Color(0xFFCEC0AC),
    octaveLine: Color(0xFF9F8D76),
    playheadColor: Color(0xFF3B2A20),
    pitchLineColor: Color(0xFFD97706),
    inTuneColor: Color(0xFF2F7D4A),
    nearTuneColor: Color(0xFFD97706),
    offTuneColor: Color(0xFFC2410C),
    hudBackground: Color(0xEBFFFBF2),
    hudBorder: Color(0xFFCDBEA8),
    spectrumLine: Color(0xFFB45309),
    peakHoldLine: Color(0xFFBE123C),
    harmonicMarker: Color(0xFF0F766E),
    fundamentalMarker: Color(0xFF2F7D4A),
    spectrogramStops: [
      Color(0xFFF7F2E8),
      Color(0xFFE6CCB2),
      Color(0xFFB08968),
      Color(0xFF7F5539),
      Color(0xFF9C2A2A),
      Color(0xFF2B1B17),
    ],
    accentColor: Color(0xFFB45309),
    recordColor: Color(0xFFDC2626),
  );

  static AcousticPalette forPreset(AppThemePreset preset) => switch (preset) {
        AppThemePreset.studioDark => studioDark,
        AppThemePreset.datunerLight => datunerLight,
        AppThemePreset.midnightOcean => midnightOcean,
        AppThemePreset.warmPaper => warmPaper,
      };

  static ThemeData buildThemeData(AppThemePreset preset) {
    final palette = forPreset(preset);
    final brightness = palette.isDark ? Brightness.dark : Brightness.light;
    final colorScheme = ColorScheme.fromSeed(
      seedColor: palette.accentColor,
      brightness: brightness,
      surface: palette.panelBackground,
      primary: palette.accentColor,
      error: palette.recordColor,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: palette.canvasBackground,
      cardColor: palette.cardBackground,
      dividerColor: palette.dividerColor,
      appBarTheme: AppBarTheme(
        backgroundColor: palette.topBarBackground,
        foregroundColor: palette.topBarActive,
        elevation: 0,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: palette.accentColor,
        thumbColor: palette.accentColor,
        inactiveTrackColor: palette.dividerColor,
      ),
      extensions: [palette],
    );
  }

  @override
  ThemeExtension<AcousticPalette> copyWith({
    AppThemePreset? preset,
    bool? isDark,
    Color? topBarBackground,
    Color? topBarForeground,
    Color? topBarActive,
    Color? topBarIndicator,
    Color? canvasBackground,
    Color? panelBackground,
    Color? cardBackground,
    Color? dividerColor,
    Color? textPrimary,
    Color? textSecondary,
    Color? whiteKeyBg,
    Color? whiteKeyText,
    Color? blackKeyBg,
    Color? whiteLaneBg,
    Color? blackLaneBg,
    Color? gridLine,
    Color? octaveLine,
    Color? playheadColor,
    Color? pitchLineColor,
    Color? inTuneColor,
    Color? nearTuneColor,
    Color? offTuneColor,
    Color? hudBackground,
    Color? hudBorder,
    Color? spectrumLine,
    Color? peakHoldLine,
    Color? harmonicMarker,
    Color? fundamentalMarker,
    List<Color>? spectrogramStops,
    Color? accentColor,
    Color? recordColor,
  }) {
    return AcousticPalette(
      preset: preset ?? this.preset,
      isDark: isDark ?? this.isDark,
      topBarBackground: topBarBackground ?? this.topBarBackground,
      topBarForeground: topBarForeground ?? this.topBarForeground,
      topBarActive: topBarActive ?? this.topBarActive,
      topBarIndicator: topBarIndicator ?? this.topBarIndicator,
      canvasBackground: canvasBackground ?? this.canvasBackground,
      panelBackground: panelBackground ?? this.panelBackground,
      cardBackground: cardBackground ?? this.cardBackground,
      dividerColor: dividerColor ?? this.dividerColor,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      whiteKeyBg: whiteKeyBg ?? this.whiteKeyBg,
      whiteKeyText: whiteKeyText ?? this.whiteKeyText,
      blackKeyBg: blackKeyBg ?? this.blackKeyBg,
      whiteLaneBg: whiteLaneBg ?? this.whiteLaneBg,
      blackLaneBg: blackLaneBg ?? this.blackLaneBg,
      gridLine: gridLine ?? this.gridLine,
      octaveLine: octaveLine ?? this.octaveLine,
      playheadColor: playheadColor ?? this.playheadColor,
      pitchLineColor: pitchLineColor ?? this.pitchLineColor,
      inTuneColor: inTuneColor ?? this.inTuneColor,
      nearTuneColor: nearTuneColor ?? this.nearTuneColor,
      offTuneColor: offTuneColor ?? this.offTuneColor,
      hudBackground: hudBackground ?? this.hudBackground,
      hudBorder: hudBorder ?? this.hudBorder,
      spectrumLine: spectrumLine ?? this.spectrumLine,
      peakHoldLine: peakHoldLine ?? this.peakHoldLine,
      harmonicMarker: harmonicMarker ?? this.harmonicMarker,
      fundamentalMarker: fundamentalMarker ?? this.fundamentalMarker,
      spectrogramStops: spectrogramStops ?? this.spectrogramStops,
      accentColor: accentColor ?? this.accentColor,
      recordColor: recordColor ?? this.recordColor,
    );
  }

  @override
  ThemeExtension<AcousticPalette> lerp(
    covariant ThemeExtension<AcousticPalette>? other,
    double t,
  ) {
    if (other is! AcousticPalette) return this;
    return t < 0.5 ? this : other;
  }
}
