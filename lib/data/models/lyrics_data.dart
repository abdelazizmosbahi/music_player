import '../datasources/lyrics_parser.dart';
import 'lyric_line.dart';

/// Where a set of lyrics came from.
enum LyricsSource {
  /// Stored inside the audio file's own tags (survives reinstall).
  embedded,

  /// A sidecar `.lrc` file next to the audio file.
  lrcFile,

  /// Saved inside the app's private storage (lost on uninstall).
  appStorage,

  /// Just downloaded from LRCLIB, not saved anywhere yet.
  online,

  none,
}

class LyricsData {
  final List<LyricLine> lines;

  /// True when every line has a real timestamp (LRC). Plain-text lyrics
  /// are shown without highlighting until the user syncs them.
  final bool synced;
  final LyricsSource source;

  /// Website the lyrics came from (LRCLIB, Genius, Bieberpedia), if online.
  final String? provider;

  /// LocalWave's own settings for these lyrics, kept inside them as
  /// `[lw:key=value]` lines (scene choices, tracklist mode…), so they are
  /// saved with the lyrics in the song file.
  final Map<String, String> meta;

  const LyricsData({
    required this.lines,
    required this.synced,
    required this.source,
    this.provider,
    this.meta = const {},
  });

  static const empty = LyricsData(lines: [], synced: false, source: LyricsSource.none);

  bool get isEmpty => lines.isEmpty;
  bool get isNotEmpty => lines.isNotEmpty;

  /// True when the lyrics live in the song file itself (or next to it).
  bool get isSavedToFile =>
      source == LyricsSource.embedded || source == LyricsSource.lrcFile;

  /// Serializes to LRC (synced) or plain text (unsynced).
  String toText() {
    final body = synced ? LrcParser.toLrc(lines) : lines.map((l) => l.text).join('\n');
    if (meta.isEmpty || lines.isEmpty) return body;
    return '${LrcParser.metaToText(meta)}$body';
  }

  LyricsData copyWith({
    List<LyricLine>? lines,
    bool? synced,
    LyricsSource? source,
    String? provider,
    Map<String, String>? meta,
  }) =>
      LyricsData(
        lines: lines ?? this.lines,
        synced: synced ?? this.synced,
        source: source ?? this.source,
        provider: provider ?? this.provider,
        meta: meta ?? this.meta,
      );

  /// Same lyrics with one setting changed (null removes it).
  LyricsData withMeta(String key, String? value) {
    final m = Map<String, String>.from(meta);
    if (value == null || value.isEmpty) {
      m.remove(key);
    } else {
      m[key] = value;
    }
    return copyWith(meta: m);
  }

  /// Parses raw text (LRC or plain) into lyrics data.
  factory LyricsData.fromText(String text, LyricsSource source) {
    if (text.trim().isEmpty) return LyricsData.empty;
    final meta = LrcParser.parseMeta(text);
    if (LrcParser.looksLikeLrc(text)) {
      final lines = LrcParser.parseLrc(text);
      if (lines.isNotEmpty) {
        return LyricsData(lines: lines, synced: true, source: source, meta: meta);
      }
    }
    final lines = text
        .replaceAll('\r', '')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !LrcParser.isMetaLine(l))
        .map((l) => LyricLine(timestamp: Duration.zero, text: l))
        .toList();
    return LyricsData(lines: lines, synced: false, source: source, meta: meta);
  }
}
