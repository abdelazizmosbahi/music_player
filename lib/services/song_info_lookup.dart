import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/models/song.dart';

/// One online match for a song.
class SongMatch {
  final String title, artist, album, genre, artworkUrl, source;
  final int year;
  final Duration? duration;
  final int? deezerAlbumId; // Deezer gives year/genre on the album page
  const SongMatch({
    required this.title,
    required this.artist,
    required this.album,
    required this.genre,
    required this.year,
    required this.artworkUrl,
    required this.source,
    this.duration,
    this.deezerAlbumId,
  });

  SongMatch withAlbumInfo({int? year, String? genre}) => SongMatch(
        title: title,
        artist: artist,
        album: album,
        genre: genre ?? this.genre,
        year: year ?? this.year,
        artworkUrl: artworkUrl,
        source: source,
        duration: duration,
      );
}

/// Finds official song info (title, artist, album, year, genre, cover) for
/// songs downloaded with a YouTube-style name and no tags.
class SongInfoLookup {
  SongInfoLookup._();

  static bool _unknown(String s) {
    final t = s.trim().toLowerCase();
    return t.isEmpty || t == '<unknown>' || t.startsWith('unknown');
  }

  static final _junk = RegExp(
    r'official|lyric|video|visuali[sz]er|\bmv\b|\bhd\b|\bhq\b|\b4k\b|1080p|720p|\baudio\b|y2mate|ytmp3|savefrom|'
    r'\byoutube\b|\[|\]|\|',
    caseSensitive: false,
  );

  /// True for songs that look like a raw download: no artist, no real album,
  /// or a video-style title.
  static bool needsFix(Song song) {
    if (_unknown(song.artist)) return true;
    if (_junk.hasMatch(song.title)) return true;
    final folder = song.filePath.split('/').reversed.skip(1).firstOrNull ?? '';
    return _unknown(song.album) || song.album.toLowerCase() == folder.toLowerCase();
  }

  /// "Artist - Title (Official Video) [HD]" → (artist, title) for searching.
  static (String artist, String title) guess(Song song) {
    String clean(String s) {
      var t = s.replaceAll('_', ' ');
      t = t.replaceAll(RegExp(r'\.(mp3|m4a|flac|wav|ogg|opus|aac|webm)$', caseSensitive: false), '');
      t = t.replaceAll(RegExp(r'^\s*\S+\.(com|net|org|io|cc|to|me)\s*[-_]\s*', caseSensitive: false), '');
      t = t.replaceAll(RegExp(r'[(\[{【][^)\]}】]*[)\]}】]'), ' '); // every bracket: (Official Video), [HD], (feat. X)…
      t = t.replaceAll(RegExp(r'\s[|｜/]{1,2}\s.*$'), ' ');
      t = t.replaceAll(
          RegExp(r'\b(official\s+(music\s+)?video|official\s+audio|lyrics?\s+video|lyrics|visuali[sz]er)\b',
              caseSensitive: false),
          ' ');
      t = t.replaceAll(RegExp(r'\s+(ft|feat|featuring)\.?\s.*$', caseSensitive: false), ' ');
      t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
      return t.replaceAll(RegExp(r'^[-–—\s]+|[-–—\s]+$'), '');
    }

    final title = clean(song.title);
    if (!_unknown(song.artist)) return (clean(song.artist), title);
    final parts = title.split(RegExp(r'\s+[-–—]\s+'));
    if (parts.length >= 2) return (parts.first.trim(), parts.sublist(1).join(' ').trim());
    return ('', title);
  }

