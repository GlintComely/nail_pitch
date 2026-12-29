import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';
import 'package:flutter/foundation.dart';

import '../models/app_settings.dart';
import '../models/pitch_frame.dart';
import 'note_utils.dart';
import 'wav_codec.dart';

class _YinCandidate {
  const _YinCandidate({
    required this.tau,
    required this.cmndf,
    required this.freqHz,
  });

  final double tau;
  final double cmndf;
  final double freqHz;
}

/// FFT-accelerated multi-candidate YIN pitch analyzer tuned for singing voice.
///
/// Key improvements over naive first-dip YIN:
/// 1. DC mean removal before analysis.
/// 2. O(N log N) exact YIN difference function via `fftea` (zero circular
///    wrap-around for `tau < bufferSize / 2`).
/// 3. Search strictly constrained to `[minHz, maxHz]` so high-frequency hiss
///    never aborts detection of valid lower vocal pitches.
/// 4. Global-minimum-relative threshold + Hann-windowed odd-harmonic spectral
///    verification (`2*tau` and `3*tau`) to stop strong vocal formants (`2f0` /
///    `3f0`) from causing octave-up (`E4 -> E5`) errors without sticking on
///    genuine octave leaps.
/// 5. Continuity-aware tie-breaking and single-frame glitch suppression.
class PitchAnalyzer {
  PitchAnalyzer({
    required int sampleRate,
    this.bufferSize = 2048,
  })  : assert(bufferSize >= 256 && (bufferSize & (bufferSize - 1)) == 0),
        _sampleRate = sampleRate,
        _halfSize = bufferSize >> 1,
        _fft = FFT(bufferSize),
        _hannWindow = Window.hanning(bufferSize),
        _centered = Float64List(bufferSize),
        _filtered = Float64List(bufferSize),
        _prefixSq = Float64List(bufferSize + 1),
        _fftA = Float64x2List(bufferSize),
        _fftB = Float64x2List(bufferSize),
        _specBuf = Float64x2List(bufferSize),
        _cmndf = Float64List(bufferSize >> 1);

  final int bufferSize;
  final int _halfSize;
  int _sampleRate;

  final FFT _fft;
  final Float64List _hannWindow;
  final Float64List _centered;
  final Float64List _filtered;
  final Float64List _prefixSq;
  final Float64x2List _fftA;
  final Float64x2List _fftB;
  final Float64x2List _specBuf;
  final Float64List _cmndf;

  double _noiseFloorDb = -68.0;
  bool _noiseFloorInitialized = false;
  double? _smoothedMidi;
  double? _lastVoicedMidi;
  double _lastVoicedTimestampMs = -1e9;
  double? _pendingJumpMidi;
  int _pendingJumpCount = 0;

  void updateSampleRate(int sampleRate) {
    if (_sampleRate == sampleRate) return;
    _sampleRate = sampleRate;
    reset();
  }

  void reset() {
    _noiseFloorDb = -68.0;
    _noiseFloorInitialized = false;
    _smoothedMidi = null;
    _lastVoicedMidi = null;
    _lastVoicedTimestampMs = -1e9;
    _pendingJumpMidi = null;
    _pendingJumpCount = 0;
  }

