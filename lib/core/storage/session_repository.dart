import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/pitch_frame.dart';
import '../models/pitch_session.dart';

/// Persists recorded WAV + JSON pitch-frame sessions in the app documents folder.
class SessionRepository extends ChangeNotifier {
  SessionRepository();

  static const _indexFileName = 'sessions_index.json';
  Directory? _recordingsDir;
  List<PitchSession> _sessions = const [];

  List<PitchSession> get sessions => _sessions;

  Future<Directory> ensureRecordingsDir() async {
    if (_recordingsDir != null) return _recordingsDir!;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}recordings');
    await dir.create(recursive: true);
    _recordingsDir = dir;
    return dir;
  }

  Future<void> load() async {
    try {
      final dir = await ensureRecordingsDir();
      final indexFile = File('${dir.path}${Platform.pathSeparator}$_indexFileName');
      if (!await indexFile.exists()) {
        _sessions = const [];
        notifyListeners();
        return;
      }
      final raw = await indexFile.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _sessions = decoded
            .whereType<Map<String, dynamic>>()
            .map(PitchSession.fromJson)
            .where((s) => s.id.isNotEmpty)
            .toList()
          ..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
      }
      notifyListeners();
    } catch (_) {
      _sessions = const [];
    }
  }

  Future<String> createAudioPath(String id) async {
    final dir = await ensureRecordingsDir();
    return '${dir.path}${Platform.pathSeparator}$id.wav';
  }

  Future<String> createFramesPath(String id) async {
    final dir = await ensureRecordingsDir();
    return '${dir.path}${Platform.pathSeparator}$id.json';
  }

  Future<PitchSession> saveSession({
    required String id,
    required String name,
    required int sampleRate,
    required double durationMs,
    required String audioPath,
    required List<PitchFrame> frames,
  }) async {
    final framesPath = await createFramesPath(id);
    final payload = jsonEncode(frames.map((f) => f.toJson()).toList());
    await File(framesPath).writeAsString(payload);

    final session = PitchSession(
      id: id,
      name: name,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      durationMs: durationMs,
      sampleRate: sampleRate,
      audioPath: audioPath,
      framesPath: framesPath,
      frameCount: frames.length,
    );

    _sessions = [session, ..._sessions];
    await _persistIndex();
    notifyListeners();
    return session;
  }

  Future<List<PitchFrame>> loadFrames(PitchSession session) async {
    final file = File(session.framesPath);
    if (!await file.exists()) return const [];
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(PitchFrame.fromJson)
          .toList()
        ..sort((a, b) => a.timestampMs.compareTo(b.timestampMs));
    } catch (_) {
      return const [];
    }
  }

  Future<void> deleteSession(PitchSession session) async {
    _sessions = _sessions.where((s) => s.id != session.id).toList();
    try {
      final audio = File(session.audioPath);
      if (await audio.exists()) await audio.delete();
      final frames = File(session.framesPath);
      if (await frames.exists()) await frames.delete();
    } catch (_) {}
    await _persistIndex();
    notifyListeners();
  }

  Future<void> _persistIndex() async {
    final dir = await ensureRecordingsDir();
    final indexFile = File('${dir.path}${Platform.pathSeparator}$_indexFileName');
    final raw = jsonEncode(_sessions.map((s) => s.toJson()).toList());
    await indexFile.writeAsString(raw);
  }
}
