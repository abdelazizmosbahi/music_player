import 'dart:async';
import 'package:flutter/foundation.dart';
import '../data/models/lyric_line.dart';
import '../data/models/lyrics_data.dart';
import '../data/models/song.dart';
import 'audio_handler.dart';
import 'lyrics_service.dart';

/// One song inside a mix / set file.
class TrackEntry {
  final Duration start;
  final String title;
  final List<String> artists;
  final String raw;
  const TrackEntry(this.start, this.title, this.artists, this.raw);

  /// Reads "TITLE (with A & B)", "TITLE feat. A", "Artist - Title".
  factory TrackEntry.parse(Duration start, String raw) {
    var t = raw.trim();
    final artists = <String>[];
    List<String> split(String s) =>
        s.split(RegExp(r'\s*(?:&|,|\band\b|\bx\b)\s*', caseSensitive: false)).map((a) => a.trim()).where((a) => a.isNotEmpty).toList();
    final paren = RegExp(r'\s*[\(\[](?:with|feat\.?|ft\.?|featuring)\s+([^\)\]]+)[\)\]]', caseSensitive: false);
    for (final m in paren.allMatches(t)) {
      artists.addAll(split(m.group(1)!));
    }
    t = t.replaceAll(paren, '');
    final feat = RegExp(r'\s+(?:feat\.?|ft\.?|featuring)\s+(.+)$', caseSensitive: false).firstMatch(t);
    if (feat != null) {
      artists.addAll(split(feat.group(1)!));
      t = t.substring(0, feat.start);
    }
    final dash = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(t);
    if (dash != null) {
      artists.insertAll(0, split(dash.group(1)!));
      t = dash.group(2)!;
    }
    return TrackEntry(start, t.trim().isEmpty ? raw.trim() : t.trim(), artists, raw);
  }
}

class Tracklist {
  final String songId;
  final List<TrackEntry> entries;
  final Duration total;

  /// True when the user switched tracklist mode on (not just suggested).
  final bool forced;
  const Tracklist(this.songId, this.entries, this.total, {this.forced = false});

  int get length => entries.length;

  int indexAt(Duration p) {
    var lo = 0, hi = entries.length - 1, idx = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (entries[mid].start <= p) {
        idx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return idx;
  }

  Duration endOf(int i) => i + 1 < entries.length ? entries[i + 1].start : total;
  Duration lengthOf(int i) => endOf(i) - entries[i].start;
}

/// A long file whose timed lines are far apart looks like a tracklist.
bool looksLikeTracklist(LyricsData d, Duration total) {
  if (!d.synced || d.lines.length < 3 || total < const Duration(minutes: 10)) return false;
  final gaps = <int>[
    for (var i = 1; i < d.lines.length; i++) (d.lines[i].timestamp - d.lines[i - 1].timestamp).inMilliseconds,
  ]..sort();
  return gaps[gaps.length ~/ 2] > 30000;
}

/// The lyrics menu switch: on, off, or null (automatic).
bool? tracklistSetting(LyricsData d) => switch (d.meta['tracklist']) { '1' => true, '0' => false, _ => null };

bool isTracklist(LyricsData d, Duration total) => d.synced && (tracklistSetting(d) ?? looksLikeTracklist(d, total));

Tracklist? tracklistFrom(Song song, LyricsData d, Duration total) {
  if (!isTracklist(d, total)) return null;
  final entries = [
    for (final l in d.lines)
      if (l.text.trim().isNotEmpty) TrackEntry.parse(l.timestamp, l.text),
  ];
  if (entries.isEmpty) return null;
  final end = total > entries.last.start ? total : entries.last.start + const Duration(minutes: 3);
  return Tracklist(song.id, entries, end, forced: tracklistSetting(d) == true);
}

/// Lyrics with one entry changed (name and/or time); keeps the rest.
LyricsData editEntry(LyricsData d, Duration oldStart, String oldRaw, {required Duration start, required String text}) {
  final lines = [...d.lines];
  final i = lines.indexWhere((l) => l.timestamp == oldStart && l.text == oldRaw);
  if (i < 0) return d;
  lines[i] = LyricLine(timestamp: start, text: text);
  lines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
  return d.copyWith(lines: lines);
}

/// Keeps the current file's tracklist (if any) and makes skipping,
/// the notification, lock screen and widget work per entry.
class TracklistService {
  TracklistService._();
  static final instance = TracklistService._();

