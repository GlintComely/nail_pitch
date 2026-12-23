import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'core/audio/audio_engine.dart';
import 'core/audio/metronome_service.dart';
import 'core/audio/pitch_pipe_service.dart';
import 'core/audio/playback_service.dart';
import 'core/storage/session_repository.dart';
import 'core/storage/settings_controller.dart';
import 'core/theme/acoustic_theme.dart';
import 'features/harmonics/harmonics_page.dart';
import 'features/metronome/metronome_page.dart';
import 'features/pitch_roll/pitch_roll_page.dart';
import 'features/settings/settings_page.dart';
import 'features/tuner/tuner_page.dart';

class NailPitchApp extends StatefulWidget {
  const NailPitchApp({
    super.key,
    required this.settingsController,
    required this.sessionRepository,
  });

  final SettingsController settingsController;
  final SessionRepository sessionRepository;

  @override
  State<NailPitchApp> createState() => _NailPitchAppState();
}

class _NailPitchAppState extends State<NailPitchApp> {
  late final AudioEngine _audioEngine;
  late final PlaybackService _playbackService;
  late final MetronomeService _metronomeService;
  late final PitchPipeService _pitchPipeService;

  @override
  void initState() {
    super.initState();
    _audioEngine = AudioEngine(
      sessionRepository: widget.sessionRepository,
      initialSettings: widget.settingsController.settings,
    );
    _playbackService = PlaybackService();
    _metronomeService = MetronomeService();
    _pitchPipeService = PitchPipeService();

    widget.settingsController.addListener(_onSettingsChanged);
  }

  void _onSettingsChanged() {
    unawaited(_audioEngine.updateSettings(widget.settingsController.settings));
  }

  @override
  void dispose() {
    widget.settingsController.removeListener(_onSettingsChanged);
    _audioEngine.dispose();
    _playbackService.dispose();
    _metronomeService.dispose();
    _pitchPipeService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: widget.settingsController),
        ChangeNotifierProvider.value(value: widget.sessionRepository),
        ChangeNotifierProvider.value(value: _audioEngine),
        ChangeNotifierProvider.value(value: _playbackService),
        ChangeNotifierProvider.value(value: _metronomeService),
        Provider.value(value: _pitchPipeService),
      ],
      child: Consumer<SettingsController>(
        builder: (context, settingsCtrl, _) {
          final preset = settingsCtrl.settings.themePreset;
          final themeData = AcousticPalette.buildThemeData(preset);
          final palette = AcousticPalette.forPreset(preset);
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: palette.topBarBackground,
              statusBarIconBrightness: Brightness.light,
              systemNavigationBarColor: palette.panelBackground,
              systemNavigationBarIconBrightness:
                  palette.isDark ? Brightness.light : Brightness.dark,
            ),
            child: MaterialApp(
              title: 'NailPitch',
              debugShowCheckedModeBanner: false,
              theme: themeData,
              home: const _HomeShell(),
            ),
          );
        },
      ),
    );
  }
}

class _HomeShell extends StatefulWidget {
  const _HomeShell();

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> with WidgetsBindingObserver {
  int _tabIndex = 0;
  bool _resumeMicOnForeground = false;

  static const _tabs = [
    _TopTabSpec(label: '卷帘', icon: Icons.show_chart_rounded),
    _TopTabSpec(label: '仪表', icon: Icons.speed_rounded),
    _TopTabSpec(label: '泛音', icon: Icons.layers_rounded),
    _TopTabSpec(label: '节拍', icon: Icons.av_timer_rounded),
    _TopTabSpec(label: '设置', icon: Icons.settings_rounded),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AudioEngine>().startListening(requestPermission: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final engine = context.read<AudioEngine>();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _resumeMicOnForeground = engine.isListening;
      if (engine.isListening && !engine.isRecording) {
        unawaited(engine.stopListening());
      }
      if (state == AppLifecycleState.detached) {
        context.read<MetronomeService>().stop();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_resumeMicOnForeground && !engine.isListening && _tabIndex <= 2) {
        unawaited(engine.startListening(requestPermission: false));
      }
    }
  }

  void _selectTab(int index) {
    if (_tabIndex == index) return;
    final engine = context.read<AudioEngine>();
    setState(() {
      _tabIndex = index;
    });
    // Enable FFT spectrum only when the Harmonics tab is visible to save battery.
    engine.setSpectrumEnabled(index == 2);
    // Auto-recover live microphone if it ever stopped after playback/backgrounding.
    if (index <= 2 && !engine.isListening && !engine.isRecording) {
      unawaited(engine.startListening(requestPermission: false));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AcousticPalette.of(context);

    return Scaffold(
      backgroundColor: palette.canvasBackground,
      body: Column(
        children: [
          // DaTuner-inspired top 5-Tab navigation bar.
          Container(
            color: palette.topBarBackground,
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 54,
                child: Row(
                  children: List.generate(_tabs.length, (i) {
                    final tab = _tabs[i];
                    final selected = i == _tabIndex;
                    final fg = selected
                        ? palette.topBarActive
                        : palette.topBarForeground;
                    return Expanded(
                      child: InkWell(
                        onTap: () => _selectTab(i),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(tab.icon, color: fg, size: 22),
                                const SizedBox(height: 2),
                                Text(
                                  tab.label,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: selected
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                    color: fg,
                                  ),
                                ),
                              ],
                            ),
                            if (selected)
                              Positioned(
                                left: 10,
                                right: 10,
                                bottom: 0,
                                child: Container(
                                  height: 3,
                                  decoration: BoxDecoration(
                                    color: palette.topBarIndicator,
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(2),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ),
          ),

          // Keep tabs alive with IndexedStack so audio & gestures never reset.
          Expanded(
            child: IndexedStack(
              index: _tabIndex,
              children: [
                PitchRollPage(isActive: _tabIndex == 0),
                TunerPage(isActive: _tabIndex == 1),
                HarmonicsPage(isActive: _tabIndex == 2),
                const MetronomePage(),
                const SettingsPage(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopTabSpec {
  const _TopTabSpec({required this.label, required this.icon});
  final String label;
  final IconData icon;
}
