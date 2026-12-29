import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/models/app_settings.dart';
import '../../../core/storage/session_repository.dart';
import '../../../core/storage/settings_controller.dart';
import '../../../core/theme/acoustic_theme.dart';

/// Tab 5: DaTuner-inspired grouped settings page with instant theme switcher,
/// tuning calibration, audio input, display notation, and advanced DSP options.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = AcousticPalette.of(context);
    final settingsCtrl = context.watch<SettingsController>();
    final settings = settingsCtrl.settings;
    final repo = context.watch<SessionRepository>();

    return ColoredBox(
      color: palette.canvasBackground,
      child: ListView(
        physics: const ClampingScrollPhysics(),
        cacheExtent: 600,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        children: [
          _SectionHeader(title: '外观与主题', palette: palette),
          const SizedBox(height: 8),
          _ThemePresetGrid(
            selectedPreset: settings.themePreset,
            onSelect: settingsCtrl.setTheme,
          ),

          const SizedBox(height: 22),
          _SectionHeader(title: '调音与律制', palette: palette),
          _SettingsCard(
            palette: palette,
            children: [
              _SliderTile(
                title: 'A4 基准频率',
                subtitle: '常用标准为 440.0 Hz',
                valueText: '${settings.a4Frequency.toStringAsFixed(1)} Hz',
                value: settings.a4Frequency,
                min: 415.0,
                max: 466.0,
                divisions: 102,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(a4Frequency: (v * 2).round() / 2.0),
                ),
                trailingAction: settings.a4Frequency != 440.0
                    ? TextButton(
                        onPressed: () =>
                            settingsCtrl.update(settings.copyWith(a4Frequency: 440.0)),
                        child: const Text('重置440'),
                      )
                    : null,
              ),
              _DividerLine(palette: palette),
              ListTile(
                title: Text('律制', style: TextStyle(color: palette.textPrimary)),
                subtitle: Text(
                  '后续可扩展纯律 / 五度相生律',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
                trailing: Text(
                  settings.temperament.displayName,
                  style: TextStyle(
                    color: palette.accentColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              _DividerLine(palette: palette),
              _SliderTile(
                title: '音准绿色容差',
                subtitle: '误差在此音分内判定为“准”',
                valueText: '±${settings.inTuneToleranceCents.round()} C',
                value: settings.inTuneToleranceCents,
                min: 2.0,
                max: 25.0,
                divisions: 23,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(inTuneToleranceCents: v.roundToDouble()),
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),
          _SectionHeader(title: '音频输入与人声检测', palette: palette),
          _SettingsCard(
            palette: palette,
            children: [
              ListTile(
                title: Text('采样率', style: TextStyle(color: palette.textPrimary)),
                subtitle: Text(
                  '修改后会重新启动麦克风流',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
                trailing: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 44100, label: Text('44.1k')),
                    ButtonSegment(value: 48000, label: Text('48k')),
                  ],
                  selected: {settings.sampleRate},
                  onSelectionChanged: (s) => settingsCtrl.update(
                    settings.copyWith(sampleRate: s.first),
                  ),
                ),
              ),
              _DividerLine(palette: palette),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '麦克风输入源',
                      style: TextStyle(fontSize: 15, color: palette.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      settings.micInputMode == MicInputMode.builtInPreferred
                          ? '连蓝牙耳机时使用手机内置麦，避免耳机通话降噪吞长音，耳机保持立体声播放'
                          : '启用蓝牙耳机 SCO 麦克风（部分耳机硬件通话降噪可能吞掉持续单音）',
                      style: TextStyle(color: palette.textSecondary, fontSize: 12),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<MicInputMode>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: const [
                          ButtonSegment(
                            value: MicInputMode.builtInPreferred,
                            label: Text('手机内置麦（推荐）'),
                          ),
                          ButtonSegment(
                            value: MicInputMode.systemOrBluetooth,
                            label: Text('蓝牙 / 系统麦'),
                          ),
                        ],
                        selected: {settings.micInputMode},
                        onSelectionChanged: (s) => settingsCtrl.update(
                          settings.copyWith(micInputMode: s.first),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _DividerLine(palette: palette),
              SwitchListTile(
                title: Text('自动灵敏度', style: TextStyle(color: palette.textPrimary)),
                subtitle: Text(
                  '动态跟踪环境底噪自动过滤静音',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
                value: settings.autoSensitivity,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(autoSensitivity: v),
                ),
              ),
              if (!settings.autoSensitivity) ...[
                _DividerLine(palette: palette),
                _SliderTile(
                  title: '手动固定门限',
                  subtitle: '低于该值不测音高（仪表页左侧也可直接拖动）',
                  valueText: settings.dbDisplayOffset == 0
                      ? '${settings.noiseGateDb.round()} dBFS'
                      : '${(settings.noiseGateDb + settings.dbDisplayOffset).clamp(0, 120).round()} dB',
                  value: settings.noiseGateDb,
                  min: -70.0,
                  max: -10.0,
                  divisions: 60,
                  onChanged: (v) => settingsCtrl.update(
                    settings.copyWith(noiseGateDb: v.roundToDouble()),
                  ),
                ),
              ],
              _DividerLine(palette: palette),
              _SliderTile(
                title: '仪表 dB 校准偏移',
                subtitle: '默认 68 贴近手机声压估读；设为 0 显示原始 dBFS',
                valueText: settings.dbDisplayOffset == 0
                    ? '0 (dBFS)'
                    : '+${settings.dbDisplayOffset.round()} dB',
                value: settings.dbDisplayOffset,
                min: 0.0,
                max: 96.0,
                divisions: 96,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(dbDisplayOffset: v.roundToDouble()),
                ),
                trailingAction: settings.dbDisplayOffset != 68.0
                    ? TextButton(
                        onPressed: () => settingsCtrl.update(
                          settings.copyWith(dbDisplayOffset: 68.0),
                        ),
                        child: const Text('默认68'),
                      )
                    : null,
              ),
              _DividerLine(palette: palette),
              ListTile(
                title: Text('检测音域', style: TextStyle(color: palette.textPrimary)),
                subtitle: Text(
                  settings.detectionRange.displayName,
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
                trailing: DropdownButton<DetectionRangePreset>(
                  value: settings.detectionRange,
                  underline: const SizedBox.shrink(),
                  dropdownColor: palette.cardBackground,
                  items: DetectionRangePreset.values
                      .map(
                        (r) => DropdownMenuItem(
                          value: r,
                          child: Text(r.displayName, style: const TextStyle(fontSize: 13)),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      settingsCtrl.update(settings.copyWith(detectionRange: v));
                    }
                  },
                ),
              ),
              _DividerLine(palette: palette),
              SwitchListTile(
                title: Text('点击琴键试听标准音', style: TextStyle(color: palette.textPrimary)),
                value: settings.playKeyPreviewSound,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(playKeyPreviewSound: v),
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),
          _SectionHeader(title: '显示与记谱选项', palette: palette),
          _SettingsCard(
            palette: palette,
            children: [
              ListTile(
                title: Text('音名记谱法', style: TextStyle(color: palette.textPrimary)),
                trailing: DropdownButton<NotationMode>(
                  value: settings.notationMode,
                  underline: const SizedBox.shrink(),
                  dropdownColor: palette.cardBackground,
                  items: NotationMode.values
                      .map(
                        (m) => DropdownMenuItem(
                          value: m,
                          child: Text(m.displayName, style: const TextStyle(fontSize: 13)),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      settingsCtrl.update(settings.copyWith(notationMode: v));
                    }
                  },
                ),
              ),
              _DividerLine(palette: palette),
              ListTile(
                title: Text('升降号风格', style: TextStyle(color: palette.textPrimary)),
                trailing: SegmentedButton<AccidentalMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: AccidentalMode.sharp, label: Text('#')),
                    ButtonSegment(value: AccidentalMode.flat, label: Text('b')),
                  ],
                  selected: {settings.accidentalMode},
                  onSelectionChanged: (s) => settingsCtrl.update(
                    settings.copyWith(accidentalMode: s.first),
                  ),
                ),
              ),
              _DividerLine(palette: palette),
              SwitchListTile(
                title: Text('显示八度数字', style: TextStyle(color: palette.textPrimary)),
                subtitle: Text(
                  '例如 A4 / C3',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
                value: settings.showOctaveNumbers,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(showOctaveNumbers: v),
                ),
              ),
              _DividerLine(palette: palette),
              ListTile(
                title: Text('卷帘曲线配色', style: TextStyle(color: palette.textPrimary)),
                trailing: SegmentedButton<PitchCurveColorMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: PitchCurveColorMode.byTune,
                      label: Text('按音准'),
                    ),
                    ButtonSegment(
                      value: PitchCurveColorMode.solid,
                      label: Text('单色'),
                    ),
                  ],
                  selected: {settings.curveColorMode},
                  onSelectionChanged: (s) => settingsCtrl.update(
                    settings.copyWith(curveColorMode: s.first),
                  ),
                ),
              ),
              _DividerLine(palette: palette),
              _SliderTile(
                title: '卷帘默认滚屏速度',
                subtitle: '单屏显示时长（画布内也可用双指缩放）',
                valueText: '${settings.scrollSpeedSecondsPerScreen.toStringAsFixed(1)} 秒/屏',
                value: settings.scrollSpeedSecondsPerScreen,
                min: 2.0,
                max: 16.0,
                divisions: 28,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(
                    scrollSpeedSecondsPerScreen: (v * 2).round() / 2.0,
                  ),
                ),
              ),
              _DividerLine(palette: palette),
              SwitchListTile(
                title: Text('保持屏幕常亮', style: TextStyle(color: palette.textPrimary)),
                value: settings.keepScreenOn,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(keepScreenOn: v),
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),
          _SectionHeader(title: '频谱泛音与高级 DSP', palette: palette),
          _SettingsCard(
            palette: palette,
            children: [
              ListTile(
                title: Text('FFT 窗口大小', style: TextStyle(color: palette.textPrimary)),
                subtitle: Text(
                  '越大频率越精细，越小刷新越快',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
                trailing: DropdownButton<int>(
                  value: settings.fftSize,
                  underline: const SizedBox.shrink(),
                  dropdownColor: palette.cardBackground,
                  items: const [1024, 2048, 4096, 8192]
                      .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      settingsCtrl.update(settings.copyWith(fftSize: v));
                    }
                  },
                ),
              ),
              _DividerLine(palette: palette),
              ListTile(
                title: Text('窗函数', style: TextStyle(color: palette.textPrimary)),
                trailing: DropdownButton<FftWindowType>(
                  value: settings.fftWindow,
                  underline: const SizedBox.shrink(),
                  dropdownColor: palette.cardBackground,
                  items: FftWindowType.values
                      .map(
                        (w) => DropdownMenuItem(
                          value: w,
                          child: Text(w.displayName, style: const TextStyle(fontSize: 13)),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      settingsCtrl.update(settings.copyWith(fftWindow: v));
                    }
                  },
                ),
              ),
              _DividerLine(palette: palette),
              _SliderTile(
                title: '泛音列显示阶数',
                subtitle: 'f0 至 Nf0',
                valueText: '${settings.harmonicCount} 阶',
                value: settings.harmonicCount.toDouble(),
                min: 4,
                max: 16,
                divisions: 12,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(harmonicCount: v.round()),
                ),
              ),
              _DividerLine(palette: palette),
              SwitchListTile(
                title: Text('显示峰值保持曲线', style: TextStyle(color: palette.textPrimary)),
                value: settings.showPeakHold,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(showPeakHold: v),
                ),
              ),
              _DividerLine(palette: palette),
              SwitchListTile(
                title: Text('八度防跳变保护', style: TextStyle(color: palette.textPrimary)),
                subtitle: Text(
                  '抑制人声瞬态谐波引起的单帧八度跳跃',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
                value: settings.octaveGuardEnabled,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(octaveGuardEnabled: v),
                ),
              ),
              _DividerLine(palette: palette),
              _SliderTile(
                title: '音高曲线平滑度',
                subtitle: '越高越稳，越低越灵敏（适合测颤音）',
                valueText: '${(settings.smoothingStrength * 100).round()}%',
                value: settings.smoothingStrength,
                min: 0.0,
                max: 0.85,
                divisions: 17,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(smoothingStrength: v),
                ),
              ),
              _DividerLine(palette: palette),
              _SliderTile(
                title: '最小置信度',
                subtitle: 'YIN 周期性阈值，过滤气声/杂音',
                valueText: '${(settings.minConfidence * 100).round()}%',
                value: settings.minConfidence,
                min: 0.35,
                max: 0.95,
                divisions: 12,
                onChanged: (v) => settingsCtrl.update(
                  settings.copyWith(minConfidence: v),
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),
          _SectionHeader(title: '数据与关于', palette: palette),
          _SettingsCard(
            palette: palette,
            children: [
              ListTile(
                leading: Icon(Icons.library_music_outlined,
                    color: palette.textSecondary),
                title: Text('本地录音数量', style: TextStyle(color: palette.textPrimary)),
                trailing: Text(
                  '${repo.sessions.length} 条',
                  style: TextStyle(color: palette.textSecondary),
                ),
              ),
              _DividerLine(palette: palette),
              ListTile(
                leading: Icon(Icons.restore_rounded, color: palette.textSecondary),
                title: Text('恢复默认设置', style: TextStyle(color: palette.textPrimary)),
                onTap: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('恢复默认设置'),
                      content: const Text('确定将所有主题与声学参数恢复为初始默认值吗？'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('确定'),
                        ),
                      ],
                    ),
                  );
                  if (ok == true) {
                    await settingsCtrl.resetDefaults();
                  }
                },
              ),
              _DividerLine(palette: palette),
              ListTile(
                leading: Icon(Icons.info_outline_rounded,
                    color: palette.textSecondary),
                title: Text('NailPitch', style: TextStyle(color: palette.textPrimary)),
                subtitle: Text(
                  'v1.0.2 · 音高监测 / 调音 / 泛音频谱 / 节拍器',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
              ),
              _DividerLine(palette: palette),
              ListTile(
                leading: Icon(Icons.code_rounded, color: palette.textSecondary),
                title: Text('开源地址', style: TextStyle(color: palette.textPrimary)),
                subtitle: Text(
                  'https://github.com/GlintComely/nail_pitch\nMIT License',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
                isThreeLine: true,
                trailing: Icon(
                  Icons.copy_rounded,
                  size: 18,
                  color: palette.accentColor,
                ),
                onTap: () async {
                  const url = 'https://github.com/GlintComely/nail_pitch';
                  await Clipboard.setData(const ClipboardData(text: url));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已复制开源地址')),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.palette});

  final String title;
  final AcousticPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: palette.accentColor,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.palette, required this.children});

  final AcousticPalette palette;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          color: palette.cardBackground,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: palette.dividerColor),
        ),
        child: Column(children: children),
      ),
    );
  }
}

