import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/app_settings.dart';
import '../models/pitch_frame.dart';
import '../models/spectrum_frame.dart';
import 'pitch_analyzer.dart';
import 'spectrum_analyzer.dart';
import 'wav_codec.dart';

class DspOutput {
  const DspOutput({
    required this.pitch,
    required this.epoch,
    this.spectrum,
  });

  final PitchFrame pitch;
  final int epoch;
  final SpectrumFrame? spectrum;
}

class _DspInitArgs {
  const _DspInitArgs({
    required this.replyPort,
    required this.settings,
  });

  final SendPort replyPort;
  final AppSettings settings;
}

class _PcmMessage {
  const _PcmMessage({
    required this.bytes,
    required this.timestampMs,
    required this.computeSpectrum,
  });

  final TransferableTypedData bytes;
  final double timestampMs;
  final bool computeSpectrum;
}

class _ResetPeakMessage {
  const _ResetPeakMessage();
}

class _ResetStateMessage {
  const _ResetStateMessage(this.epoch);
  final int epoch;
}

class _LockF0Message {
  const _LockF0Message(this.hz);
  final double? hz;
}

class _StopMessage {
  const _StopMessage();
}

/// Hosts pitch & FFT spectrum analysis on a dedicated background Isolate so the
/// UI stays smooth at 60/120fps during live capture.
class DspIsolateClient {
  DspIsolateClient();

  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _receivePort;
  final _outputController = StreamController<DspOutput>.broadcast();

  Stream<DspOutput> get stream => _outputController.stream;
  bool get isRunning => _workerPort != null;

  Future<void> start(AppSettings settings) async {
    if (_isolate != null) return;
    final receivePort = ReceivePort();
    _receivePort = receivePort;

    final readyCompleter = Completer<SendPort>();
    receivePort.listen((message) {
      if (message is SendPort) {
        if (!readyCompleter.isCompleted) readyCompleter.complete(message);
      } else if (message is DspOutput) {
        _outputController.add(message);
      }
    });

    _isolate = await Isolate.spawn(
      _dspWorkerMain,
      _DspInitArgs(replyPort: receivePort.sendPort, settings: settings),
      debugName: 'nail_pitch_dsp',
    );
    _workerPort = await readyCompleter.future;
  }

  void pushPcm({
    required Uint8List bytes,
    required double timestampMs,
    required bool computeSpectrum,
  }) {
    final port = _workerPort;
    if (port == null || bytes.isEmpty) return;
    port.send(
      _PcmMessage(
        bytes: TransferableTypedData.fromList([bytes]),
        timestampMs: timestampMs,
        computeSpectrum: computeSpectrum,
      ),
    );
  }

  void updateSettings(AppSettings settings) {
    _workerPort?.send(settings);
  }

  void setLockedFundamentalHz(double? hz) {
    _workerPort?.send(_LockF0Message(hz));
  }

  void resetPeakHold() {
    _workerPort?.send(const _ResetPeakMessage());
  }

  void resetState(int epoch) {
    _workerPort?.send(_ResetStateMessage(epoch));
  }

  Future<void> dispose() async {
    _workerPort?.send(const _StopMessage());
    _workerPort = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _receivePort?.close();
    _receivePort = null;
    await _outputController.close();
  }
}

class _RingBuffer {
  _RingBuffer(this.capacity) : _buf = Float64List(capacity);

  final int capacity;
  final Float64List _buf;
  int _writePos = 0;
  int _filled = 0;

  void writeSlice(Float64List samples, int start, int end) {
    for (int i = start; i < end; i++) {
      _buf[_writePos] = samples[i];
      _writePos = (_writePos + 1) % capacity;
      if (_filled < capacity) _filled++;
    }
  }

  void clear() {
    _writePos = 0;
    _filled = 0;
    _buf.fillRange(0, capacity, 0.0);
  }

  /// Copies the latest [count] samples into a contiguous Float64List.
  Float64List readLatest(int count) {
    final out = Float64List(count);
    final available = math.min(count, _filled);
    final startOffset = count - available;
    var readIdx = (_writePos - available) % capacity;
    if (readIdx < 0) readIdx += capacity;
    for (int i = 0; i < available; i++) {
      out[startOffset + i] = _buf[readIdx];
      readIdx++;
      if (readIdx == capacity) readIdx = 0;
    }
    return out;
  }

  int get length => _filled;
}