  /// Computes the exact YIN difference function `d(tau)` for `0 <= tau < N/2`
  /// using FFT cross-correlation in O(N log N).
  @visibleForTesting
  Float64List computeDifference(Float64List x) {
    final n = bufferSize;
    final w = _halfSize;

    // Prefix sum of squares for O(1) sliding window energy E(tau).
    _prefixSq[0] = 0.0;
    for (int i = 0; i < n; i++) {
      final v = x[i];
      _prefixSq[i + 1] = _prefixSq[i] + v * v;
    }
    final energy0 = _prefixSq[w];

    // a[j] = x[j] for j < W else 0; b[j] = x[j] for j < N.
    // Since j + tau <= (W-1) + (W-1) = N-2 < N, circular correlation has zero wrap.
    for (int i = 0; i < w; i++) {
      _fftA[i] = Float64x2(x[i], 0.0);
      _fftB[i] = Float64x2(x[i], 0.0);
    }
    for (int i = w; i < n; i++) {
      _fftA[i] = Float64x2.zero();
      _fftB[i] = Float64x2(x[i], 0.0);
    }

    _fft.inPlaceFft(_fftA);
    _fft.inPlaceFft(_fftB);

    // Multiply conj(A) * B in-place into _fftA.
    for (int i = 0; i < n; i++) {
      final a = _fftA[i];
      final b = _fftB[i];
      // (a.x - i*a.y) * (b.x + i*b.y) = (a.x*b.x + a.y*b.y) + i*(a.x*b.y - a.y*b.x)
      _fftA[i] = Float64x2(
        a.x * b.x + a.y * b.y,
        a.x * b.y - a.y * b.x,
      );
    }

    final corr = _fft.realInverseFft(_fftA);
    final diff = Float64List(w);
    diff[0] = 0.0;
    for (int tau = 1; tau < w; tau++) {
      final energyTau = _prefixSq[tau + w] - _prefixSq[tau];
      final d = energy0 + energyTau - 2.0 * corr[tau];
      diff[tau] = d > 0.0 ? d : 0.0;
    }
    return diff;
  }

