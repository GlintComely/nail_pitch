import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// PCM16 helpers, WAV encoding, streaming WAV writer, and procedural synths.
class PcmUtils {
  PcmUtils._();

  /// Decodes little-endian signed PCM16 bytes into normalized [-1.0, 1.0] floats.
  static Float64List pcm16BytesToFloat64(Uint8List bytes) {
    final sampleCount = bytes.length ~/ 2;
    final out = Float64List(sampleCount);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < sampleCount; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }

  /// Computes RMS level in dBFS (clamped at [-120, 0]).
  static double computeRmsDb(Float64List samples) {
    if (samples.isEmpty) return -120.0;
    double sumSq = 0.0;
    for (int i = 0; i < samples.length; i++) {
      final s = samples[i];
      sumSq += s * s;
    }
    final rms = math.sqrt(sumSq / samples.length);
    if (rms <= 1e-6) return -120.0;
    return (20.0 * (math.log(rms) / math.ln10)).clamp(-120.0, 0.0);
  }

  /// Encodes mono PCM16 samples into a complete RIFF/WAVE byte array.
  static Uint8List encodeWavMono16(Int16List samples, int sampleRate) {
    final dataLength = samples.length * 2;
    final totalLength = 44 + dataLength;
    final out = Uint8List(totalLength);
    final bd = ByteData.sublistView(out);

    _writeHeader(bd, sampleRate: sampleRate, numChannels: 1, dataLength: dataLength);

    var offset = 44;
    for (int i = 0; i < samples.length; i++, offset += 2) {
      bd.setInt16(offset, samples[i], Endian.little);
    }
    return out;
  }

  static void _writeHeader(
    ByteData bd, {
    required int sampleRate,
    required int numChannels,
    required int dataLength,
  }) {
    final byteRate = sampleRate * numChannels * 2;
    final blockAlign = numChannels * 2;

    // "RIFF"
    bd.setUint8(0, 0x52);
    bd.setUint8(1, 0x49);
    bd.setUint8(2, 0x46);
    bd.setUint8(3, 0x46);
    bd.setUint32(4, 36 + dataLength, Endian.little);
    // "WAVE"
    bd.setUint8(8, 0x57);
    bd.setUint8(9, 0x41);
    bd.setUint8(10, 0x56);
    bd.setUint8(11, 0x45);
    // "fmt "
    bd.setUint8(12, 0x66);
    bd.setUint8(13, 0x6D);
    bd.setUint8(14, 0x74);
    bd.setUint8(15, 0x20);
    bd.setUint32(16, 16, Endian.little); // PCM subchunk size
    bd.setUint16(20, 1, Endian.little); // AudioFormat = PCM
    bd.setUint16(22, numChannels, Endian.little);
    bd.setUint32(24, sampleRate, Endian.little);
    bd.setUint32(28, byteRate, Endian.little);
    bd.setUint16(32, blockAlign, Endian.little);
    bd.setUint16(34, 16, Endian.little); // BitsPerSample
    // "data"
    bd.setUint8(36, 0x64);
    bd.setUint8(37, 0x61);
    bd.setUint8(38, 0x74);
    bd.setUint8(39, 0x61);
    bd.setUint32(40, dataLength, Endian.little);
  }
}

/// Streams raw mono PCM16 chunks directly to disk with serialized writes and
/// patches the WAV header cleanly on close.
class StreamingWavWriter {
  StreamingWavWriter({
    required this.path,
    required this.sampleRate,
    this.numChannels = 1,
  });

  final String path;
  final int sampleRate;
  final int numChannels;

  RandomAccessFile? _raf;
  int _dataBytes = 0;
  bool _closing = false;
  Future<void> _writeQueue = Future<void>.value();

  int get dataBytes => _dataBytes;
  double get durationMs =>
      sampleRate <= 0 ? 0.0 : (_dataBytes / (2 * numChannels * sampleRate)) * 1000.0;

  Future<void> open() async {
    final file = File(path);
    await file.parent.create(recursive: true);
    _raf = await file.open(mode: FileMode.write);
    _dataBytes = 0;
    _closing = false;
    _writeQueue = Future<void>.value();
    final header = Uint8List(44);
    PcmUtils._writeHeader(
      ByteData.sublistView(header),
      sampleRate: sampleRate,
      numChannels: numChannels,
      dataLength: 0,
    );
    await _raf!.writeFrom(header);
  }

  /// Queues a PCM chunk strictly after any in-flight write so RandomAccessFile
  /// never throws "An async operation is currently pending".
  void enqueueChunk(Uint8List pcmBytes) {
    if (_closing || _raf == null || pcmBytes.isEmpty) return;
    final aligned = pcmBytes.length & ~1;
    if (aligned <= 0) return;
    final copy = Uint8List.fromList(pcmBytes.sublist(0, aligned));
    _dataBytes += aligned;
    _writeQueue = _writeQueue.then((_) async {
      final raf = _raf;
      if (raf == null) return;
      try {
        await raf.writeFrom(copy);
      } catch (_) {}
    });
  }

