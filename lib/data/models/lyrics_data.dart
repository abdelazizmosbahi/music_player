import '../datasources/lyrics_parser.dart';
import 'lyric_line.dart';
import 'song_parts.dart';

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

  /// Song part headers ("Chorus: X"), each starting at a line index. Kept
  /// out of [lines]; written back into the text by [toText] (item 12).
  final List<PartMark> parts;

  const LyricsData({
    required this.lines,
    required this.synced,
    required this.source,
    this.provider,
    this.meta = const {},
    this.parts = const [],
  });

  static const empty = LyricsData(lines: [], synced: false, source: LyricsSource.none);

  bool get isEmpty => lines.isEmpty;
  bool get isNotEmpty => lines.isNotEmpty;

  /// True when the lyrics live in the song file itself (or next to it).
  bool get isSavedToFile =>
      source == LyricsSource.embedded || source == LyricsSource.lrcFile;

  /// Serializes to LRC (synced) or plain text (unsynced).
  String toText() {
    var body = synced ? LrcParser.toLrc(lines) : lines.map((l) => l.text).join('\n');
    if (parts.isNotEmpty && lines.isNotEmpty) {
      final at = <int, List<String>>{};
      for (final p in parts) {
        (at[p.index.clamp(0, lines.length - 1)] ??= []).add(p.label);
      }
      final b = StringBuffer();
      for (var i = 0; i < lines.length; i++) {
        for (final label in at[i] ?? const <String>[]) {
          b.writeln(synced ? '${lines[i].formattedTimestamp}[$label]' : '[$label]');
        }
        b.writeln(synced ? lines[i].formattedTimestamp + (lines[i].words ?? lines[i].text) : lines[i].text);
      }
      body = b.toString();
    }
    if (meta.isEmpty || lines.isEmpty) return body;
    return '${LrcParser.metaToText(meta)}$body';
  }

  LyricsData copyWith({
    List<LyricLine>? lines,
    bool? synced,
    LyricsSource? source,
    String? provider,
    Map<String, String>? meta,
    List<PartMark>? parts,
  }) =>
      LyricsData(
        lines: lines ?? this.lines,
        synced: synced ?? this.synced,
        source: source ?? this.source,
        provider: provider ?? this.provider,
        meta: meta ?? this.meta,
        parts: parts ?? this.parts,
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
      final all = LrcParser.parseLrc(_timeBareHeaders(text));
      if (all.isNotEmpty) {
        final lines = <LyricLine>[];
        final heads = <(Duration, String)>[];
        for (final l in all) {
          final h = PartMark.headerOf(l.text);
          h == null ? lines.add(l) : heads.add((l.timestamp, h));
        }
        // By time (not list order: a header and its line share a time).
        final parts = [
          for (final (t, h) in heads)
            PartMark(() {
              final i = lines.indexWhere((l) => l.timestamp >= t);
              return i < 0 ? lines.length - 1 : i;
            }(), h),
        ].where((p) => p.index >= 0).toList();
        return LyricsData(lines: lines, synced: true, source: source, meta: meta, parts: parts);
      }
    }
    final lines = <LyricLine>[];
    final parts = <PartMark>[];
    for (final raw in text.replaceAll('\r', '').split('\n')) {
      final l = raw.trim();
      if (l.isEmpty || LrcParser.isMetaLine(l)) continue;
      final h = PartMark.headerOf(l);
      if (h != null) {
        parts.add(PartMark(lines.length, h));
      } else {
        lines.add(LyricLine(timestamp: Duration.zero, text: l));
      }
    }
    parts.removeWhere((p) => p.index >= lines.length);
    return LyricsData(lines: lines, synced: false, source: source, meta: meta, parts: parts);
  }

  /// "[Chorus]" lines without a time inside LRC get the next line's time.
  static String _timeBareHeaders(String text) {
    final ls = text.replaceAll('\r', '').split('\n');
    final stamp = RegExp(r'^\s*(\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\])');
    for (var i = ls.length - 1; i >= 0; i--) {
      if (PartMark.headerOf(ls[i]) == null) continue;
      for (var j = i + 1; j < ls.length; j++) {
        final m = stamp.firstMatch(ls[j]);
        if (m != null) {
          ls[i] = '${m[1]}${ls[i].trim()}';
          break;
        }
      }
    }
    return ls.join('\n');
  }
}