  Future<PitchFrame> analyze({
    required Float64List samples,
    required double timestampMs,
    required AppSettings settings,
  }) async {
    if (samples.length < bufferSize) {
      return PitchFrame.unvoiced(
        timestampMs: timestampMs,
        rmsDb: -120.0,
        effectiveGateDb: settings.noiseGateDb,
      );
    }

    // 1. Remove DC offset so mic bias never distorts YIN or RMS.
    double mean = 0.0;
    for (int i = 0; i < bufferSize; i++) {
      mean += samples[i];
    }
    mean /= bufferSize;
    for (int i = 0; i < bufferSize; i++) {
      _centered[i] = samples[i] - mean;
    }

    final rmsDb = PcmUtils.computeRmsDb(_centered);

    // Initialize floor conservatively on quiet startup frames, and drop quickly
    // whenever a quieter ambient frame arrives. Upward adaptation is deferred
    // until AFTER voicing check so soft sustained singing (e.g. -36 dBFS on
    // Bluetooth earbuds) never raises the noise floor and mutes itself.
    if (!_noiseFloorInitialized) {
      if (rmsDb < -45.0) {
        _noiseFloorDb = rmsDb.clamp(-78.0, -48.0);
        _noiseFloorInitialized = true;
      }
    } else if (rmsDb < _noiseFloorDb) {
      _noiseFloorDb = _noiseFloorDb * 0.85 + rmsDb * 0.15;
    }

    final effectiveGateDb = settings.autoSensitivity
        ? (_noiseFloorDb + 9.0).clamp(-68.0, -40.0)
        : settings.noiseGateDb;

    final inActivePhrase = _lastVoicedMidi != null &&
        timestampMs >= _lastVoicedTimestampMs &&
        (timestampMs - _lastVoicedTimestampMs) <= 140.0;
    // 3 dB Schmitt-trigger hysteresis prevents gentle dips in waves/sustained
    // notes from chopping out while keeping note onset strict.
    final activeGateDb = inActivePhrase ? effectiveGateDb - 3.0 : effectiveGateDb;

    if (rmsDb < activeGateDb) {
      // Unvoiced quiet frame: allow very slow upward drift only below -46 dBFS.
      if (rmsDb > _noiseFloorDb && rmsDb < -46.0) {
        _noiseFloorDb = _noiseFloorDb * 0.997 + rmsDb * 0.003;
      }
      _smoothedMidi = null;
      _pendingJumpMidi = null;
      _pendingJumpCount = 0;
      if (timestampMs - _lastVoicedTimestampMs > 450.0) {
        _lastVoicedMidi = null;
      }
      return PitchFrame.unvoiced(
        timestampMs: timestampMs,
        rmsDb: rmsDb,
        effectiveGateDb: effectiveGateDb,
      );
    }

    // 2. Band-limit high-frequency sibilance/inharmonic treble above the target
    // pitch range before YIN so breath/hiss cannot bias lag minima or create
    // consonant glitches, while keeping `_centered` unfiltered for harmonic FFT.
    final range = settings.detectionRange;
    final lpCutoff = math.min(_sampleRate * 0.42, range.maxHz * 1.15);
    _applyButterworthLowPass(_centered, _filtered, lpCutoff);

    // Exact YIN difference + CMNDF on the band-limited signal.
    final diff = computeDifference(_filtered);
    _cmndf[0] = 1.0;
    double runningSum = 0.0;
    for (int tau = 1; tau < _halfSize; tau++) {
      runningSum += diff[tau];
      _cmndf[tau] = runningSum > 1e-12 ? (diff[tau] * tau / runningSum) : 1.0;
    }

    // 3. Collect all valid local minima strictly inside [minHz, maxHz].
    // During an active voiced sweep/vibrato (e.g. siren wave or lossy BT audio),
    // relax the continuation CMNDF cap slightly for candidates near the ongoing
    // pitch so rapid glissandi do not drop frames at crests/troughs.
    final tauMin = math.max(2, (_sampleRate / range.maxHz).floor());
    final tauMax = math.min(_halfSize - 2, (_sampleRate / range.minHz).ceil());
    final onsetMaxCmndf = (1.0 - settings.minConfidence).clamp(0.05, 0.55);
    final continueMaxCmndf =
        inActivePhrase ? math.min(0.45, onsetMaxCmndf + 0.12) : onsetMaxCmndf;

    final candidates = <_YinCandidate>[];
    double globalMin = double.infinity;

    for (int tau = tauMin; tau <= tauMax; tau++) {
      final v = _cmndf[tau];
      if (v <= continueMaxCmndf && v <= _cmndf[tau - 1] && v < _cmndf[tau + 1]) {
        final refinedTau = _parabolicInterpolation(_cmndf, tau);
        final freq = _sampleRate / refinedTau;
        if (freq >= range.minHz && freq <= range.maxHz) {
          // Enforce strict onset threshold unless continuing near _lastVoicedMidi.
          if (v > onsetMaxCmndf) {
            if (!inActivePhrase) continue;
            final m = NoteUtils.frequencyToMidi(
              freq,
              a4Frequency: settings.a4Frequency,
              temperament: settings.temperament,
            );
            if ((m - _lastVoicedMidi!).abs() > 3.0) continue;
          }
          candidates.add(_YinCandidate(tau: refinedTau, cmndf: v, freqHz: freq));
          if (v < globalMin) globalMin = v;
        }
      }
    }

    if (candidates.isEmpty) {
      if (rmsDb > _noiseFloorDb && rmsDb < -46.0) {
        _noiseFloorDb = _noiseFloorDb * 0.997 + rmsDb * 0.003;
      }
      _pendingJumpMidi = null;
      _pendingJumpCount = 0;
      return PitchFrame.unvoiced(
        timestampMs: timestampMs,
        rmsDb: rmsDb,
        effectiveGateDb: effectiveGateDb,
      );
    }

    final maxCmndf = continueMaxCmndf;

    // 4. Primary selection: shortest tau (highest freq) whose dip is close to
    // the global minimum. This immediately rejects weak harmonic dips (e.g.
    // 2f0 at E5 dipping to 0.15 when true E4 dips to 0.015).
    final relCutoff =
        math.min(maxCmndf, math.max(globalMin + 0.045, globalMin * 1.85));
    var best = candidates.first;
    for (final c in candidates) {
      if (c.cmndf <= relCutoff) {
        best = c;
        break;
      }
    }

    final hasRecentVoice = _lastVoicedMidi != null &&
        timestampMs >= _lastVoicedTimestampMs &&
        (timestampMs - _lastVoicedTimestampMs) <= 380.0;

    // 5. Spectral subharmonic verification for extreme formant dominance
    // (where 2*f0 or 3*f0 is +12..+18 dB stronger than f0).
    Float64List? powerSpec;
    Float64List getPowerSpectrum() {
      if (powerSpec != null) return powerSpec!;
      for (int i = 0; i < bufferSize; i++) {
        _specBuf[i] = Float64x2(_centered[i] * _hannWindow[i], 0.0);
      }
      _fft.inPlaceFft(_specBuf);
      final bins = Float64List(_halfSize + 1);
      for (int i = 0; i <= _halfSize; i++) {
        final c = _specBuf[i];
        bins[i] = c.x * c.x + c.y * c.y;
      }
      powerSpec = bins;
      return bins;
    }

    for (int pass = 0; pass < 2; pass++) {
      final promoted = _checkSubharmonic(
        best: best,
        candidates: candidates,
        divisor: 2,
        getPowerSpectrum: getPowerSpectrum,
        settings: settings,
        hasRecentVoice: hasRecentVoice,
      );
      if (promoted != null) {
        best = promoted;
        continue;
      }
      final promoted3 = _checkSubharmonic(
        best: best,
        candidates: candidates,
        divisor: 3,
        getPowerSpectrum: getPowerSpectrum,
        settings: settings,
        hasRecentVoice: hasRecentVoice,
      );
      if (promoted3 != null) {
        best = promoted3;
        continue;
      }
      break;
    }

    // 6. Continuity guard: if an octave jump still occurs during an ongoing
    // phrase, check if the continuous-octave candidate is still strongly
    // supported; otherwise require 1 confirmation frame (~12 ms) to filter
    // isolated consonant glitches without stalling true octave leaps.
    var rawMidi = NoteUtils.frequencyToMidi(
      best.freqHz,
      a4Frequency: settings.a4Frequency,
      temperament: settings.temperament,
    );
    var chosenCmndf = best.cmndf;

    if (settings.octaveGuardEnabled && hasRecentVoice) {
      final prevMidi = _lastVoicedMidi!;
      final delta = rawMidi - prevMidi;
      final absDelta = delta.abs();

      // Check if an alternative candidate stays close to prevMidi and is
      // genuinely supported in the spectrum.
      if ((absDelta - 12.0).abs() < 1.8 || (absDelta - 24.0).abs() < 2.0) {
        final cont = _findCandidateNearMidi(
          candidates: candidates,
          targetMidi: prevMidi,
          toleranceSemitones: 2.5,
          settings: settings,
        );
        if (cont != null && cont.cmndf <= maxCmndf) {
          final spec = getPowerSpectrum();
          final bool contValid;
          if (cont.freqHz < best.freqHz) {
            // Candidate is an octave lower than `best`: verify odd harmonics.
            final stats = _octaveHarmonicDb(spec, cont.freqHz);
            contValid =
                stats.oddDb > -19.0 || stats.f0Vs2f0Db > -20.0;
          } else {
            // Candidate is an octave higher than `best`: ensure lower octave
            // isn't strongly supported by odd harmonics.
            final stats = _octaveHarmonicDb(spec, best.freqHz);
            contValid =
                stats.oddDb < -17.0 && stats.f0Vs2f0Db < -18.0;
          }
          if (contValid) {
            best = cont;
            rawMidi = NoteUtils.frequencyToMidi(
              best.freqHz,
              a4Frequency: settings.a4Frequency,
              temperament: settings.temperament,
            );
            chosenCmndf = best.cmndf;
          }
        }
      }

      // Single-frame outlier confirmation for sudden large jumps (> 7 semitones).
      final jumpAfterCont = (rawMidi - prevMidi).abs();
      if (jumpAfterCont > 7.0) {
        if (_pendingJumpMidi != null &&
            (rawMidi - _pendingJumpMidi!).abs() < 2.0) {
          _pendingJumpCount++;
        } else {
          _pendingJumpMidi = rawMidi;
          _pendingJumpCount = 1;
        }
        if (_pendingJumpCount < 2) {
          return PitchFrame.unvoiced(
            timestampMs: timestampMs,
            rmsDb: rmsDb,
            confidence: (1.0 - chosenCmndf).clamp(0.0, 1.0),
            effectiveGateDb: effectiveGateDb,
          );
        }
      }
    }

    _pendingJumpMidi = null;
    _pendingJumpCount = 0;
    _lastVoicedMidi = rawMidi;
    _lastVoicedTimestampMs = timestampMs;

    final alpha = (1.0 - settings.smoothingStrength).clamp(0.15, 1.0);
    if (_smoothedMidi == null || (rawMidi - _smoothedMidi!).abs() > 2.5) {
      _smoothedMidi = rawMidi;
    } else {
      _smoothedMidi = _smoothedMidi! + alpha * (rawMidi - _smoothedMidi!);
    }

    final midiFloat = _smoothedMidi!;
    final smoothedHz = NoteUtils.midiToFrequency(
      midiFloat,
      a4Frequency: settings.a4Frequency,
      temperament: settings.temperament,
    );
    final nearestMidi = midiFloat.round();
    final cents = (midiFloat - nearestMidi) * 100.0;
    final conf = (1.0 - chosenCmndf).clamp(0.0, 1.0);

    return PitchFrame(
      timestampMs: timestampMs,
      frequencyHz: smoothedHz,
      midiFloat: midiFloat,
      nearestMidi: nearestMidi,
      cents: cents.clamp(-50.0, 50.0),
      confidence: conf,
      rmsDb: rmsDb,
      voiced: true,
      effectiveGateDb: effectiveGateDb,
    );
  }

