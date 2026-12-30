import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/audio/audio_engine.dart';
import '../../../core/dsp/note_utils.dart';
import '../../../core/models/harmonic_partial.dart';
import '../../../core/models/spectrum_frame.dart';
import '../../../core/storage/settings_controller.dart';
import '../../../core/theme/acoustic_theme.dart';
import 'widgets/spectrogram_painter.dart';
import 'widgets/spectrum_painter.dart';

/// Tab 3: Spectroid-style FFT spectrum + waterfall spectrogram + measured
/// harmonic series (`f0, 2f0, 3f0...`) with collapsible partial strength list.
class HarmonicsPage extends StatefulWidget {
  const HarmonicsPage({super.key, required this.isActive});

  final bool isActive;

  @override
  State<HarmonicsPage> createState() => _HarmonicsPageState();
}

class _HarmonicsPageState extends State<HarmonicsPage> {
  static const int _specWidth = 256;
  static const int _specHeight = 120;
  static const double _minHz = 20.0;
  static const double _maxHz = 16000.0;

  final Uint8List _pixels = Uint8List(_specWidth * _specHeight * 4);
  final Uint8List _colorLut = Uint8List(256 * 4);
  ui.Image? _waterfallImage;
  final ValueNotifier<ui.Image?> _waterfallNotifier =
      ValueNotifier<ui.Image?>(null);
  final ValueNotifier<int> _spectrumTick = ValueNotifier<int>(0);
  final ValueNotifier<int> _tableTick = ValueNotifier<int>(0);

  // Precomputed log-frequency -> FFT bin lookup table so we avoid calling
  // math.pow(10, ...) 512 times on every incoming FFT frame.
  Int32List? _colBinStart;
  Int32List? _colBinEnd;
  int _cachedFftSize = 0;
  int _cachedSampleRate = 0;

  bool _decoding = false;
  bool _paused = false;
  bool _showHarmonicTable = true;
  double? _lockedF0Hz;
  SpectrumFrame? _frozenFrame;
  List<HarmonicPartial> _stableHarmonics = const [];
  DateTime _lastHarmonicsAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastTableNotifyAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastF0Rounded = -1;
  bool _lastHasHarmonics = false;
  AudioEngine? _engine;
  AcousticPalette? _activePalette;

  @override
  void initState() {
    super.initState();
    _rebuildColorLut(AcousticPalette.studioDark);
    _fillWaterfallBackground(AcousticPalette.studioDark);
  }

  @override
  void didUpdateWidget(covariant HarmonicsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _spectrumTick.value++;
      _tableTick.value++;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextEngine = context.read<AudioEngine>();
    if (_engine != nextEngine) {
      _engine?.latestSpectrum.removeListener(_onSpectrumFrame);
      _engine = nextEngine;
      _engine?.latestSpectrum.addListener(_onSpectrumFrame);
    }
    final palette = AcousticPalette.of(context);
    if (_activePalette?.preset != palette.preset) {
      _activePalette = palette;
      _rebuildColorLut(palette);
      _fillWaterfallBackground(palette);
    }
  }

  void _rebuildColorLut(AcousticPalette palette) {
    for (int i = 0; i < 256; i++) {
      final color = palette.sampleSpectrogram(i / 255.0);
      final idx = i * 4;
      _colorLut[idx] = (color.r * 255).round();
      _colorLut[idx + 1] = (color.g * 255).round();
      _colorLut[idx + 2] = (color.b * 255).round();
      _colorLut[idx + 3] = 255;
    }
  }

  void _fillWaterfallBackground(AcousticPalette palette) {
    final bg = palette.isDark ? const Color(0xFF040507) : palette.canvasBackground;
    final r = (bg.r * 255).round();
    final g = (bg.g * 255).round();
    final b = (bg.b * 255).round();
    for (int i = 0; i < _pixels.length; i += 4) {
      _pixels[i] = r;
      _pixels[i + 1] = g;
      _pixels[i + 2] = b;
      _pixels[i + 3] = 255;
    }
  }