  static Future<dynamic> _get(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      return jsonDecode(await res.transform(utf8.decoder).join());
    } finally {
      client.close();
    }
  }

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9؀-ۿ]+'), ' ').trim();

  static double _score(SongMatch m, String artist, String title, Duration songLength) {
    final want = _norm('$artist $title').split(' ').where((w) => w.isNotEmpty).toSet();
    final got = _norm('${m.artist} ${m.title}').split(' ').where((w) => w.isNotEmpty).toSet();
    if (want.isEmpty) return 0;
    var score = want.intersection(got).length / want.length;
    if (artist.isNotEmpty && _norm(m.artist).contains(_norm(artist).split(' ').first)) score += 0.3;
    final cover = RegExp(r'karaoke|tribute|instrumental|cover|made famous|8-bit|lullaby', caseSensitive: false);
    if (cover.hasMatch('${m.title} ${m.artist} ${m.album}') && !cover.hasMatch(title)) score -= 0.6;
    if (m.duration != null && songLength.inSeconds > 20) {
      final diff = (m.duration!.inSeconds - songLength.inSeconds).abs();
      score += diff <= 5 ? 0.3 : (diff <= 15 ? 0.1 : -0.2);
    }
    return score;
  }

  /// Best matches first. Throws on network problems.
  static Future<List<SongMatch>> search(Song song, {String? query}) async {
    final (artist, title) = guess(song);
    final q = (query ?? '$artist $title').trim();
    if (q.isEmpty) return [];
    final results = <SongMatch>[];
    Object? error;

    try {
      final body = await _get(Uri.https('itunes.apple.com', '/search',
          {'term': q, 'media': 'music', 'entity': 'song', 'limit': '10'})) as Map<String, dynamic>;
      for (final r in (body['results'] as List? ?? const [])) {
        final m = r as Map<String, dynamic>;
        final art = (m['artworkUrl100'] as String? ?? '').replaceAll('100x100bb', '1000x1000bb');
        results.add(SongMatch(
          title: m['trackName'] as String? ?? '',
          artist: m['artistName'] as String? ?? '',
          album: (m['collectionName'] as String? ?? '').replaceAll(RegExp(r'\s+-\s+Single$'), ''),
          genre: m['primaryGenreName'] as String? ?? '',
          year: int.tryParse((m['releaseDate'] as String? ?? '').split('-').first) ?? 0,
          artworkUrl: art,
          source: 'Apple Music',
          duration: m['trackTimeMillis'] is int ? Duration(milliseconds: m['trackTimeMillis'] as int) : null,
        ));
      }
    } catch (e) {
      error = e;
    }

    try {
      final body = await _get(Uri.https('api.deezer.com', '/search', {'q': q, 'limit': '8'})) as Map<String, dynamic>;
      for (final r in (body['data'] as List? ?? const [])) {
        final m = r as Map<String, dynamic>;
        final album = m['album'] as Map<String, dynamic>? ?? const {};
        results.add(SongMatch(
          title: m['title'] as String? ?? '',
          artist: (m['artist'] as Map<String, dynamic>?)?['name'] as String? ?? '',
          album: album['title'] as String? ?? '',
          genre: '',
          year: 0,
          artworkUrl: album['cover_xl'] as String? ?? album['cover_big'] as String? ?? '',
          source: 'Deezer',
          duration: m['duration'] is int ? Duration(seconds: m['duration'] as int) : null,
          deezerAlbumId: album['id'] as int?,
        ));
      }
    } catch (e) {
      error ??= e;
    }

    if (results.isEmpty && error != null) throw error;
    // Best first; drop duplicates (same song on both services).
    final scored = [for (final m in results) (m, _score(m, artist, title, song.duration))]
      ..sort((a, b) => b.$2.compareTo(a.$2));
    final seen = <String>{};
    return [
      for (final (m, _) in scored)
        if (m.title.isNotEmpty && seen.add('${_norm(m.artist)}|${_norm(m.title)}')) m,
    ].take(8).toList();
  }

  /// Fills in year/genre for Deezer matches (they live on the album page).
  static Future<SongMatch> complete(SongMatch m) async {
    if (m.deezerAlbumId == null) return m;
    try {
      final a = await _get(Uri.https('api.deezer.com', '/album/${m.deezerAlbumId}')) as Map<String, dynamic>;
      final genres = (a['genres'] as Map<String, dynamic>?)?['data'] as List? ?? const [];
      return m.withAlbumInfo(
        year: int.tryParse((a['release_date'] as String? ?? '').split('-').first),
        genre: genres.isEmpty ? null : (genres.first as Map<String, dynamic>)['name'] as String?,
      );
    } catch (_) {
      return m;
    }
  }

  /// Downloads the cover to a temporary file.
  static Future<String?> downloadArtwork(String url) async {
    if (url.isEmpty) return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final res = await (await client.getUrl(Uri.parse(url))).close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return null;
      final bytes = <int>[];
      await for (final chunk in res) {
        bytes.addAll(chunk);
      }
      final f = File('${(await getTemporaryDirectory()).path}/cover_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await f.writeAsBytes(bytes);
      return f.path;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  // ── When to offer the fix ──────────────────────────────────
  static const _offerKey = 'offer_fix_song_info';
  static const _skipKey = 'fix_info_never_ask';
  static final Set<String> _askedThisSession = {};

  static Future<bool> offerEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_offerKey) ?? true;

  static Future<void> setOfferEnabled(bool v) async =>
      (await SharedPreferences.getInstance()).setBool(_offerKey, v);

  /// Whether to pop up "Fix song info?" for this song now.
  static Future<bool> shouldOffer(Song song) async {
    if (song.id.isEmpty || _askedThisSession.contains(song.id) || !needsFix(song)) return false;
    final p = await SharedPreferences.getInstance();
    if (!(p.getBool(_offerKey) ?? true)) return false;
    return !(p.getStringList(_skipKey) ?? const []).contains(song.id);
  }

  static void markAsked(String id) => _askedThisSession.add(id);

  static Future<void> neverAsk(String id) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_skipKey, {...?p.getStringList(_skipKey), id}.toList());
  }
}
