import 'dart:convert';
import 'dart:io';

/// Free, legal music catalogues LocalWave can search and download from.
/// Both use the Internet Archive's public API (no account or key needed).
enum MusicSource {
  archive(
    'Internet Archive',
    'Netlabels, live concerts, Creative Commons & public-domain music',
    // Only collections/licences that allow free downloading: not the general
    // user uploads (those can contain music shared without permission).
    '(collection:netlabels OR collection:etree OR collection:freemusicarchive OR '
        '((licenseurl:*creativecommons* OR licenseurl:*publicdomain*) AND '
        '(collection:audio_music OR collection:opensource_audio) AND subject:music)) '
        'AND -collection:librivoxaudio AND -collection:oldtimeradio AND -collection:podcasts '
        'AND -collection:audio_bookspoetry AND -collection:radioprograms',
  ),
  fma(
    'Free Music Archive',
    'Independent artists (FMA catalogue mirrored on the Internet Archive)',
    'collection:freemusicarchive',
  );

  final String label;
  final String description;
  final String filter;
  const MusicSource(this.label, this.description, this.filter);
}

/// What a search looks for.
enum SearchMode {
  all('All'),
  songs('Songs'),
  albums('Albums');

  final String label;
  const SearchMode(this.label);
}

/// A song found by a song search, with the album it belongs to.
class SongHit {
  final ReleaseDetail release;
  final ReleaseTrack track;
  const SongHit(this.release, this.track);
}

/// How downloaded songs are saved.
enum DownloadFormat {
  original('Best quality (original)', 'FLAC/WAV when available, otherwise the best MP3', null),
  mp3('MP3 (best available)', 'The highest-bitrate MP3 published, no re-encoding', null),
  m4a320('M4A · AAC 320 kbps', 'Converted on the phone from the best file', 320),
  m4a256('M4A · AAC 256 kbps', 'Converted on the phone from the best file', 256),
  m4a192('M4A · AAC 192 kbps', 'Converted on the phone from the best file', 192),
  m4a128('M4A · AAC 128 kbps', 'Smaller files', 128);

  final String label;
  final String description;
  final int? aacKbps;
  const DownloadFormat(this.label, this.description, this.aacKbps);
}

/// An album / EP / concert found by a search.
class Release {
  final String id, title, artist, year, license;
  const Release({required this.id, required this.title, required this.artist, required this.year, required this.license});

  String get coverUrl => 'https://archive.org/services/img/$id';
  String get pageUrl => 'https://archive.org/details/$id';
  String get licenseLabel => licenseName(license);
}

/// One downloadable audio file.
class AudioFile {
  final String name, format;
  final int size;
  final Duration length;
  const AudioFile(this.name, this.format, this.size, this.length);

  String get ext => name.contains('.') ? name.split('.').last.toLowerCase() : '';
  bool get lossless => const {'flac', 'wav', 'aif', 'aiff'}.contains(ext);
  int get kbps => length.inSeconds > 0 ? (size * 8 / length.inSeconds / 1000).round() : 0;
}

/// A song inside a release, with every file version of it.
class ReleaseTrack {
  final String title, artist;
  final int number;
  final Duration length;
  final List<AudioFile> files;
  const ReleaseTrack({required this.title, required this.artist, required this.number, required this.length, required this.files});

  /// The file to download for [format] (M4A formats convert from the best one).
  AudioFile? fileFor(DownloadFormat format) {
    final lossless = files.where((f) => f.lossless).toList()..sort((a, b) => b.size.compareTo(a.size));
    final mp3s = files.where((f) => f.ext == 'mp3').toList()..sort((a, b) => b.kbps.compareTo(a.kbps));
    final other = files.where((f) => !f.lossless && f.ext != 'mp3').toList()..sort((a, b) => b.kbps.compareTo(a.kbps));
    if (format == DownloadFormat.mp3) return mp3s.firstOrNull ?? lossless.firstOrNull ?? other.firstOrNull;
    return lossless.firstOrNull ?? mp3s.firstOrNull ?? other.firstOrNull;
  }

  /// A small file for previews.
  AudioFile? get previewFile {
    final mp3s = files.where((f) => f.ext == 'mp3').toList()..sort((a, b) => a.kbps.compareTo(b.kbps));
    return mp3s.firstOrNull ?? files.where((f) => f.ext == 'ogg').firstOrNull ?? fileFor(DownloadFormat.original);
  }
}

class ReleaseDetail {
  final Release release;
  final String album, genre;
  final String? coverFile; // best cover image file in the release
  final List<ReleaseTrack> tracks;
  const ReleaseDetail({required this.release, required this.album, required this.genre, required this.coverFile, required this.tracks});

