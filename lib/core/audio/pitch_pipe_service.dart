import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';

import '../dsp/note_utils.dart';
import '../dsp/wav_codec.dart';

/// Synthesizes & plays reference tones for piano key taps and the Tuner's Pitch Pipe.
class PitchPipeService {
  PitchPipeService();

  final AudioPlayer _player = AudioPlayer();
  bool _initialized = false;
  final Map<String, String> _cache = {};

  Future<void> _ensureInit() async {
    if (_initialized) return;
    _initialized = true;
    await _player.setPlayerMode(PlayerMode.lowLatency);
    await _player.setAudioContext(
      AudioContext(
        android: const AudioContextAndroid(
          usageType: AndroidUsageType.media,
          contentType: AndroidContentType.music,
          audioFocus: AndroidAudioFocus.none,
        ),
      ),
    );
  }

  Future<void> playMidi(
    int midi, {
    double a4Frequency = 440.0,
    double durationSec = 0.75,
  }) async {
    final hz = NoteUtils.midiToFrequency(midi.toDouble(), a4Frequency: a4Frequency);
    await playFrequency(hz, durationSec: durationSec);
  }

  Future<void> playFrequency(
    double frequencyHz, {
    double durationSec = 0.75,
  }) async {
    if (frequencyHz < 30 || frequencyHz > 5000) return;
    try {
      await _ensureInit();
      final key = '${frequencyHz.toStringAsFixed(1)}_${durationSec.toStringAsFixed(2)}';
      var path = _cache[key];
      if (path == null || !await File(path).exists()) {
        final dir = await getTemporaryDirectory();
        final base = Directory('${dir.path}${Platform.pathSeparator}pitch_pipe');
        await base.create(recursive: true);
        path = '${base.path}${Platform.pathSeparator}tone_$key.wav';
        final wav = ReferenceToneSynth.generateToneWav(
          frequencyHz: frequencyHz,
          durationSec: durationSec,
        );
        await File(path).writeAsBytes(wav, flush: true);
        _cache[key] = path;
      }
      await _player.stop();
      await _player.play(DeviceFileSource(path));
    } catch (_) {}
  }

  void dispose() {
    unawaited(_player.dispose());
  }
}
