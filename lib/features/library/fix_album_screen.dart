import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../../services/native_bridge.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/duration_formatter.dart';
import '../../core/utils/plural.dart';
import '../../data/models/album.dart';
import '../../data/models/song.dart';
import '../../services/song_file_actions.dart';
import '../../services/song_info_lookup.dart';
import '../../services/task_queue.dart';

/// One album found online.
class AlbumMatch {
  final String title, artist, cover, source, genre;
  final int year, trackCount;
  final int id;
  const AlbumMatch(this.title, this.artist, this.cover, this.source, this.id,
      {this.year = 0, this.genre = '', this.trackCount = 0});
}

/// One track of that album.
class AlbumTrack {
  final int number;
  final String title, artist;
  final Duration? duration;
  const AlbumTrack(this.number, this.title, this.artist, this.duration);
}

/// "Fix album from internet": the official album name, year, genre, cover
/// and each song's official title, matched by title and length.
class AlbumLookup {
  static Future<dynamic> _get(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final res = await (await client.getUrl(uri)).close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      return jsonDecode(await res.transform(utf8.decoder).join());
    } finally {
      client.close();
    }
  }

  static Future<List<AlbumMatch>> search(String q) async {
    final out = <AlbumMatch>[];
    Object? error;
    try {
      final b = await _get(Uri.https('itunes.apple.com', '/search',
          {'term': q, 'media': 'music', 'entity': 'album', 'limit': '15'})) as Map<String, dynamic>;
      for (final r in (b['results'] as List? ?? const [])) {
        final m = r as Map<String, dynamic>;
        out.add(AlbumMatch(
          m['collectionName'] as String? ?? '',
          m['artistName'] as String? ?? '',
          (m['artworkUrl100'] as String? ?? '').replaceAll('100x100bb', '1000x1000bb'),
          'Apple Music',
          m['collectionId'] as int? ?? 0,
          year: int.tryParse((m['releaseDate'] as String? ?? '').split('-').first) ?? 0,
          genre: m['primaryGenreName'] as String? ?? '',
          trackCount: m['trackCount'] as int? ?? 0,
        ));
      }
    } catch (e) {
      error = e;
    }
    try {
      final b = await _get(Uri.https('api.deezer.com', '/search/album', {'q': q, 'limit': '10'})) as Map<String, dynamic>;
      for (final r in (b['data'] as List? ?? const [])) {
        final m = r as Map<String, dynamic>;
        out.add(AlbumMatch(
          m['title'] as String? ?? '',
          (m['artist'] as Map<String, dynamic>?)?['name'] as String? ?? '',
          m['cover_xl'] as String? ?? m['cover_big'] as String? ?? '',
          'Deezer',
          m['id'] as int? ?? 0,
          trackCount: m['nb_tracks'] as int? ?? 0,
        ));
      }
    } catch (e) {
      error ??= e;
    }
    if (out.isEmpty && error != null) throw error;
    return out.where((a) => a.title.isNotEmpty && a.id != 0).toList();
  }

  /// The tracklist (and, for Deezer, the year and genre).
  static Future<(AlbumMatch, List<AlbumTrack>)> tracks(AlbumMatch a) async {
    if (a.source == 'Apple Music') {
      final b = await _get(Uri.https('itunes.apple.com', '/lookup', {'id': '${a.id}', 'entity': 'song', 'limit': '200'}))
          as Map<String, dynamic>;
      final list = <AlbumTrack>[
        for (final r in (b['results'] as List? ?? const []))
          if ((r as Map<String, dynamic>)['wrapperType'] == 'track')
            AlbumTrack(
              r['trackNumber'] as int? ?? 0,
              r['trackName'] as String? ?? '',
              r['artistName'] as String? ?? a.artist,
              r['trackTimeMillis'] is int ? Duration(milliseconds: r['trackTimeMillis'] as int) : null,
            ),
      ];
      return (a, list);
    }
    final b = await _get(Uri.https('api.deezer.com', '/album/${a.id}')) as Map<String, dynamic>;
    final genres = (b['genres'] as Map<String, dynamic>?)?['data'] as List? ?? const [];
    final full = AlbumMatch(a.title, a.artist, a.cover, a.source, a.id,
        year: int.tryParse((b['release_date'] as String? ?? '').split('-').first) ?? 0,
        genre: genres.isEmpty ? '' : (genres.first as Map<String, dynamic>)['name'] as String? ?? '',
        trackCount: a.trackCount);
    final list = <AlbumTrack>[
      for (final (i, r) in ((b['tracks'] as Map<String, dynamic>?)?['data'] as List? ?? const []).indexed)
        AlbumTrack(
          i + 1,
          (r as Map<String, dynamic>)['title'] as String? ?? '',
          (r['artist'] as Map<String, dynamic>?)?['name'] as String? ?? a.artist,
          r['duration'] is int ? Duration(seconds: r['duration'] as int) : null,
        ),
    ];
    return (full, list);
  }

  /// Title reduced for comparing: no brackets, "feat.", track number.
  static String core(String t) => t
      .toLowerCase()
      .replaceFirst(RegExp(r'^\d{1,3}[\s.\-_]+'), '')
      .replaceAll(RegExp(r'\s*[(\[][^)\]]*[)\]]'), '')
      .replaceAll(RegExp(r'\s+(?:feat|ft|with)\.?\s.*$'), '')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// Local song → its track (null when none fits).
  static Map<String, AlbumTrack> match(List<Song> songs, List<AlbumTrack> tracks) {
    final out = <String, AlbumTrack>{};
    final used = <AlbumTrack>{};
    // Best pairs first: same title, then contained title; closest length.
    final pairs = <(Song, AlbumTrack, int)>[];
    for (final s in songs) {
      final a = core(s.title.isEmpty ? s.filePath.split('/').last : s.title);
      if (a.isEmpty) continue;
      for (final t in tracks) {
        final b = core(t.title);
        if (b.isEmpty) continue;
        final same = a == b;
        if (!same && !(a.length > 3 && b.length > 3 && (a.contains(b) || b.contains(a)))) continue;
        final gap = t.duration == null ? 5000 : (s.duration - t.duration!).inMilliseconds.abs();
        if (gap > 30000) continue;
        pairs.add((s, t, gap + (same ? 0 : 20000)));
      }
    }
    pairs.sort((x, y) => x.$3.compareTo(y.$3));
    for (final (s, t, _) in pairs) {
      if (out.containsKey(s.id) || used.contains(t)) continue;
      out[s.id] = t;
      used.add(t);
    }
    return out;
  }
}