  _YinCandidate? _checkSubharmonic({
    required _YinCandidate best,
    required List<_YinCandidate> candidates,
    required int divisor,
    required Float64List Function() getPowerSpectrum,
    required AppSettings settings,
    required bool hasRecentVoice,
  }) {
    final targetTau = best.tau * divisor;
    _YinCandidate? sub;
    double bestLagErr = double.infinity;
    for (final c in candidates) {
      final err = (c.tau - targetTau).abs() / targetTau;
      if (err < 0.06 && err < bestLagErr) {
        bestLagErr = err;
        sub = c;
      }
    }
    if (sub == null) return null;
    // Lower octave must be nearly as periodic as (or more periodic than) `best`.
    if (sub.cmndf > best.cmndf + 0.025) return null;

    final spec = getPowerSpectrum();
    if (divisor == 2) {
      final stats = _octaveHarmonicDb(spec, sub.freqHz);
      final clearlyDeeper = sub.cmndf < best.cmndf - 0.008;

      if (clearlyDeeper && (stats.oddDb > -19.0 || stats.f0Vs2f0Db > -21.0)) {
        return sub;
      }
      if (stats.oddDb > -13.0 || stats.f0Vs2f0Db > -15.0) {
        return sub;
      }
      // Gray zone: use ongoing melody continuity as tie-breaker.
      if (settings.octaveGuardEnabled &&
          hasRecentVoice &&
          (stats.oddDb > -20.0 || stats.f0Vs2f0Db > -21.0)) {
        final subMidi = NoteUtils.frequencyToMidi(
          sub.freqHz,
          a4Frequency: settings.a4Frequency,
          temperament: settings.temperament,
        );
        final bestMidi = NoteUtils.frequencyToMidi(
          best.freqHz,
          a4Frequency: settings.a4Frequency,
          temperament: settings.temperament,
        );
        if ((subMidi - _lastVoicedMidi!).abs() + 2.0 <
            (bestMidi - _lastVoicedMidi!).abs()) {
          return sub;
        }
      }
      return null;
    }

    // divisor == 3 (e.g. 3*f0 resonance dominating f0).
    final binWidth = _sampleRate / bufferSize;
    final p1 = _harmonicPower(spec, sub.freqHz, binWidth);
    final p2 = _harmonicPower(spec, sub.freqHz * 2.0, binWidth);
    final p3 = _harmonicPower(spec, sub.freqHz * 3.0, binWidth);
    final non3Db = 10.0 * (math.log((p1 + p2 + 1e-18) / (p3 + 1e-18)) / math.ln10);
    if ((sub.cmndf < best.cmndf - 0.01 && non3Db > -18.0) || non3Db > -11.0) {
      return sub;
    }
    return null;
  }