  void _onSpectrumFrame() {
    if (!widget.isActive || _paused || !mounted) return;
    final frame = _engine?.latestSpectrum.value;
    final palette = _activePalette;
    if (frame == null || palette == null) return;

    final now = DateTime.now();
    if (frame.harmonics.isNotEmpty) {
      _stableHarmonics = frame.harmonics;
      _lastHarmonicsAt = now;
    } else if (_lockedF0Hz == null &&
        _stableHarmonics.isNotEmpty &&
        now.difference(_lastHarmonicsAt).inMilliseconds > 550) {
      _stableHarmonics = const [];
    }

    _pushWaterfallRow(frame);
    _frozenFrame = frame;
    _spectrumTick.value++;

    // Update the f0 badge & harmonic table via a scoped notifier at ~15 Hz
    // instead of rebuilding the entire HarmonicsPage on every 43 Hz FFT frame.
    final f0Rounded = (frame.fundamentalHz * 2).round();
    final hasHarmonics = _stableHarmonics.isNotEmpty;
    final stateChanged =
        hasHarmonics != _lastHasHarmonics || f0Rounded != _lastF0Rounded;
    if (stateChanged ||
        (hasHarmonics &&
            now.difference(_lastTableNotifyAt).inMilliseconds >= 66)) {
      _lastHasHarmonics = hasHarmonics;
      _lastF0Rounded = f0Rounded;
      _lastTableNotifyAt = now;
      _tableTick.value++;
    }
  }

  void _ensureBinLookup(SpectrumFrame frame) {
    if (_colBinStart != null &&
        _cachedFftSize == frame.fftSize &&
        _cachedSampleRate == frame.sampleRate) {
      return;
    }
    _cachedFftSize = frame.fftSize;
    _cachedSampleRate = frame.sampleRate;
    final starts = Int32List(_specWidth);
    final ends = Int32List(_specWidth);
    final logMin = math.log(_minHz) / math.ln10;
    final logMax = math.log(_maxHz) / math.ln10;
    final binWidth = frame.binWidthHz;
    final maxBin = frame.magnitudesDb.length - 1;

    for (int x = 0; x < _specWidth; x++) {
      final f0 = math.pow(10, logMin + (x / _specWidth) * (logMax - logMin)).toDouble();
      final f1 = math
          .pow(10, logMin + ((x + 1) / _specWidth) * (logMax - logMin))
          .toDouble();
      final i0 = (f0 / binWidth).floor().clamp(1, maxBin);
      final i1 = (f1 / binWidth).ceil().clamp(i0, maxBin);
      starts[x] = i0;
      ends[x] = i1;
    }
    _colBinStart = starts;
    _colBinEnd = ends;
  }

  void _pushWaterfallRow(SpectrumFrame frame) {
    _ensureBinLookup(frame);
    final starts = _colBinStart!;
    final ends = _colBinEnd!;
    final rowBytes = _specWidth * 4;
    // Scroll existing rows downward by 1 pixel row.
    _pixels.setRange(rowBytes, _pixels.length, _pixels, 0);

    final bins = frame.magnitudesDb;
    for (int x = 0; x < _specWidth; x++) {
      final i0 = starts[x];
      final i1 = ends[x];
      double maxDb = bins[i0];
      for (int i = i0 + 1; i <= i1; i++) {
        if (bins[i] > maxDb) maxDb = bins[i];
      }

      // Map [-115, -18] dBFS -> [0, 255] via precomputed RGBA LUT.
      final lutIdx = (((maxDb + 115.0) * (255.0 / 97.0)).round().clamp(0, 255)) * 4;
      final idx = x * 4;
      _pixels[idx] = _colorLut[lutIdx];
      _pixels[idx + 1] = _colorLut[lutIdx + 1];
      _pixels[idx + 2] = _colorLut[lutIdx + 2];
      _pixels[idx + 3] = 255;
    }

    if (_decoding) return;
    _decoding = true;
    ui.decodeImageFromPixels(
      Uint8List.fromList(_pixels),
      _specWidth,
      _specHeight,
      ui.PixelFormat.rgba8888,
      (img) {
        _decoding = false;
        if (!mounted) {
          img.dispose();
          return;
        }
        final old = _waterfallImage;
        _waterfallImage = img;
        _waterfallNotifier.value = img;
        old?.dispose();
      },
    );
  }

