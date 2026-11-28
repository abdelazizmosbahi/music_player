class LyricLine {
  final Duration timestamp;
  final String text;

  const LyricLine({
    required this.timestamp,
    required this.text,
  });

  /// Returns the timestamp in total milliseconds.
  int get timestampMs => timestamp.inMilliseconds;

  /// Returns the formatted timestamp as "[mm:ss.xx]".
  String get formattedTimestamp {
    final mins = timestamp.inMinutes;
    final secs = timestamp.inSeconds.remainder(60);
    final cs = (timestamp.inMilliseconds.remainder(1000) ~/ 10);
    return '[${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}.${cs.toString().padLeft(2, '0')}]';
  }

  LyricLine copyWith({Duration? timestamp, String? text}) =>
      LyricLine(timestamp: timestamp ?? this.timestamp, text: text ?? this.text);

  @override
  String toString() => '$formattedTimestamp $text';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricLine &&
          runtimeType == other.runtimeType &&
          timestamp == other.timestamp &&
          text == other.text;

  @override
  int get hashCode => timestamp.hashCode ^ text.hashCode;
}
