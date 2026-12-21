import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../services/lyrics_service.dart';

/// Say or type to find (item 18, stage 1): every saved lyric line of the
/// library in one small index, searched as you type or after you speak.
/// Tapping a result plays the song from that line when the lyrics are timed.
class LyricsIndex {
  static const _ch = MethodChannel('localwave/native');

  /// songId → (synced, [(ms, line)])
  static final Map<String, (bool, List<(int, String)>)> _idx = {};
  static final Set<String> _none = {}; // checked, no saved lyrics
  static bool _loaded = false;
  static final progress = ValueNotifier<(int, int)?>(null); // (done, total) while indexing
  static Timer? _saveSoon;

  static Future<File> _file() async =>
      File('${(await getApplicationDocumentsDirectory()).path}/lyrics_index.json');

  static Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (!f.existsSync()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      for (final e in (j['songs'] as Map<String, dynamic>? ?? const {}).entries) {
        final v = e.value as Map<String, dynamic>;
        _idx[e.key] = (
          v['s'] == true,
          [for (final l in v['l'] as List) ((l as List)[0] as int, l[1] as String)],
        );
      }
      _none.addAll((j['none'] as List? ?? const []).cast<String>());
    } catch (_) {}
  }

  static void _scheduleSave() {
    _saveSoon?.cancel();
    _saveSoon = Timer(const Duration(seconds: 3), () async {
      try {
        final f = await _file();
        await f.writeAsString(jsonEncode({
          'songs': {
            for (final e in _idx.entries)
              e.key: {
                's': e.value.$1,
                'l': [for (final (ms, t) in e.value.$2) [ms, t]],
              },
          },
          'none': _none.toList(),
        }));
      } catch (_) {}
    });
  }

  static void put(Song s, LyricsData d) {
    final lines = [
      for (final l in d.lines)
        if (l.text.trim().isNotEmpty && !l.text.trim().startsWith('[')) (l.timestamp.inMilliseconds, l.text.trim()),
    ];
    if (lines.isEmpty) return;
    _idx[s.id] = (d.synced, lines);
    _none.remove(s.id);
    _scheduleSave();
  }

  /// Indexes songs not seen yet (all of them the first time), in the background.
  static Future<void> start() async {
    LyricsService.onSaved = put;
    await Future<void>.delayed(const Duration(seconds: 30));
    if (!AppFeatures.isOn(Feature.lyricsFind)) return;
    await _load();
    final songs = await appContainer?.read(allSongsProvider.future) ?? const <Song>[];
    final todo = songs.where((s) => !_idx.containsKey(s.id) && !_none.contains(s.id)).toList();
    if (todo.isEmpty) return;
    for (var i = 0; i < todo.length; i++) {
      progress.value = (i, todo.length);
      final d = await LyricsService.savedOnly(todo[i]);
      if (d != null && d.lines.isNotEmpty) {
        put(todo[i], d);
      } else {
        _none.add(todo[i].id);
      }
      if (i % 50 == 0) _scheduleSave();
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
    _scheduleSave();
    progress.value = null;
  }

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r"[’']"), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .replaceAllMapped(RegExp(r'(\w{2,})ing\b'), (m) => '${m[1]}in') // "sleeping" = "sleepin'" as sung
      .trim();

  /// Lines containing most of the query's words (a line and the next one
  /// together count too, for phrases that cross a line break). Best first.
  static Future<List<LyricHit>> search(String query, List<Song> songs) async {
    await _load();
    final words = _norm(query).split(' ').where((w) => w.length > 1 || RegExp(r'\d').hasMatch(w)).toList();
    if (words.isEmpty) return const [];
    final byId = {for (final s in songs) s.id: s};
    final hits = <LyricHit>[];
    for (final e in _idx.entries) {
      final song = byId[e.key];
      if (song == null) continue;
      final (synced, lines) = e.value;
      LyricHit? best;
      for (var i = 0; i < lines.length; i++) {
        final one = ' ${_norm(lines[i].$2)} ';
        final two = i + 1 < lines.length ? '$one${_norm(lines[i + 1].$2)} ' : one;
        final n1 = words.where((w) => one.contains(' $w ')).length;
        final n2 = words.where((w) => two.contains(' $w ')).length;
        final score = (n1 >= n2 ? n1 : n2 - 0.5) / words.length;
        if (score >= 0.6 && (best == null || score > best.score)) {
          best = LyricHit(song, lines[i].$2, synced ? Duration(milliseconds: lines[i].$1) : null, score);
        }
      }
      if (best != null) hits.add(best);
    }
    hits.sort((a, b) => b.score.compareTo(a.score));
    return hits.take(50).toList();
  }

  static Future<String?> listen() async {
    try {
      final r = await _ch.invokeMethod<List>('recognizeSpeech');
      return r == null || r.isEmpty ? null : r.first as String;
    } catch (_) {
      return null;
    }
  }
}