  @override
  void dispose() {
    _engine?.latestSpectrum.removeListener(_onSpectrumFrame);
    _waterfallNotifier.dispose();
    _spectrumTick.dispose();
    _tableTick.dispose();
    _waterfallImage?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AcousticPalette.of(context);
    final settingsCtrl = context.watch<SettingsController>();
    final settings = settingsCtrl.settings;
    final engine = context.watch<AudioEngine>();

    return ColoredBox(
      color: palette.canvasBackground,
      child: Column(
        children: [
          // Compact control strip.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: palette.panelBackground,
              border: Border(bottom: BorderSide(color: palette.dividerColor)),
            ),
            child: Row(
              children: [
                // Fundamental frequency / lock toggle chip.
                ValueListenableBuilder<int>(
                  valueListenable: _tableTick,
                  builder: (context, _, __) {
                    final frame = _paused ? _frozenFrame : engine.latestSpectrum.value;
                    final f0 = _lockedF0Hz ?? frame?.fundamentalHz ?? 0.0;
                    final f0Midi = f0 > 0
                        ? NoteUtils.frequencyToMidi(
                            f0,
                            a4Frequency: settings.a4Frequency,
                            temperament: settings.temperament,
                          ).round()
                        : null;
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        setState(() {
                          if (_lockedF0Hz != null) {
                            _lockedF0Hz = null;
                          } else if (f0 > 0) {
                            _lockedF0Hz = f0;
                          }
                        });
                        engine.setLockedFundamentalHz(_lockedF0Hz);
                        _tableTick.value++;
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(
                          color: _lockedF0Hz != null
                              ? palette.fundamentalMarker.withValues(alpha: 0.18)
                              : palette.cardBackground,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _lockedF0Hz != null
                                ? palette.fundamentalMarker
                                : palette.dividerColor,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _lockedF0Hz != null ? Icons.lock : Icons.lock_open,
                              size: 13,
                              color: _lockedF0Hz != null
                                  ? palette.fundamentalMarker
                                  : palette.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              f0 > 0
                                  ? 'f0 ${f0.toStringAsFixed(1)}Hz (${NoteUtils.formatMidi(f0Midi!, notation: settings.notationMode, accidental: settings.accidentalMode)})'
                                  : 'f0 --',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: f0 > 0
                                    ? palette.fundamentalMarker
                                    : palette.textSecondary,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const Spacer(),
                IconButton(
                  tooltip: '重置峰值保持',
                  visualDensity: VisualDensity.compact,
                  color: palette.peakHoldLine,
                  onPressed: engine.resetPeakHold,
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
                IconButton(
                  tooltip: settings.showHarmonicMarkers ? '隐藏泛音标线' : '显示泛音标线',
                  visualDensity: VisualDensity.compact,
                  color: settings.showHarmonicMarkers
                      ? palette.harmonicMarker
                      : palette.textSecondary,
                  onPressed: () => settingsCtrl.update(
                    settings.copyWith(
                      showHarmonicMarkers: !settings.showHarmonicMarkers,
                    ),
                  ),
                  icon: const Icon(Icons.multiline_chart_rounded, size: 20),
                ),
                IconButton(
                  tooltip: _showHarmonicTable ? '收起泛音表' : '展开泛音表',
                  visualDensity: VisualDensity.compact,
                  color: _showHarmonicTable
                      ? palette.accentColor
                      : palette.textSecondary,
                  onPressed: () =>
                      setState(() => _showHarmonicTable = !_showHarmonicTable),
                  icon: const Icon(Icons.table_chart_outlined, size: 20),
                ),
                IconButton(
                  tooltip: _paused ? '继续采集' : '暂停画面',
                  visualDensity: VisualDensity.compact,
                  color: _paused ? palette.accentColor : palette.textPrimary,
                  onPressed: () {
                    setState(() {
                      _paused = !_paused;
                      if (_paused) {
                        _frozenFrame = engine.latestSpectrum.value;
                      }
                    });
                  },
                  icon: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                      size: 22),
                ),
              ],
            ),
          ),

          // Upper FFT spectrum graph (Spectroid style).
          Expanded(
            flex: _showHarmonicTable ? 42 : 55,
            child: RepaintBoundary(
              child: ValueListenableBuilder<int>(
                valueListenable: _spectrumTick,
                builder: (context, _, __) {
                  return CustomPaint(
                    size: Size.infinite,
                    painter: SpectrumPainter(
                      frame: _paused ? _frozenFrame : engine.latestSpectrum.value,
                      palette: palette,
                      showPeakHold: settings.showPeakHold,
                      showHarmonicMarkers: settings.showHarmonicMarkers,
                      minHz: _minHz,
                      maxHz: _maxHz,
                    ),
                  );
                },
              ),
            ),
          ),

          // Lower waterfall spectrogram.
          Expanded(
            flex: _showHarmonicTable ? 28 : 45,
            child: RepaintBoundary(
              child: ValueListenableBuilder<ui.Image?>(
                valueListenable: _waterfallNotifier,
                builder: (context, img, __) {
                  return CustomPaint(
                    size: Size.infinite,
                    painter: SpectrogramPainter(
                      image: img,
                      palette: palette,
                    ),
                  );
                },
              ),
            ),
          ),

          // Collapsible harmonic series strength panel.
          if (_showHarmonicTable)
            Expanded(
              flex: 30,
              child: RepaintBoundary(
                child: ValueListenableBuilder<int>(
                  valueListenable: _tableTick,
                  builder: (context, _, __) {
                    final frame = _paused ? _frozenFrame : engine.latestSpectrum.value;
                    return _HarmonicTablePanel(
                      harmonics: _paused
                          ? (frame?.harmonics.isNotEmpty == true
                              ? frame!.harmonics
                              : _stableHarmonics)
                          : _stableHarmonics,
                      palette: palette,
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HarmonicTablePanel extends StatelessWidget {
  const _HarmonicTablePanel({
    required this.harmonics,
    required this.palette,
  });

  final List<HarmonicPartial> harmonics;
  final AcousticPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: palette.panelBackground,
        border: Border(top: BorderSide(color: palette.dividerColor)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
            child: Row(
              children: [
                Text(
                  '泛音列测量',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
                const Spacer(),
                Text(
                  '阶数 · 频率 · 相对基频 dB · 偏差',
                  style: TextStyle(fontSize: 10.5, color: palette.textSecondary),
                ),
              ],
            ),
          ),
          Expanded(
            child: harmonics.isEmpty
                ? Center(
                    child: Text(
                      '发声或锁定基频 f0 后自动列出各阶泛音',
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                    itemExtent: 26.0,
                    itemCount: harmonics.length,
                    itemBuilder: (_, i) {
                      final h = harmonics[i];
                      final isF0 = h.order == 1;
                      // Map relative dB [-48, +6] to bar width [0.05, 1.0].
                      final barFrac = ((h.relativeDb + 48.0) / 54.0).clamp(0.03, 1.0);
                      final barColor =
                          isF0 ? palette.fundamentalMarker : palette.harmonicMarker;
                      return Row(
                        children: [
                            SizedBox(
                              width: 34,
                              child: Text(
                                isF0 ? 'f0' : '${h.order}f0',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: barColor,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 68,
                              child: Text(
                                '${h.measuredFreqHz.toStringAsFixed(1)}Hz',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: palette.textPrimary,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            Expanded(
                              child: Container(
                                height: 8,
                                margin: const EdgeInsets.symmetric(horizontal: 6),
                                decoration: BoxDecoration(
                                  color: palette.dividerColor.withValues(alpha: 0.4),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                alignment: Alignment.centerLeft,
                                child: FractionallySizedBox(
                                  widthFactor: barFrac,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: barColor,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 54,
                              child: Text(
                                isF0
                                    ? '${h.magnitudeDb.toStringAsFixed(0)}dB'
                                    : '${h.relativeDb >= 0 ? '+' : ''}${h.relativeDb.toStringAsFixed(1)}dB',
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: palette.textPrimary,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          SizedBox(
                            width: 44,
                            child: Text(
                              '${h.centsOffset >= 0 ? '+' : ''}${h.centsOffset.toStringAsFixed(0)}C',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: h.centsOffset.abs() <= 10
                                    ? palette.inTuneColor
                                    : palette.textSecondary,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