  /// Computes odd-vs-even harmonic energy ratio (dB) and fundamental-vs-2nd
  /// harmonic ratio (dB) for candidate fundamental `fLow`.
  ({double oddDb, double f0Vs2f0Db}) _octaveHarmonicDb(
    Float64List powerSpec,
    double fLow,
  ) {
    final binWidth = _sampleRate / bufferSize;
    final nyquist = _sampleRate * 0.5;
    final p1 = _harmonicPower(powerSpec, fLow, binWidth);
    final p2 = _harmonicPower(powerSpec, fLow * 2.0, binWidth);
    final p3 = fLow * 3.0 < nyquist
        ? _harmonicPower(powerSpec, fLow * 3.0, binWidth)
        : 0.0;
    final p4 = fLow * 4.0 < nyquist
        ? _harmonicPower(powerSpec, fLow * 4.0, binWidth)
        : 0.0;
    final p5 = fLow * 5.0 < nyquist
        ? _harmonicPower(powerSpec, fLow * 5.0, binWidth)
        : 0.0;
    final p6 = fLow * 6.0 < nyquist
        ? _harmonicPower(powerSpec, fLow * 6.0, binWidth)
        : 0.0;

    final eOdd = p1 + p3 + p5;
    final eEven = p2 + p4 + p6;
    final oddDb =
        10.0 * (math.log((eOdd + 1e-18) / (eEven + 1e-18)) / math.ln10);
    final f0Vs2f0Db =
        10.0 * (math.log((p1 + 1e-18) / (p2 + 1e-18)) / math.ln10);
    return (oddDb: oddDb, f0Vs2f0Db: f0Vs2f0Db);
  }