  String get coverUrl => coverFile == null ? release.coverUrl : fileUrl(release.id, coverFile!);
}

String fileUrl(String id, String name) =>
    'https://archive.org/download/$id/${name.split('/').map(Uri.encodeComponent).join('/')}';

String licenseName(String url) {
  final u = url.toLowerCase();
  if (u.isEmpty) return '';
  if (u.contains('publicdomain') || u.contains('/zero/')) return 'Public domain';
  final m = RegExp(r'licenses/([a-z-]+)/([\d.]+)').firstMatch(u);
  if (m != null) return 'CC ${m.group(1)!.toUpperCase()} ${m.group(2)}';
  return 'Free licence';
}

class FreeMusicCatalog {
  FreeMusicCatalog._();

  static Future<dynamic> _get(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'LocalWave music player';
    try {
      final res = await (await client.getUrl(uri)).close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      return jsonDecode(await res.transform(utf8.decoder).join());
    } finally {
      client.close();
    }
  }

  static String _str(dynamic v) {
    if (v == null) return '';
    if (v is List) return v.isEmpty ? '' : _str(v.first);
    return v.toString().trim();
  }

  static Duration _length(dynamic v) {
    final s = _str(v);
    if (s.contains(':')) {
      var secs = 0.0;
      for (final p in s.split(':')) {
        secs = secs * 60 + (double.tryParse(p) ?? 0);
      }
      return Duration(milliseconds: (secs * 1000).round());
    }
    return Duration(milliseconds: ((double.tryParse(s) ?? 0) * 1000).round());
  }

  /// Albums/concerts matching [query], most downloaded first.
  static Future<List<Release>> search(MusicSource source, String query, {int page = 1}) async {
    final q = query.trim().replaceAll(RegExp(r'[():"]'), ' ');
    if (q.isEmpty) return [];
    final body = await _get(Uri.https('archive.org', '/advancedsearch.php', {
      'q': '($q) AND mediatype:audio AND ${source.filter}',
      'fl[]': ['identifier', 'title', 'creator', 'year', 'date', 'licenseurl'],
      'rows': '40',
      'page': '$page',
      'output': 'json',
    })) as Map<String, dynamic>;
    final docs = (body['response'] as Map<String, dynamic>?)?['docs'] as List? ?? const [];
    return [
      for (final d in docs.cast<Map<String, dynamic>>())
        Release(
          id: _str(d['identifier']),
          title: _str(d['title']).isEmpty ? _str(d['identifier']) : _str(d['title']),
          artist: _str(d['creator']),
          year: _str(d['year']).isNotEmpty ? _str(d['year']) : _str(d['date']).split('-').first,
          license: _str(d['licenseurl']),
        ),
    ];
  }

  static const _audioExt = {'mp3', 'flac', 'ogg', 'wav', 'm4a', 'aif', 'aiff', 'opus'};