class FixAlbumScreen extends ConsumerStatefulWidget {
  final Album album;
  const FixAlbumScreen({super.key, required this.album});
  @override
  ConsumerState<FixAlbumScreen> createState() => _FixAlbumScreenState();
}

class _FixAlbumScreenState extends ConsumerState<FixAlbumScreen> {
  late final _q = TextEditingController(
      text: '${widget.album.artist.startsWith('<') ? '' : widget.album.artist} ${widget.album.title}'
          .replaceAll(RegExp(r'\s+Era$', caseSensitive: false), '')
          .trim());
  List<AlbumMatch>? _results;
  String? _error;
  bool _busy = false;

  // Step 2
  AlbumMatch? _album;
  List<AlbumTrack> _tracks = const [];
  Map<String, AlbumTrack> _matched = const {};
  final Set<String> _on = {};
  bool _cover = true, _titles = true;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await AlbumLookup.search(_q.text.trim());
      if (mounted) setState(() => _results = r);
    } catch (_) {
      if (mounted) setState(() => _error = 'No connection: check the internet and try again');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick(AlbumMatch a) async {
    setState(() => _busy = true);
    try {
      final (full, tracks) = await AlbumLookup.tracks(a);
      final m = AlbumLookup.match(widget.album.songs, tracks);
      if (!mounted) return;
      setState(() {
        _album = full;
        _tracks = tracks;
        _matched = m;
        _on
          ..clear()
          ..addAll(widget.album.songs.map((s) => s.id));
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Couldn\'t load that album\'s tracks');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Song _edited(Song s) {
    final a = _album!;
    final t = _titles ? _matched[s.id] : null;
    return s.copyWith(
      title: t != null && t.title.isNotEmpty ? t.title : s.title,
      artist: t != null && t.artist.isNotEmpty ? t.artist : (a.artist.isNotEmpty ? a.artist : s.artist),
      album: a.title,
      year: a.year > 0 ? a.year : s.year,
      genre: a.genre.isNotEmpty ? a.genre : s.genre,
    );
  }

  Future<void> _apply() async {
    final todo = widget.album.songs.where((s) => _on.contains(s.id)).toList();
    if (todo.isEmpty) return;
    setState(() => _busy = true);
    final art = _cover ? await SongInfoLookup.downloadArtwork(_album!.cover) : null;
    final edits = {for (final s in todo) s.id: _edited(s)};
    var inFiles = 0;
    // One Android dialog to allow changing all of them.
    if (!await NativeBridge.requestWrite([for (final x in todo) x.id])) return;
    TaskQueue.instance.run<Song>(
      'Fixing album',
      todo,
      (s) async {
        if (await saveSongEdits(ref, s, edits[s.id]!, newArtSource: art) == 'in the song file') inFiles++;
      },
      summary: (task) => 'Album fixed for ${songCountLabel(task.done - task.failed)}'
          '${inFiles < task.done - task.failed ? ' ($inFiles files updated, the rest in the app only)' : ''}',
    );
    if (!mounted) return;
    // Back to the library: the album may have a new name.
    Navigator.of(context)
      ..pop()
      ..pop();
  }

  @override
  Widget build(BuildContext context) {
    final a = _album;
    return Scaffold(
      appBar: AppBar(
        title: Text(a == null ? 'Fix album from internet' : 'Check and save'),
        leading: a == null ? null : IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => setState(() => _album = null)),
        actions: [
          if (a != null)
            TextButton(onPressed: _busy || _on.isEmpty ? null : _apply, child: Text('Save (${_on.length})')),
        ],
      ),
      body: Column(children: [
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        if (_error != null)
          Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: const TextStyle(color: Colors.redAccent))),
        Expanded(child: a == null ? _searchStep() : _previewStep(a)),
      ]),
    );
  }

  Widget _cover64(String url) => ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: url.isEmpty
            ? Container(width: 56, height: 56, color: Colors.white10)
            : Image.network(url.replaceAll('1000x1000bb', '200x200bb'), width: 56, height: 56, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(width: 56, height: 56, color: Colors.white10)),
      );

  Widget _searchStep() {
    final r = _results ?? const <AlbumMatch>[];
    return ListView(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: TextField(
          controller: _q,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded),
            hintText: 'Artist and album',
            suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: _search),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Text(
            'Your album: ${songCountLabel(widget.album.songs.length)}. Pick the official album: you see every change before it is saved.',
            style: const TextStyle(color: Colors.white60, fontSize: 12)),
      ),
      if (_results != null && r.isEmpty && !_busy)
        const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Nothing found: try other words'))),
      for (final m in r)
        ListTile(
          leading: _cover64(m.cover),
          title: Text(m.title),
          subtitle: Text([
            m.artist,
            if (m.year > 0) '${m.year}',
            if (m.trackCount > 0) m.trackCount == 1 ? 'single' : '${m.trackCount} tracks',
            m.source,
          ].join(' · ')),
          onTap: _busy ? null : () => _pick(m),
        ),
    ]);
  }

  Widget _previewStep(AlbumMatch a) {
    final songs = [...widget.album.songs]
      ..sort((x, y) => (_matched[x.id]?.number ?? 999).compareTo(_matched[y.id]?.number ?? 999));
    final found = songs.where((s) => _matched.containsKey(s.id)).length;
    return ListView(children: [
      ListTile(
        leading: _cover64(a.cover),
        title: Text(a.title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text([a.artist, if (a.year > 0) '${a.year}', if (a.genre.isNotEmpty) a.genre].join(' · ')),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text('$found of ${songs.length} songs matched a track (${_tracks.length} on the album).',
            style: const TextStyle(color: Colors.white70)),
      ),
      SwitchListTile(
        value: _cover,
        onChanged: (v) => setState(() => _cover = v),
        title: const Text('Use this album cover'),
        dense: true,
      ),
      SwitchListTile(
        value: _titles,
        onChanged: (v) => setState(() => _titles = v),
        title: const Text('Official song titles'),
        subtitle: const Text('Off: only album, year, genre and cover change'),
        dense: true,
      ),
      const Divider(),
      for (final s in songs)
        Builder(builder: (_) {
          final t = _matched[s.id];
          final e = _edited(s);
          return CheckboxListTile(
            value: _on.contains(s.id),
            onChanged: (v) => setState(() => v == true ? _on.add(s.id) : _on.remove(s.id)),
            title: Text(t == null ? s.title : '${t.number}. ${e.title}'),
            subtitle: Text(
                t == null
                    ? 'No track matched: only album info changes · ${s.filePath.split('/').last}'
                    : '${e.title != s.title ? 'was "${s.title}" · ' : ''}'
                        '${DurationFormatter.format(s.duration)}'
                        '${t.duration == null ? '' : ' (album ${DurationFormatter.format(t.duration!)})'}',
                style: TextStyle(fontSize: 12, color: t == null ? Colors.orangeAccent : Colors.white60)),
            dense: true,
            activeColor: AppColors.accent,
          );
        }),
      const SizedBox(height: 24),
    ]);
  }
}
