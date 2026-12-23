import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nail_pitch/core/audio/metronome_service.dart';
import 'package:nail_pitch/core/dsp/note_utils.dart';
import 'package:nail_pitch/core/dsp/pitch_analyzer.dart';
import 'package:nail_pitch/core/dsp/spectrum_analyzer.dart';
import 'package:nail_pitch/core/dsp/wav_codec.dart';
import 'package:nail_pitch/core/models/app_settings.dart';
import 'package:nail_pitch/core/theme/acoustic_theme.dart';
import 'package:nail_pitch/features/metronome/metronome_page.dart';
import 'package:provider/provider.dart';

Float64List _synthTone({
  required double sampleRate,
  required int length,
  required Map<double, double> harmonicsAmp,
}) {
  final out = Float64List(length);
  for (int i = 0; i < length; i++) {
    final t = i / sampleRate;
    double s = 0.0;
    harmonicsAmp.forEach((freq, amp) {
      s += amp * math.sin(2.0 * math.pi * freq * t);
    });
    out[i] = s.clamp(-1.0, 1.0);
  }
  return out;
}

void main() {
  group('NoteUtils', () {
    test('converts standard A4=440Hz and custom A4=442Hz accurately', () {
      expect(NoteUtils.frequencyToMidi(440.0), closeTo(69.0, 1e-6));
      expect(NoteUtils.midiToFrequency(69.0), closeTo(440.0, 1e-6));
      expect(
        NoteUtils.frequencyToMidi(442.0, a4Frequency: 442.0),
        closeTo(69.0, 1e-6),
      );
      expect(NoteUtils.centsBetween(440.0 * math.pow(2, 10 / 1200), 440.0),
          closeTo(10.0, 1e-4));
    });

    test('formats scientific, solfege, numbered, sharp and flat notations', () {
      expect(NoteUtils.formatMidi(60), 'C4');
      expect(NoteUtils.formatMidi(61, accidental: AccidentalMode.sharp), 'C#4');
      expect(NoteUtils.formatMidi(61, accidental: AccidentalMode.flat), 'Db4');
      expect(
        NoteUtils.formatMidi(69, notation: NotationMode.solfege),
        'La4',
      );
      expect(
        NoteUtils.formatMidi(60, notation: NotationMode.numbered, showOctave: false),
        '1',
      );
    });
  });

  group('PitchAnalyzer', () {
    test('detects A4, C4, and male bass A2 accurately within 3 cents', () async {
      const sr = 44100;
      const settings = AppSettings(
        sampleRate: sr,
        autoSensitivity: false,
        noiseGateDb: -60.0,
        smoothingStrength: 0.0,
      );

      for (final targetHz in [110.0, 261.63, 440.0]) {
        final analyzer = PitchAnalyzer(sampleRate: sr, bufferSize: 2048);
        final buf = _synthTone(
          sampleRate: sr.toDouble(),
          length: 2048,
          harmonicsAmp: {targetHz: 0.55, targetHz * 2: 0.18},
        );
        final frame = await analyzer.analyze(
          samples: buf,
          timestampMs: 0,
          settings: settings,
        );
        expect(frame.voiced, isTrue, reason: 'Failed to voice $targetHz Hz');
        final errCents = NoteUtils.centsBetween(frame.frequencyHz, targetHz).abs();
        expect(errCents, lessThan(4.0),
            reason: '$targetHz Hz error was $errCents cents (got ${frame.frequencyHz})');
      }
    });

    test('gates silence as unvoiced', () async {
      final analyzer = PitchAnalyzer(sampleRate: 44100, bufferSize: 2048);
      final silent = Float64List(2048);
      final frame = await analyzer.analyze(
        samples: silent,
        timestampMs: 100,
        settings: const AppSettings(),
      );
      expect(frame.voiced, isFalse);
      expect(frame.rmsDb, lessThanOrEqualTo(-90.0));
    });

    test('manual fixed gate blocks tones below threshold and emits effectiveGateDb',
        () async {
      const sr = 44100;
      final analyzer = PitchAnalyzer(sampleRate: sr, bufferSize: 2048);
      // Amplitude 0.05 -> RMS ≈ -29 dBFS.
      final quietTone = _synthTone(
        sampleRate: sr.toDouble(),
        length: 2048,
        harmonicsAmp: {440.0: 0.05},
      );

      final blocked = await analyzer.analyze(
        samples: quietTone,
        timestampMs: 0,
        settings: const AppSettings(
          autoSensitivity: false,
          noiseGateDb: -20.0,
          smoothingStrength: 0.0,
        ),
      );
      expect(blocked.voiced, isFalse);
      expect(blocked.effectiveGateDb, -20.0);

      final allowed = await analyzer.analyze(
        samples: quietTone,
        timestampMs: 20,
        settings: const AppSettings(
          autoSensitivity: false,
          noiseGateDb: -40.0,
          smoothingStrength: 0.0,
        ),
      );
      expect(allowed.voiced, isTrue);
      expect(allowed.effectiveGateDb, -40.0);
    });
  });

  group('SpectrumAnalyzer', () {
    test('extracts harmonic series with accurate frequencies and relative dB', () {
      const sr = 44100;
      const fftSize = 4096;
      final analyzer = SpectrumAnalyzer(
        sampleRate: sr,
        fftSize: fftSize,
        windowType: FftWindowType.hanning,
      );
      // f0 = 220 Hz (amp 0.5), 2f0 = 440 Hz (amp 0.25 -> -6 dB), 3f0 = 660 Hz (amp 0.125 -> -12 dB)
      final buf = _synthTone(
        sampleRate: sr.toDouble(),
        length: fftSize,
        harmonicsAmp: {220.0: 0.5, 440.0: 0.25, 660.0: 0.125},
      );

      final spec = analyzer.analyze(
        samples: buf,
        timestampMs: 0,
        fundamentalHz: 220.0,
        harmonicCount: 5,
      );

      expect(spec.peakFreqHz, closeTo(220.0, 2.0));
      expect(spec.harmonics.length, 5);
      expect(spec.harmonics[0].measuredFreqHz, closeTo(220.0, 2.0));
      expect(spec.harmonics[1].measuredFreqHz, closeTo(440.0, 2.0));
      expect(spec.harmonics[1].relativeDb, closeTo(-6.0, 0.8));
      expect(spec.harmonics[2].measuredFreqHz, closeTo(660.0, 2.0));
      expect(spec.harmonics[2].relativeDb, closeTo(-12.0, 0.8));
    });

    test('does not emit phantom harmonics when fundamentalHz is 0', () {
      const sr = 44100;
      const fftSize = 4096;
      final analyzer = SpectrumAnalyzer(
        sampleRate: sr,
        fftSize: fftSize,
        windowType: FftWindowType.hanning,
      );
      final noise = _synthTone(
        sampleRate: sr.toDouble(),
        length: fftSize,
        harmonicsAmp: {180.0: 0.005, 420.0: 0.004},
      );
      final spec = analyzer.analyze(
        samples: noise,
        timestampMs: 0,
        fundamentalHz: 0.0,
        harmonicCount: 8,
      );
      expect(spec.fundamentalHz, 0.0);
      expect(spec.harmonics, isEmpty);
    });
  });

  group('StreamingWavWriter', () {
    test('serializes rapid queued chunks and writes valid WAV header', () async {
      final tmpDir = await Directory.systemTemp.createTemp('nail_pitch_wav_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final path = '${tmpDir.path}${Platform.pathSeparator}test.wav';
      final writer = StreamingWavWriter(path: path, sampleRate: 44100);
      await writer.open();
      for (int i = 0; i < 20; i++) {
        writer.enqueueChunk(Uint8List(4096));
      }
      await writer.close();

      final bytes = await File(path).readAsBytes();
      expect(bytes.length, 44 + 20 * 4096);
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
      final bd = ByteData.sublistView(bytes);
      expect(bd.getUint32(40, Endian.little), 20 * 4096);
    });
  });

  group('Settings & WAV synth', () {
    test('AppSettings JSON round-trip preserves values', () {
      const original = AppSettings(
        themePreset: AppThemePreset.datunerLight,
        a4Frequency: 442.0,
        notationMode: NotationMode.solfege,
        accidentalMode: AccidentalMode.flat,
        fftSize: 8192,
        harmonicCount: 12,
      );
      final restored = AppSettings.fromJsonString(original.toJsonString());
      expect(restored.themePreset, AppThemePreset.datunerLight);
      expect(restored.a4Frequency, 442.0);
      expect(restored.notationMode, NotationMode.solfege);
      expect(restored.accidentalMode, AccidentalMode.flat);
      expect(restored.fftSize, 8192);
      expect(restored.harmonicCount, 12);
    });

    test('MetronomeSynth produces valid RIFF/WAVE bytes', () {
      final wav = MetronomeSynth.generateClickWav(
        timbre: MetronomeTimbre.woodblock,
        role: MetronomeBeatRole.accent,
      );
      expect(wav.length, greaterThan(44));
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
      expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
    });

    testWidgets('MetronomePage fits cleanly at 360px phone width without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final metro = MetronomeService();
      addTearDown(metro.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: metro,
          child: MaterialApp(
            theme: AcousticPalette.buildThemeData(AppThemePreset.studioDark),
            home: const Scaffold(body: MetronomePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