  static final Map<String, ReleaseDetail> _loaded = {};

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u00c0-\u024f\u0600-\u06ff]+'), ' ').trim();

  /// Songs matching [query]: opens the best matching albums and keeps the
  /// songs whose title (or artist) contains every word searched.
  static Future<List<SongHit>> searchSongs(MusicSource source, String query, {List<Release>? releases}) async {
    final words = _norm(query).split(' ').where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return [];
    // FMA's own site searches song titles; the files come from its mirror.
    final fmaHits = source == MusicSource.fma
        ? await _fmaSongs(query).catchError((Object _) => <SongHit>[])
        : const <SongHit>[];
    final list = (releases ?? await search(source, query)).take(14).toList();
    final details = <ReleaseDetail>[];
    // A few at a time, so a slow album doesn't hold up the rest.
    for (var i = 0; i < list.length; i += 5) {
      final batch = await Future.wait(list.skip(i).take(5).map((r) =>
          load(r).timeout(const Duration(seconds: 15)).then<ReleaseDetail?>((d) => d, onError: (Object _) => null)));
      details.addAll(batch.whereType<ReleaseDetail>());
    }
    bool hasAll(String text) {
      final t = ' ${_norm(text)} ';
      return words.every((w) => t.contains(' $w') );
    }

    final byTitle = <SongHit>[], byArtist = <SongHit>[];
    final seen = <String>{};
    for (final d in details) {
      for (final t in d.tracks) {
        final key = '${_norm(t.artist)}|${_norm(t.title)}';
        if (hasAll(t.title)) {
          if (seen.add(key)) byTitle.add(SongHit(d, t));
        } else if (hasAll('${t.title} ${t.artist}') || hasAll(t.artist) || hasAll(d.release.artist)) {
          if (seen.add(key)) byArtist.add(SongHit(d, t));
        }
      }
    }
    for (final h in fmaHits) {
      seen.add('${_norm(h.track.artist)}|${_norm(h.track.title)}');
    }
    byTitle.removeWhere((h) => fmaHits.any((f) => identical(f.track, h.track)));
    return [...fmaHits, ...byTitle, ...byArtist].take(80).toList();
  }

  static Future<String> getText(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'Mozilla/5.0 (Linux; Android 13) LocalWave';
    try {
      final res = await (await client.getUrl(uri)).close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      return await res.transform(utf8.decoder).join();
    } finally {
      client.close();
    }
  }

  /// Song search on freemusicarchive.org, matched to the albums on its
  /// Internet Archive mirror (downloadable without an FMA account).
  static Future<List<SongHit>> _fmaSongs(String query) async {
    final html = await getText(Uri.https('freemusicarchive.org', '/search', {'quicksearch': query}));
    return resolveFmaTracks(parseFmaTracks(html));
  }

  /// Songs listed on any freemusicarchive.org page (search, album, artist, song).
  static List<({String title, String artist, String album})> parseFmaTracks(String html) {
    final found = <({String title, String artist, String album})>[];
    for (final m in RegExp(r"data-track-info='([^']*)'").allMatches(html)) {
      try {
        final j = jsonDecode(m.group(1)!.replaceAll('&quot;', '"').replaceAll('&amp;', '&')) as Map<String, dynamic>;
        final url = Uri.parse(j['url'] as String? ?? '');
        final seg = url.pathSegments.where((x) => x.isNotEmpty).toList(); // music/Artist/Album/Track
        final album = seg.length >= 4 ? Uri.decodeComponent(seg[2]).replaceAll('_', ' ') : '';
        found.add((title: _str(j['title']), artist: _str(j['artistName']), album: album));
      } catch (_) {}
    }
    return found;
  }

  /// Finds FMA songs on its Internet Archive mirror (downloadable without login).
  static Future<List<SongHit>> resolveFmaTracks(List<({String title, String artist, String album})> found) async {
    final hits = <SongHit>[];
    final byAlbum = <String, List<({String title, String artist, String album})>>{};
    for (final f in found) {
      if (f.album.isEmpty) continue;
      byAlbum.putIfAbsent('${f.artist}|${f.album}', () => []).add(f);
    }
    Future<void> resolve(List<({String title, String artist, String album})> songs) async {
      final first = songs.first;
      String q(String s) => s.replaceAll(RegExp(r'[():"\[\]]'), ' ').trim();
      final body = await _get(Uri.https('archive.org', '/advancedsearch.php', {
        'q': 'collection:freemusicarchive AND title:(${q(first.album)}) AND creator:(${q(first.artist)})',
        'fl[]': ['identifier', 'title', 'creator', 'year', 'date', 'licenseurl'],
        'rows': '1',
        'output': 'json',
      })) as Map<String, dynamic>;
      final docs = (body['response'] as Map<String, dynamic>?)?['docs'] as List? ?? const [];
      if (docs.isEmpty) return;
      final d = docs.first as Map<String, dynamic>;
      final detail = await load(Release(
        id: _str(d['identifier']),
        title: _str(d['title']),
        artist: _str(d['creator']),
        year: _str(d['year']).isNotEmpty ? _str(d['year']) : _str(d['date']).split('-').first,
        license: _str(d['licenseurl']),
      ));
      for (final s in songs) {
        final want = _norm(s.title);
        final t = detail.tracks.where((t) => _norm(t.title) == want).firstOrNull ??
            detail.tracks.where((t) => _norm(t.title).contains(want) || want.contains(_norm(t.title))).firstOrNull;
        if (t != null) hits.add(SongHit(detail, t));
      }
    }

    final groups = byAlbum.values.take(15).toList();
    for (var i = 0; i < groups.length; i += 5) {
      await Future.wait(groups.skip(i).take(5).map((g) => resolve(g).timeout(const Duration(seconds: 15)).catchError((Object _) {})));
    }
    // Keep FMA's order (its best matches first).
    final order = {for (var i = 0; i < found.length; i++) _norm('${found[i].artist}|${found[i].title}'): i};
    hits.sort((a, b) => (order[_norm('${a.track.artist}|${a.track.title}')] ?? 999)
        .compareTo(order[_norm('${b.track.artist}|${b.track.title}')] ?? 999));
    return hits;
  }

  /// The songs of a release with all their file versions.
  static Future<ReleaseDetail> load(Release r) async {
    final cached = _loaded[r.id];
    if (cached != null) return cached;
    final d = await _load(r);
    if (_loaded.length > 60) _loaded.remove(_loaded.keys.first);
    return _loaded[r.id] = d;
  }

  static Future<ReleaseDetail> _load(Release r) async {
    final body = await _get(Uri.https('archive.org', '/metadata/${r.id}')) as Map<String, dynamic>;
    final meta = body['metadata'] as Map<String, dynamic>? ?? const {};
    final files = (body['files'] as List? ?? const []).cast<Map<String, dynamic>>();
    final artist = _str(meta['creator']).isNotEmpty ? _str(meta['creator']) : r.artist;
    final album = _str(meta['title']).isNotEmpty ? _str(meta['title']) : r.title;
    final subjects = (meta['subject'] is List ? (meta['subject'] as List).map(_str) : _str(meta['subject']).split(RegExp(r'[;,]')))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s.length <= 24 && !RegExp(r'^(music|free|mp3|netlabel|audio|\d+)$', caseSensitive: false).hasMatch(s))
        .toList();
    final genre = subjects.isEmpty ? '' : subjects.first[0].toUpperCase() + subjects.first.substring(1);

    String ext(String n) => n.contains('.') ? n.split('.').last.toLowerCase() : '';
    String stem(String n) => n.replaceAll(RegExp(r'(_vbr)?\.[^.]+$', caseSensitive: false), '');

    // Group every version by the original file it comes from (then by name).
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final f in files) {
      final name = _str(f['name']);
      final isOriginal = _str(f['source']) == 'original';
      final root = isOriginal ? name : _str(f['original']);
      if (root.isEmpty) continue;
      groups.putIfAbsent(stem(root), () => []).add(f);
    }

    final tracks = <ReleaseTrack>[];
    for (final g in groups.values) {
      final audio = [
        for (final f in g)
          if (_audioExt.contains(ext(_str(f['name']))))
            AudioFile(_str(f['name']), _str(f['format']), int.tryParse(_str(f['size'])) ?? 0, _length(f['length'])),
      ];
      if (audio.isEmpty) continue;
      final info = g.firstWhere((f) => _str(f['title']).isNotEmpty,
          orElse: () => g.firstWhere((f) => _str(f['source']) == 'original', orElse: () => g.first));
      final fileName = stem(_str(info['name'])).split('/').last;
      // "Artist_-_01_-_Song_Title" → "Song Title"
      final fallback = fileName.split(RegExp(r'_-_|\s-\s')).last.replaceAll('_', ' ').replaceFirst(RegExp(r'^\d+[\s.-]+'), '');
      final length = audio.map((a) => a.length).fold(Duration.zero, (a, b) => b > a ? b : a);
      if (length > Duration.zero && length < const Duration(seconds: 15)) continue; // jingles/samples
      tracks.add(ReleaseTrack(
        title: _str(info['title']).isNotEmpty ? _str(info['title']) : fallback.trim(),
        artist: _str(info['creator']).isNotEmpty
            ? _str(info['creator'])
            : (_str(info['artist']).isNotEmpty ? _str(info['artist']) : artist),
        number: int.tryParse(_str(info['track']).split('/').first) ?? 0,
        length: length,
        files: audio,
      ));
    }
    tracks.sort((a, b) {
      if (a.number != b.number && a.number > 0 && b.number > 0) return a.number.compareTo(b.number);
      return a.title.compareTo(b.title);
    });

    // Cover: an original picture (front/cover/folder preferred).
    final images = files.where((f) {
      final e = ext(_str(f['name']));
      return (e == 'jpg' || e == 'jpeg' || e == 'png') &&
          _str(f['source']) == 'original' &&
          !RegExp(r'spectrogram|thumb|_itemimage', caseSensitive: false).hasMatch(_str(f['name'])) &&
          (int.tryParse(_str(f['size'])) ?? 0) > 15000;
    }).toList()
      ..sort((a, b) {
        int rank(Map<String, dynamic> f) =>
            RegExp(r'cover|front|folder', caseSensitive: false).hasMatch(_str(f['name'])) ? 0 : 1;
        return rank(a).compareTo(rank(b));
      });

    return ReleaseDetail(
      release: r,
      album: album,
      genre: genre,
      coverFile: images.isEmpty ? null : _str(images.first['name']),
      tracks: tracks,
    );
  }
}