  /// Sums the 2 nearest FFT bins straddling `freqHz` (captures the Hann main
  /// lobe cleanly while keeping narrow 1-bin isolation even down to C2 = 65 Hz).
  double _harmonicPower(Float64List powerSpec, double freqHz, double binWidth) {
    final exactBin = freqHz / binWidth;
    final lo = exactBin.floor();
    final hi = exactBin.ceil();
    if (lo < 1 || hi >= powerSpec.length) return 0.0;
    if (lo == hi) return powerSpec[lo];
    return powerSpec[lo] + powerSpec[hi];
  }

  _YinCandidate? _findCandidateNearMidi({
    required List<_YinCandidate> candidates,
    required double targetMidi,
    required double toleranceSemitones,
    required AppSettings settings,
  }) {
    _YinCandidate? best;
    double bestDist = toleranceSemitones;
    for (final c in candidates) {
      final m = NoteUtils.frequencyToMidi(
        c.freqHz,
        a4Frequency: settings.a4Frequency,
        temperament: settings.temperament,
      );
      final d = (m - targetMidi).abs();
      if (d <= bestDist) {
        bestDist = d;
        best = c;
      }
    }
    return best;
  }

  /// 4th-order Butterworth low-pass filter (two cascaded 2nd-order sections)
  /// to suppress out-of-band treble/sibilance before YIN lag estimation.
  void _applyButterworthLowPass(
    Float64List input,
    Float64List output,
    double cutoffHz,
  ) {
    final k = math.tan(math.pi * cutoffHz / _sampleRate);
    final k2 = k * k;
    // Standard 4th-order Butterworth Q factors: 0.54119610 and 1.30656296.
    _biquadLowPass(input, output, k, k2, 0.54119610);
    _biquadLowPass(output, output, k, k2, 1.30656296);
  }

  void _biquadLowPass(
    Float64List src,
    Float64List dst,
    double k,
    double k2,
    double q,
  ) {
    final norm = 1.0 / (1.0 + k / q + k2);
    final b0 = k2 * norm;
    final b1 = 2.0 * b0;
    final b2 = b0;
    final a1 = 2.0 * (k2 - 1.0) * norm;
    final a2 = (1.0 - k / q + k2) * norm;

    final init = src[0];
    double x1 = init, x2 = init, y1 = init, y2 = init;
    for (int i = 0; i < bufferSize; i++) {
      final x0 = src[i];
      final y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      dst[i] = y0;
      x2 = x1;
      x1 = x0;
      y2 = y1;
      y1 = y0;
    }
  }

  double _parabolicInterpolation(Float64List buf, int tau) {
    if (tau <= 1 || tau >= buf.length - 1) return tau.toDouble();
    final s0 = buf[tau - 1];
    final s1 = buf[tau];
    final s2 = buf[tau + 1];
    final denom = 2.0 * s1 - s2 - s0;
    if (denom.abs() < 1e-12) return tau.toDouble();
    final delta = ((s2 - s0) / (2.0 * denom)).clamp(-0.5, 0.5);
    return tau + delta;
  }
}