class _ThemePresetGrid extends StatelessWidget {
  const _ThemePresetGrid({
    required this.selectedPreset,
    required this.onSelect,
  });

  final AppThemePreset selectedPreset;
  final ValueChanged<AppThemePreset> onSelect;

  Widget _buildCard(AppThemePreset preset) {
    final p = AcousticPalette.forPreset(preset);
    final selected = selectedPreset == preset;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => onSelect(preset),
        child: Container(
          height: 68,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: p.panelBackground,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? p.accentColor : p.dividerColor,
              width: selected ? 2.2 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      _SwatchDot(color: p.topBarBackground),
                      const SizedBox(width: 3),
                      _SwatchDot(color: p.accentColor),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      _SwatchDot(color: p.spectrumLine),
                      const SizedBox(width: 3),
                      _SwatchDot(color: p.peakHoldLine),
                    ],
                  ),
                ],
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preset.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    Text(
                      preset.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final presets = AppThemePreset.values;
    return RepaintBoundary(
      child: Column(
        children: [
          Row(
            children: [
              _buildCard(presets[0]),
              const SizedBox(width: 10),
              _buildCard(presets[1]),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _buildCard(presets[2]),
              const SizedBox(width: 10),
              _buildCard(presets[3]),
            ],
          ),
        ],
      ),
    );
  }
}

class _DividerLine extends StatelessWidget {
  const _DividerLine({required this.palette});

  final AcousticPalette palette;

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      indent: 16,
      endIndent: 16,
      color: palette.dividerColor,
    );
  }
}

class _SwatchDot extends StatelessWidget {
  const _SwatchDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 11,
      height: 11,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.black12, width: 0.5),
      ),
    );
  }
}

class _SliderTile extends StatelessWidget {
  const _SliderTile({
    required this.title,
    required this.subtitle,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.trailingAction,
  });

  final String title;
  final String subtitle;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final Widget? trailingAction;

  @override
  Widget build(BuildContext context) {
    final palette = AcousticPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        color: palette.textPrimary,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailingAction != null) trailingAction!,
              Text(
                valueText,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: palette.accentColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