Future<void> _dspWorkerMain(_DspInitArgs init) async {
  final commandPort = ReceivePort();
  init.replyPort.send(commandPort.sendPort);

  var settings = init.settings;
  double? lockedF0Hz;
  int epoch = 0;
  final pitchAnalyzer = PitchAnalyzer(sampleRate: settings.sampleRate, bufferSize: 2048);
  final spectrumAnalyzer = SpectrumAnalyzer(
    sampleRate: settings.sampleRate,
    fftSize: settings.fftSize,
    windowType: settings.fftWindow,
  );

  final ring = _RingBuffer(8192);
  int samplesSincePitch = 0;
  int samplesSinceSpectrum = 0;
  const int pitchHop = 512;
  const int spectrumHop = 1024;
  bool busy = false;

  await for (final message in commandPort) {
    if (message is _StopMessage) {
      commandPort.close();
      break;
    } else if (message is AppSettings) {
      final srChanged = message.sampleRate != settings.sampleRate;
      settings = message;
      pitchAnalyzer.updateSampleRate(settings.sampleRate);
      spectrumAnalyzer.configure(
        sampleRate: settings.sampleRate,
        fftSize: settings.fftSize,
        windowType: settings.fftWindow,
      );
      if (srChanged) ring.clear();
    } else if (message is _ResetPeakMessage) {
      spectrumAnalyzer.resetPeakHold();
    } else if (message is _ResetStateMessage) {
      epoch = message.epoch;
      ring.clear();
      pitchAnalyzer.reset();
      spectrumAnalyzer.resetPeakHold();
      samplesSincePitch = 0;
      samplesSinceSpectrum = 0;
      busy = false;
    } else if (message is _LockF0Message) {
      lockedF0Hz = message.hz;
    } else if (message is _PcmMessage) {
      final bytes = message.bytes.materialize().asUint8List();
      final samples = PcmUtils.pcm16BytesToFloat64(bytes);
      if (samples.isEmpty) continue;

      final sr = settings.sampleRate.toDouble();
      final chunkStartMs = message.timestampMs - (samples.length / sr) * 1000.0;

      // Cap work per chunk to 8 hops (~93 ms) so bursts never create lag,
      // while stepping in exact 512-sample (~11.6 ms) hops for smooth curves
      // even when Android/Bluetooth delivers large PCM buffers.
      const int maxHopSamples = pitchHop * 8;
      int offset = 0;
      if (samples.length > maxHopSamples) {
        final skip = samples.length - maxHopSamples;
        ring.writeSlice(samples, 0, skip);
        samplesSinceSpectrum += skip;
        offset = skip;
      }

      if (busy) {
        ring.writeSlice(samples, offset, samples.length);
        samplesSincePitch += samples.length - offset;
        samplesSinceSpectrum += samples.length - offset;
        continue;
      }

      busy = true;
      try {
        int spectraThisChunk = 0;
        while (offset < samples.length) {
          final needed = math.max(1, pitchHop - samplesSincePitch);
          final take = math.min(needed, samples.length - offset);
          ring.writeSlice(samples, offset, offset + take);
          offset += take;
          samplesSincePitch += take;
          samplesSinceSpectrum += take;

          if (samplesSincePitch < pitchHop || ring.length < 2048) continue;
          samplesSincePitch = 0;

          final stepTsMs = chunkStartMs + (offset / sr) * 1000.0;
          final pitchWindow = ring.readLatest(2048);
          final pitchFrame = await pitchAnalyzer.analyze(
            samples: pitchWindow,
            timestampMs: stepTsMs,
            settings: settings,
          );

          SpectrumFrame? specFrame;
          if (message.computeSpectrum &&
              samplesSinceSpectrum >= spectrumHop &&
              spectraThisChunk < 2) {
            samplesSinceSpectrum = 0;
            spectraThisChunk++;
            final specWindow = ring.readLatest(settings.fftSize);
            final f0ForHarmonics =
                lockedF0Hz ?? (pitchFrame.voiced ? pitchFrame.frequencyHz : 0.0);
            specFrame = spectrumAnalyzer.analyze(
              samples: specWindow,
              timestampMs: stepTsMs,
              fundamentalHz: f0ForHarmonics,
              harmonicCount: settings.harmonicCount,
            );
          }

          init.replyPort.send(
            DspOutput(pitch: pitchFrame, epoch: epoch, spectrum: specFrame),
          );
        }
      } catch (_) {
        // Keep worker alive across any unexpected frame error.
      } finally {
        busy = false;
      }
    }
  }
}
