import 'dart:io';
import '../models/lyric_line.dart';

class LrcParser {
  static final _timestampRegex = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  static final _wordTimestampRegex = RegExp(r'<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>');
  static final _metaRegex =
      RegExp(r'^\[(ar|ti|al|au|by|length|offset|re|ve|tool|#):(.*)\]$', caseSensitive: false);

  /// Parses a .lrc file. Returns an empty list if it can't be read.
  static Future<List<LyricLine>> parseFile(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return [];
      return parseLrc(await file.readAsString());
    } catch (_) {
      return [];
    }
  }

  /// True if most non-empty lines start with an LRC timestamp.
  static bool looksLikeLrc(String text) {
    final lines = text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    if (lines.isEmpty) return false;
    final timed = lines.where((l) => _timestampRegex.hasMatch(l)).length;
    return timed / lines.length > 0.5;
  }

  /// Parses LRC content. Supports multiple timestamps per line,
  /// `[offset:]`, and strips enhanced-LRC word timestamps (`<mm:ss.xx>`).
  static List<LyricLine> parseLrc(String content) {
    final lyrics = <LyricLine>[];
    var offsetMs = 0;

    for (final raw in content.replaceAll('\r', '').split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;

      final meta = _metaRegex.firstMatch(line);
      if (meta != null) {
        if (meta.group(1)!.toLowerCase() == 'offset') {
          offsetMs = int.tryParse(meta.group(2)!.trim()) ?? 0;
        }
        continue;
      }

      // Collect leading timestamps: [00:12.00][01:30.00]text
      final stamps = <Duration>[];
      var rest = line;
      while (true) {
        final m = _timestampRegex.matchAsPrefix(rest);
        if (m == null) break;
        stamps.add(_parseTimestamp(m));
        rest = rest.substring(m.end);
      }
      if (stamps.isEmpty) continue;

      final text = rest.replaceAll(_wordTimestampRegex, '').trim();
      for (final ts in stamps) {
        lyrics.add(LyricLine(timestamp: ts, text: text));
      }
    }

    if (offsetMs != 0) {
      // Positive offset = lyrics appear sooner.
      for (var i = 0; i < lyrics.length; i++) {
        final ms = (lyrics[i].timestampMs - offsetMs).clamp(0, 1 << 31);
        lyrics[i] = lyrics[i].copyWith(timestamp: Duration(milliseconds: ms));
      }
    }

    lyrics.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return lyrics;
  }

  static Duration _parseTimestamp(Match match) {
    final minutes = int.parse(match.group(1)!);
    final seconds = int.parse(match.group(2)!);
    final frac = match.group(3);
    var ms = 0;
    if (frac != null) {
      ms = int.parse(frac.padRight(3, '0').substring(0, 3));
    }
    return Duration(minutes: minutes, seconds: seconds, milliseconds: ms);
  }

  /// Converts a list of LyricLine back to LRC format.
  static String toLrc(List<LyricLine> lyrics) {
    final buffer = StringBuffer();
    for (final line in lyrics) {
      buffer.writeln(line.formattedTimestamp + line.text);
    }
    return buffer.toString();
  }

  /// Saves lyrics as an .lrc file.
  static Future<void> saveFile(String filePath, List<LyricLine> lyrics) async {
    final file = File(filePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(toLrc(lyrics));
  }
}
