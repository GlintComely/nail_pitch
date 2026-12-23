/// Metadata for a saved pitch recording session (WAV + pitch frames JSON).
class PitchSession {
  const PitchSession({
    required this.id,
    required this.name,
    required this.createdAtMs,
    required this.durationMs,
    required this.sampleRate,
    required this.audioPath,
    required this.framesPath,
    required this.frameCount,
  });

  final String id;
  final String name;
  final int createdAtMs;
  final double durationMs;
  final int sampleRate;
  final String audioPath;
  final String framesPath;
  final int frameCount;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAtMs': createdAtMs,
        'durationMs': durationMs,
        'sampleRate': sampleRate,
        'audioPath': audioPath,
        'framesPath': framesPath,
        'frameCount': frameCount,
      };

  factory PitchSession.fromJson(Map<String, dynamic> json) {
    return PitchSession(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '未命名录音',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      durationMs: (json['durationMs'] as num?)?.toDouble() ?? 0.0,
      sampleRate: (json['sampleRate'] as num?)?.toInt() ?? 44100,
      audioPath: json['audioPath'] as String? ?? '',
      framesPath: json['framesPath'] as String? ?? '',
      frameCount: (json['frameCount'] as num?)?.toInt() ?? 0,
    );
  }
}