  final active = ValueNotifier<Tracklist?>(null);
  final entry = ValueNotifier<int>(-1);

  /// Entry looped by the tracklist sheet (-1: none).
  final loop = ValueNotifier<int>(-1);

  LocalWaveAudioHandler? _handler;
  String? _songId;
  LyricsData _lyrics = LyricsData.empty;

  void start(LocalWaveAudioHandler handler) {
    _handler = handler;
    handler.chapterSkip = _skip;
    handler.mediaItem.map((i) => i?.extras?['id'] as String?).distinct().listen((_) => _onSong());
    handler.positionStream.listen(_onPosition);
    LyricsService.instance.changes.listen((id) {
      if (id == _songId) _load();
    });
  }

  void _onSong() {
    final song = _handler?.currentSong;
    if (song?.id == _songId) return;
    _songId = song?.id;
    loop.value = -1;
    _set(null);
    _load();
  }

  Future<void> _load() async {
    final h = _handler;
    final song = h?.currentSong;
    if (h == null || song == null) return;
    final data = await LyricsService.instance.getLyrics(song, allowOnline: false);
    if (song.id != _songId) return;
    _lyrics = data;
    _refresh();
  }

  /// Lyrics of the current file, as last loaded.
  LyricsData get lyrics => _lyrics;

  void _refresh() {
    final h = _handler;
    final song = h?.currentSong;
    if (h == null || song == null) return;
    final total = h.player.duration ?? song.duration;
    _set(tracklistFrom(song, _lyrics, total));
    _onPosition(h.player.position);
  }

  void _set(Tracklist? t) {
    active.value = t;
    entry.value = -1;
    if (t == null) _handler?.setChapter(null);
  }

  void _onPosition(Duration p) {
    final t = active.value;
    final h = _handler;
    if (t == null || h == null) return;
    final l = loop.value;
    if (l >= 0 && l < t.length && p >= t.endOf(l) - const Duration(milliseconds: 250)) {
      h.seekQuiet(t.entries[l].start);
      return;
    }
    final i = t.indexAt(p);
    if (i == entry.value) return;
    entry.value = i;
    final e = t.entries[i];
    final song = h.currentSong;
    h.setChapter((
      title: e.title,
      artist: e.artists.isEmpty ? (song?.artist ?? '') : e.artists.join(', '),
      album: '${song?.title ?? ''} · ${i + 1} / ${t.length}',
    ));
  }

  /// Next / previous inside the file. Returns false at the first / last
  /// entry, so the player changes file as usual.
  Future<bool> _skip(bool next, bool force) async {
    final t = active.value;
    final h = _handler;
    if (t == null || h == null) return false;
    final p = h.player.position;
    final i = t.indexAt(p);
    if (next) {
      if (i + 1 >= t.length) return false;
      if (loop.value >= 0) loop.value = -1;
      await h.seekQuiet(t.entries[i + 1].start);
      return true;
    }
    // Back: restart this entry if a few seconds in, else the previous one.
    if (!force && p - t.entries[i].start > const Duration(seconds: 3)) {
      await h.seekQuiet(t.entries[i].start);
      return true;
    }
    if (i == 0) return false;
    if (loop.value >= 0) loop.value = -1;
    await h.seekQuiet(t.entries[i - 1].start);
    return true;
  }

  Future<void> jumpTo(int i) async {
    final t = active.value;
    if (t == null || i < 0 || i >= t.length) return;
    if (loop.value >= 0 && loop.value != i) loop.value = -1;
    await _handler?.seekQuiet(t.entries[i].start);
    await _handler?.play();
  }

  void toggleLoop(int i) => loop.value = loop.value == i ? -1 : i;

  /// Called after the lyrics were saved with a new tracklist setting.
  void reloadNow() => _load();
}