  Future<void> close() async {
    if (_closing) return;
    _closing = true;
    await _writeQueue;
    final raf = _raf;
    if (raf == null) return;
    _raf = null;
    try {
      await raf.setPosition(0);
      final header = Uint8List(44);
      PcmUtils._writeHeader(
        ByteData.sublistView(header),
        sampleRate: sampleRate,
        numChannels: numChannels,
        dataLength: _dataBytes,
      );
      await raf.writeFrom(header);
      await raf.flush();
    } finally {
      await raf.close();
    }
  }
}

enum MetronomeTimbre {
  woodblock,
  click,
  beep,
}

extension MetronomeTimbreX on MetronomeTimbre {
  String get displayName => switch (this) {
        MetronomeTimbre.woodblock => '木鱼',
        MetronomeTimbre.click => '机械节拍',
        MetronomeTimbre.beep => '电子滴声',
      };
}

enum MetronomeBeatRole {
  accent,
  normal,
  subdivision,
}

/// Synthesizes crisp metronome click WAVs without requiring external audio assets.
class MetronomeSynth {
  MetronomeSynth._();

  static Uint8List generateClickWav({
    required MetronomeTimbre timbre,
    required MetronomeBeatRole role,
    int sampleRate = 44100,
  }) {
    final durationSec = switch (role) {
      MetronomeBeatRole.accent => 0.085,
      MetronomeBeatRole.normal => 0.070,
      MetronomeBeatRole.subdivision => 0.050,
    };
    final count = (sampleRate * durationSec).round();
    final samples = Int16List(count);

    final gain = switch (role) {
      MetronomeBeatRole.accent => 0.92,
      MetronomeBeatRole.normal => 0.65,
      MetronomeBeatRole.subdivision => 0.36,
    };

    final math.Random rng = math.Random(42);
    for (int i = 0; i < count; i++) {
      final t = i / sampleRate;
      final attack = (t / 0.0018).clamp(0.0, 1.0);
      double v = 0.0;

      switch (timbre) {
        case MetronomeTimbre.woodblock:
          final f1 = switch (role) {
            MetronomeBeatRole.accent => 1180.0,
            MetronomeBeatRole.normal => 840.0,
            MetronomeBeatRole.subdivision => 1420.0,
          };
          final f2 = f1 * 1.54;
          final env = attack * math.exp(-t * 58.0);
          v = (0.72 * math.sin(2 * math.pi * f1 * t) +
                  0.28 * math.sin(2 * math.pi * f2 * t)) *
              env;
        case MetronomeTimbre.click:
          final freq = switch (role) {
            MetronomeBeatRole.accent => 2600.0,
            MetronomeBeatRole.normal => 1950.0,
            MetronomeBeatRole.subdivision => 3100.0,
          };
          final noiseEnv = math.exp(-t * 280.0);
          final bodyEnv = attack * math.exp(-t * 110.0);
          final noise = (rng.nextDouble() * 2.0 - 1.0) * noiseEnv * 0.45;
          final body = math.sin(2 * math.pi * freq * t) * bodyEnv * 0.7;
          v = body + noise;
        case MetronomeTimbre.beep:
          final freq = switch (role) {
            MetronomeBeatRole.accent => 1760.0,
            MetronomeBeatRole.normal => 1174.66,
            MetronomeBeatRole.subdivision => 880.0,
          };
          final env = attack * math.exp(-t * 42.0);
          v = (0.85 * math.sin(2 * math.pi * freq * t) +
                  0.15 * math.sin(4 * math.pi * freq * t)) *
              env;
      }

      samples[i] = (v * gain * 32767.0).round().clamp(-32768, 32767);
    }

    return PcmUtils.encodeWavMono16(samples, sampleRate);
  }
}

/// Synthesizes a smooth, pleasant reference tone for piano-key preview and Pitch Pipe.
class ReferenceToneSynth {
  ReferenceToneSynth._();

  static Uint8List generateToneWav({
    required double frequencyHz,
    double durationSec = 0.85,
    int sampleRate = 44100,
  }) {
    final count = (sampleRate * durationSec).round();
    final samples = Int16List(count);
    for (int i = 0; i < count; i++) {
      final t = i / sampleRate;
      final fadeIn = (t / 0.015).clamp(0.0, 1.0);
      final fadeOut = ((durationSec - t) / 0.18).clamp(0.0, 1.0);
      final env = fadeIn * fadeOut * math.exp(-t * 1.1);
      final wave = 0.72 * math.sin(2 * math.pi * frequencyHz * t) +
          0.20 * math.sin(4 * math.pi * frequencyHz * t) +
          0.08 * math.sin(6 * math.pi * frequencyHz * t);
      samples[i] = (wave * env * 0.55 * 32767.0).round().clamp(-32768, 32767);
    }
    return PcmUtils.encodeWavMono16(samples, sampleRate);
  }
}