class LyricHit {
  final Song song;
  final String line;
  final Duration? at; // null when the lyrics aren't timed
  final double score;
  const LyricHit(this.song, this.line, this.at, this.score);
}

class LyricsFindScreen extends ConsumerStatefulWidget {
  final String initial;
  const LyricsFindScreen({super.key, this.initial = ''});
  @override
  ConsumerState<LyricsFindScreen> createState() => _LyricsFindState();
}

class _LyricsFindState extends ConsumerState<LyricsFindScreen> {
  late final _q = TextEditingController(text: widget.initial);
  List<LyricHit> _hits = const [];
  bool _busy = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    if (widget.initial.isNotEmpty) _run();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    setState(() => _busy = true);
    final songs = await ref.read(allSongsProvider.future);
    final hits = await LyricsIndex.search(_q.text, songs);
    if (!mounted) return;
    setState(() {
      _hits = hits;
      _busy = false;
    });
  }

  Future<void> _speak() async {
    final t = await LyricsIndex.listen();
    if (t == null || !mounted) return;
    _q.text = t;
    _run();
  }

  Future<void> _play(LyricHit h) async {
    final audio = ref.read(audioServiceProvider);
    await audio.playSong(h.song, fromList: [for (final x in _hits) x.song]);
    if (h.at != null) {
      // Wait for the song to load, then jump a little before the line.
      for (var i = 0; i < 40 && audio.duration == Duration.zero; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final at = h.at! - const Duration(milliseconds: 600);
      await audio.seek(at.isNegative ? Duration.zero : at);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Find by lyrics')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _q,
            autofocus: widget.initial.isEmpty,
            textInputAction: TextInputAction.search,
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 350), _run);
            },
            onSubmitted: (_) => _run(),
            decoration: InputDecoration(
              hintText: 'Type a line you remember…',
              prefixIcon: const Icon(Icons.format_quote_rounded),
              suffixIcon: IconButton(
                tooltip: 'Say it',
                onPressed: _speak,
                icon: const Icon(Icons.mic_rounded, color: AppColors.accent),
              ),
              filled: true,
              fillColor: AppColors.card,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
        ),
        ValueListenableBuilder<(int, int)?>(
          valueListenable: LyricsIndex.progress,
          builder: (_, p, __) => p == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text('Reading saved lyrics… ${p.$1} / ${p.$2} songs (results grow as it goes)',
                      style: const TextStyle(color: Colors.white54, fontSize: 13)),
                ),
        ),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _hits.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      _q.text.trim().isEmpty
                          ? 'Searches the lyrics saved on your phone. Tap the mic to say the line instead.'
                          : 'No saved lyrics match. Songs without saved lyrics can\'t be found this way.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white54),
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: _hits.length,
                  itemBuilder: (_, i) {
                    final h = _hits[i];
                    final at = h.at;
                    return ListTile(
                      title: Text('“${h.line}”', maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${h.song.title} · ${h.song.artist}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: Text(
                        at == null ? 'from start' : '${at.inMinutes}:${(at.inSeconds % 60).toString().padLeft(2, '0')}',
                        style: const TextStyle(color: AppColors.accent),
                      ),
                      onTap: () => _play(h),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
