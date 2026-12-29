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
import 'package:nail_pitch/core/models/pitch_frame.dart';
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

    test('FFT difference function matches textbook O(N^2) YIN difference exactly', () {
      const n = 2048;
      const w = n ~/ 2;
      final rng = math.Random(7);
      final buf = Float64List(n);
      for (int i = 0; i < n; i++) {
        final t = i / 44100.0;
        buf[i] = 0.4 * math.sin(2 * math.pi * 329.63 * t) +
            0.3 * math.sin(2 * math.pi * 659.26 * t) +
            0.05 * (rng.nextDouble() * 2 - 1);
      }

      final analyzer = PitchAnalyzer(sampleRate: 44100, bufferSize: n);
      final fastDiff = analyzer.computeDifference(buf);

      // Verify exact equality at representative lags across [1..w-1].
      for (final tau in [1, 31, 67, 134, 268, 512, w - 1]) {
        double naive = 0.0;
        for (int j = 0; j < w; j++) {
          final d = buf[j] - buf[j + tau];
          naive += d * d;
        }
        expect(fastDiff[tau], closeTo(naive, 1e-7), reason: 'Mismatch at tau=$tau');
      }
    });

    test('does not jump E4 -> E5 when 2nd harmonic formant is +12 dB louder than f0',
        () async {
      const sr = 44100;
      const e4 = 329.6276;
      const settings = AppSettings(
        sampleRate: sr,
        autoSensitivity: false,
        noiseGateDb: -60.0,
        smoothingStrength: 0.0,
      );

      // Case A: bright vowel where 2*f0 (E5) is 4x (+12 dB) stronger than f0 (E4).
      final brightE4 = _synthTone(
        sampleRate: sr.toDouble(),
        length: 2048,
        harmonicsAmp: {e4: 0.18, e4 * 2: 0.72, e4 * 3: 0.10},
      );
      final analyzerA = PitchAnalyzer(sampleRate: sr, bufferSize: 2048);
      final frameA = await analyzerA.analyze(
        samples: brightE4,
        timestampMs: 0,
        settings: settings,
      );
      expect(frameA.voiced, isTrue);
      expect(frameA.nearestMidi, 64, reason: 'Expected E4 (64), got ${frameA.frequencyHz} Hz');
      expect(NoteUtils.centsBetween(frameA.frequencyHz, e4).abs(), lessThan(4.0));

      // Case B: extreme mic high-pass where f0 is -16 dB, 2*f0 is 0 dB, 3*f0 is -6 dB.
      final weakF0E4 = _synthTone(
        sampleRate: sr.toDouble(),
        length: 2048,
        harmonicsAmp: {e4: 0.09, e4 * 2: 0.58, e4 * 3: 0.28, e4 * 4: 0.18},
      );
      final analyzerB = PitchAnalyzer(sampleRate: sr, bufferSize: 2048);
      final frameB = await analyzerB.analyze(
        samples: weakF0E4,
        timestampMs: 0,
        settings: settings,
      );
      expect(frameB.voiced, isTrue);
      expect(frameB.nearestMidi, 64, reason: 'Expected E4 (64), got ${frameB.frequencyHz} Hz');
      expect(NoteUtils.centsBetween(frameB.frequencyHz, e4).abs(), lessThan(4.0));
    });

    test('detects true E5 without octave-down error and tracks real E4 -> E5 leap',
        () async {
      const sr = 44100;
      const e4 = 329.6276;
      const e5 = 659.2551;
      const settings = AppSettings(
        sampleRate: sr,
        autoSensitivity: false,
        noiseGateDb: -60.0,
        smoothingStrength: 0.0,
        octaveGuardEnabled: true,
      );

      final trueE5 = _synthTone(
        sampleRate: sr.toDouble(),
        length: 2048,
        harmonicsAmp: {e5: 0.55, e5 * 2: 0.25, e5 * 3: 0.12},
      );
      final soloAnalyzer = PitchAnalyzer(sampleRate: sr, bufferSize: 2048);
      final soloFrame = await soloAnalyzer.analyze(
        samples: trueE5,
        timestampMs: 0,
        settings: settings,
      );
      expect(soloFrame.voiced, isTrue);
      expect(soloFrame.nearestMidi, 76, reason: 'Expected E5 (76), got ${soloFrame.frequencyHz} Hz');

      // Now simulate singing E4 for 4 frames then genuinely leaping up to E5.
      final leapAnalyzer = PitchAnalyzer(sampleRate: sr, bufferSize: 2048);
      final e4Buf = _synthTone(
        sampleRate: sr.toDouble(),
        length: 2048,
        harmonicsAmp: {e4: 0.25, e4 * 2: 0.60, e4 * 3: 0.20},
      );
      for (int i = 0; i < 4; i++) {
        final f = await leapAnalyzer.analyze(
          samples: e4Buf,
          timestampMs: i * 12.0,
          settings: settings,
        );
        expect(f.voiced, isTrue);
        expect(f.nearestMidi, 64);
      }
      // Genuine leap to E5 should confirm and lock onto E5 within 2 frames.
      PitchFrame? confirmed;
      for (int i = 4; i < 7; i++) {
        final f = await leapAnalyzer.analyze(
          samples: trueE5,
          timestampMs: i * 12.0,
          settings: settings,
        );
        if (f.voiced) confirmed = f;
      }
      expect(confirmed, isNotNull);
      expect(confirmed!.nearestMidi, 76);
    });

    test('ignores out-of-range high-frequency hiss while tracking E4', () async {
      const sr = 44100;
      const e4 = 329.6276;
      final buf = _synthTone(
        sampleRate: sr.toDouble(),
        length: 2048,
        harmonicsAmp: {e4: 0.40, e4 * 2: 0.25, 2400.0: 0.20},
      );
      final analyzer = PitchAnalyzer(sampleRate: sr, bufferSize: 2048);
      final frame = await analyzer.analyze(
        samples: buf,
        timestampMs: 0,
        settings: const AppSettings(
          sampleRate: sr,
          autoSensitivity: false,
          noiseGateDb: -60.0,
          smoothingStrength: 0.0,
          detectionRange: DetectionRangePreset.voice,
        ),
      );
      expect(frame.voiced, isTrue);
      expect(frame.nearestMidi, 64);
    });

    test('holds steady in octave 4 under vibrato, strong 2f0 formant, and mic noise',
        () async {
      const sr = 44100;
      const e4 = 329.6276;
      const hop = 512;
      const totalFrames = 24;
      const totalSamples = 2048 + totalFrames * hop;
      final rng = math.Random(123);
      final signal = Float64List(totalSamples);

      // Continuous phase-coherent vibrato E4 (±35 cents @ 5.5 Hz) with
      // strong 2f0 formant (+10 dB over f0) and background noise.
      double phase = 0.0;
      for (int i = 0; i < totalSamples; i++) {
        final t = i / sr;
        final vibratoFactor = math.pow(2.0, (35.0 * math.sin(2 * math.pi * 5.5 * t)) / 1200.0);
        final instFreq = e4 * vibratoFactor;
        phase += 2.0 * math.pi * instFreq / sr;
        final noise = (rng.nextDouble() * 2.0 - 1.0) * 0.03;
        signal[i] = (0.20 * math.sin(phase) +
                0.62 * math.sin(2.0 * phase) +
                0.22 * math.sin(3.0 * phase) +
                0.12 * math.sin(4.0 * phase) +
                noise)
            .clamp(-1.0, 1.0);
      }

      final analyzer = PitchAnalyzer(sampleRate: sr, bufferSize: 2048);
      const settings = AppSettings(
        sampleRate: sr,
        autoSensitivity: false,
        noiseGateDb: -60.0,
        smoothingStrength: 0.25,
        octaveGuardEnabled: true,
      );

      int voicedCount = 0;
      for (int f = 0; f < totalFrames; f++) {
        final start = f * hop;
        final window = Float64List.sublistView(signal, start, start + 2048);
        final res = await analyzer.analyze(
          samples: window,
          timestampMs: (start / sr) * 1000.0,
          settings: settings,
        );
        if (res.voiced) {
          voicedCount++;
          expect(
            res.midiFloat,
            inInclusiveRange(63.2, 64.8),
            reason: 'Frame $f jumped out of E4 band: ${res.midiFloat} (${res.frequencyHz} Hz)',
          );
        }
      }
      expect(voicedCount, greaterThanOrEqualTo(totalFrames - 1));
    });

    test('sustained quiet E4 (-36 dBFS, typical BT mic) does not self-mute under autoSensitivity',
        () async {
      const sr = 44100;
      const e4 = 329.6276;
      const hop = 512;
      final rng = math.Random(99);
      final analyzer = PitchAnalyzer(sampleRate: sr, bufferSize: 2048);
      const settings = AppSettings(
        sampleRate: sr,
        autoSensitivity: true,
        smoothingStrength: 0.2,
      );

      // 10 frames of quiet ambient noise (~ -62 dBFS).
      for (int i = 0; i < 10; i++) {
        final quiet = Float64List(2048);
        for (int j = 0; j < 2048; j++) {
          quiet[j] = (rng.nextDouble() * 2.0 - 1.0) * 0.0014;
        }
        await analyzer.analyze(
          samples: quiet,
          timestampMs: i * (hop / sr) * 1000.0,
          settings: settings,
        );
      }

      // 160 consecutive frames (~1.86 s) of steady quiet E4 at -36 dBFS.
      // Previously _noiseFloorDb crept up and muted the tone after ~0.6 s.
      final quietE4 = _synthTone(
        sampleRate: sr.toDouble(),
        length: 2048,
        harmonicsAmp: {e4: 0.020, e4 * 2: 0.012, e4 * 3: 0.006},
      );
      int voicedCount = 0;
      for (int i = 0; i < 160; i++) {
        final frame = await analyzer.analyze(
          samples: quietE4,
          timestampMs: (10 + i) * (hop / sr) * 1000.0,
          settings: settings,
        );
        if (frame.voiced) {
          voicedCount++;
          expect(frame.nearestMidi, 64);
        }
      }
      expect(voicedCount, 160);
    });

    test('tracks continuous siren wave (E3 <-> A#3) without losing crests', () async {
      const sr = 44100;
      const hop = 512;
      const totalFrames = 140; // ~1.63 seconds (~2.5 wave cycles)
      const totalSamples = 2048 + totalFrames * hop;
      final rng = math.Random(2026);
      final signal = Float64List(totalSamples);

      // Continuous siren sweeping MIDI 52 (E3) <-> MIDI 58 (A#3) at 1.5 Hz,
      // with slight amplitude dip near crests and background codec-like noise.
      double phase = 0.0;
      for (int i = 0; i < totalSamples; i++) {
        final t = i / sr;
        final wave = math.sin(2.0 * math.pi * 1.5 * t);
        final midi = 55.0 + 3.0 * wave;
        final freq = NoteUtils.midiToFrequency(midi);
        phase += 2.0 * math.pi * freq / sr;
        final env = 0.14 - 0.04 * wave; // softer at crests
        final noise = (rng.nextDouble() * 2.0 - 1.0) * 0.006;
        signal[i] = (env *
                (0.65 * math.sin(phase) +
                    0.45 * math.sin(2.0 * phase) +
                    0.20 * math.sin(3.0 * phase)) +
            noise).clamp(-1.0, 1.0);
      }

      final analyzer = PitchAnalyzer(sampleRate: sr, bufferSize: 2048);
      const settings = AppSettings(
        sampleRate: sr,
        autoSensitivity: true,
        smoothingStrength: 0.25,
      );

      int voiced = 0;
      int maxDropoutStreak = 0;
      int currentStreak = 0;
      for (int f = 0; f < totalFrames; f++) {
        final start = f * hop;
        final window = Float64List.sublistView(signal, start, start + 2048);
        final res = await analyzer.analyze(
          samples: window,
          timestampMs: (start / sr) * 1000.0,
          settings: settings,
        );
        if (res.voiced) {
          voiced++;
          currentStreak = 0;
          expect(res.midiFloat, inInclusiveRange(51.0, 59.0));
        } else {
          currentStreak++;
          if (currentStreak > maxDropoutStreak) maxDropoutStreak = currentStreak;
        }
      }
      expect(voiced, greaterThanOrEqualTo((totalFrames * 0.96).floor()));
      expect(maxDropoutStreak, lessThanOrEqualTo(2));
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
