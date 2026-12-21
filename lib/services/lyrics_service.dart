import 'app_features.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import '../data/models/lyric_line.dart';
import '../data/models/lyrics_data.dart';
import '../data/models/song.dart';
import '../data/models/song_parts.dart';


import 'lyrics_settings.dart';
import 'native_bridge.dart';
import 'web_lyrics_sources.dart';

/// Web text minus bracket-only lines that aren't part headers
/// ("[Produced by X]", "[Instrumental]").
String _dropOtherBrackets(String text) => text
    .split('\n')
    .where((l) => !RegExp(r'^\s*\[.*\]\s*$').hasMatch(l) || PartMark.headerOf(l) != null)
    .join('\n');

/// One candidate returned by an online lyrics search.
class OnlineLyricsResult {
  final String trackName;
  final String artistName;
  final String albumName;
  final Duration duration;
  final String? syncedLyrics;
  String? plainLyrics;

  /// LRCLIB, Genius or Bieberpedia.
  final String source;

  /// Fetches the lyrics on demand (Genius pages are only loaded when previewed).
  final Future<String?> Function()? loader;

  /// Bieberpedia pages with several versions of the song: one result that
  /// opens the version picker.
  final int versions;

  OnlineLyricsResult({
    required this.trackName,
    required this.artistName,
    required this.albumName,
    required this.duration,
    this.syncedLyrics,
    this.plainLyrics,
    this.source = 'LRCLIB',
    this.loader,
    this.versions = 1,
  });

  bool get hasSynced => (syncedLyrics ?? '').trim().isNotEmpty;
  bool get hasAny => hasSynced || (plainLyrics ?? '').trim().isNotEmpty || loader != null;

  /// Loads lazily-fetched lyrics (no-op if already present).
  Future<void> ensureLoaded() async {
    if (hasSynced || (plainLyrics ?? '').isNotEmpty || loader == null) return;
    plainLyrics = await loader!();
  }

  LyricsData toLyrics() {
    if (hasSynced) {
      return LyricsData.fromText(syncedLyrics!, LyricsSource.online).copyWith(provider: source);
    }
    // Part headers ("[Chorus: X]") are kept: LyricsData moves them into
    // `parts` (item 12). Other bracket lines are dropped.
    return LyricsData.fromText(_dropOtherBrackets(plainLyrics ?? ''), LyricsSource.online).copyWith(provider: source);
  }

  factory OnlineLyricsResult.fromJson(Map<String, dynamic> j) => OnlineLyricsResult(
        trackName: (j['trackName'] ?? j['name'] ?? '') as String,
        artistName: (j['artistName'] ?? '') as String,
        albumName: (j['albumName'] ?? '') as String,
        duration: Duration(milliseconds: (((j['duration'] ?? 0) as num) * 1000).round()),
        syncedLyrics: j['syncedLyrics'] as String?,
        plainLyrics: j['plainLyrics'] as String?,
      );
}

enum SaveTarget { songFile, appStorage }

class LyricsSaveResult {
  final SaveTarget target;
  final String? error;
  const LyricsSaveResult(this.target, [this.error]);
  bool get savedToFile => target == SaveTarget.songFile;
}

/// Finds, downloads, caches and saves lyrics.
///
/// Lookup order for a song:
///   1. Lyrics embedded in the audio file's tags
///   2. A sidecar `.lrc` next to the audio file
///   3. Lyrics previously saved in app storage (older app versions / no permission)
///   4. LRCLIB online search (if enabled) — then saved into the file's tags
class LyricsService {
  LyricsService._();
  static final LyricsService instance = LyricsService._();

  final Map<String, LyricsData> _cache = {};
  final Map<String, Future<LyricsData>> _inflight = {};
  final _changes = StreamController<String>.broadcast();

  /// Emits a song id whenever that song's lyrics were changed / saved.
  Stream<String> get changes => _changes.stream;

  LyricsData? cached(String songId) => _cache[songId];

  Future<LyricsData> getLyrics(Song song, {bool allowOnline = true}) {
    final hit = _cache[song.id];
    if (hit != null) return Future.value(hit);
    // Separate in-flight lookups for offline (background) and online (opened)
    // requests, so an opened screen never receives the offline "not found".
    final key = '${song.id}|$allowOnline';
    return _inflight[key] ??= _load(song, allowOnline).whenComplete(() {
      _inflight.remove(key);
    });
  }

  /// Lyrics already saved for [song] (tag, .lrc or app storage) — no web,
  /// no memory cache. Used to build the lyrics search index.
  static Future<LyricsData?> savedOnly(Song song) async {
    try {
      final embedded = await NativeBridge.readEmbeddedLyrics(song.filePath);
      if (embedded != null && embedded.trim().isNotEmpty) return LyricsData.fromText(embedded, LyricsSource.embedded);
      final lrc = await _readSidecar(song.filePath);
      if (lrc != null) return LyricsData.fromText(lrc, LyricsSource.lrcFile);
      final stored = await _readAppStorage(song.id);
      if (stored != null) return LyricsData.fromText(stored, LyricsSource.appStorage);
    } catch (_) {}
    return null;
  }

  /// Told whenever lyrics are saved (the lyrics search index listens).
  static void Function(Song song, LyricsData data)? onSaved;

  Future<LyricsData> _load(Song song, bool allowOnline) async {
    _log('load "${song.title}" by "${song.artist}" (${song.duration.inSeconds}s) ${song.filePath}');
    // 1. Embedded tag
    final embedded = await NativeBridge.readEmbeddedLyrics(song.filePath);
    if (embedded != null && embedded.trim().isNotEmpty) {
      _log('found embedded lyrics');
      return _cache[song.id] = LyricsData.fromText(embedded, LyricsSource.embedded);
    }

    // 2. Sidecar .lrc
    final lrc = await _readSidecar(song.filePath);
    if (lrc != null) {
      return _cache[song.id] = LyricsData.fromText(lrc, LyricsSource.lrcFile);
    }

    // 3. App storage (also migrates into the file when possible)
    final stored = await _readAppStorage(song.id);
    if (stored != null) {
      final data = LyricsData.fromText(stored, LyricsSource.appStorage);
      _cache[song.id] = data;
      if (await hasFileWriteAccess()) {
        unawaited(save(song, data, requestPermission: false));
      }
      return data;
    }

    // 4. Online
    final settings = LyricsSettingsNotifier.instance.current;
    _log('no local lyrics; online=$allowOnline autoFetch=${settings.autoFetch}');
    if (allowOnline && settings.autoFetch) {
      _networkProblem = false;
      final found = await fetchBestMatch(song);
      _log('online result: ${found == null ? 'none' : '${found.lines.length} lines, synced=${found.synced}'}');
      if (found != null && found.isNotEmpty) {
        _cache[song.id] = found;
        if (settings.autoSaveToFile) {
          // Embeds into the file when permission is already granted,
          // otherwise keeps a copy in app storage until the user saves it.
          await save(song, found, requestPermission: false);
          return _cache[song.id]!;
        }
        return found;
      }
    }

    // Didn't look online (data saver / background): don't remember "no lyrics".
    if (!allowOnline || !settings.autoFetch) return LyricsData.empty;
    // Rate-limited / offline: don't remember "no lyrics", retry next time.
    if (_networkProblem) return LyricsData.empty;
    // Genuinely not found: remember for this session only.
    return _cache[song.id] = LyricsData.empty;
  }

  /// Forgets cached lyrics for a song (e.g. to retry an online search).
  void invalidate(String songId) => _cache.remove(songId);

  // ─── Saving ────────────────────────────────────────────────────

  /// Whether the app may modify audio files directly.
  Future<bool> hasFileWriteAccess() async {
    if (!Platform.isAndroid) return false;
    final sdk = await NativeBridge.sdkInt();
    if (sdk >= 30) return Permission.manageExternalStorage.isGranted;
    return Permission.storage.isGranted;
  }

  /// Asks for "All files access" (Android 11+) or storage permission.
  Future<bool> requestFileWriteAccess() async {
    if (!Platform.isAndroid) return false;
    final sdk = await NativeBridge.sdkInt();
    if (sdk >= 30) {
      return (await Permission.manageExternalStorage.request()).isGranted;
    }
    return (await Permission.storage.request()).isGranted;
  }

  /// Saves lyrics into the song file's metadata. Falls back to app storage
  /// if the file can't be written (no permission / unsupported format).
  Future<LyricsSaveResult> save(
    Song song,
    LyricsData data, {
    bool requestPermission = true,
  }) async {
    data = await _keepManualParts(song, data);
    final text = data.toText().trim();
    String? error;
    onSaved?.call(song, data);

    var canWrite = await hasFileWriteAccess();
    if (!canWrite && requestPermission) {
      canWrite = await requestFileWriteAccess();
    }

    if (canWrite) {
      try {
        await NativeBridge.writeEmbeddedLyrics(song.filePath, text);
        await _deleteAppStorage(song.id);
        _cache[song.id] = text.isEmpty
            ? LyricsData.empty
            : data.copyWith(source: LyricsSource.embedded);
        _changes.add(song.id);
        return const LyricsSaveResult(SaveTarget.songFile);
      } on PlatformException catch (e) {
        error = e.message ?? e.code;
        _log('write tag failed: $error');
      } catch (e) {
        error = e.toString();
      }
    } else {
      error = 'No permission to modify music files';
    }

    // Fallback: app private storage.
    await _writeAppStorage(song.id, text);
    _cache[song.id] = text.isEmpty
        ? LyricsData.empty
        : data.copyWith(source: LyricsSource.appStorage);
    _changes.add(song.id);
    return LyricsSaveResult(SaveTarget.appStorage, error);
  }

  /// New lyrics without the "manual parts" flag (a fetch, auto-sync) keep
  /// the parts you set by hand: they're copied over by line text.
  Future<LyricsData> _keepManualParts(Song song, LyricsData data) async {
    // 'manual' = set by hand now, 'web' = you chose the web parts.
    if (data.meta['parts'] != null || data.isEmpty) return data;
    final old = await savedOnly(song);
    if (old == null || old.meta['parts'] != 'manual' || old.parts.isEmpty) return data;
    final buf = StringBuffer();
    final at = {for (final p in old.parts) p.index: p.label};
    for (var i = 0; i < old.lines.length; i++) {
      if (at[i] != null) buf.writeln('[${at[i]}]');
      buf.writeln(old.lines[i].text);
    }
    final parts = SongParts.transfer([for (final l in data.lines) l.text], buf.toString());
    if (parts == null) return data;
    return data.copyWith(parts: parts).withMeta('parts', 'manual');
  }

  /// Removes lyrics from the song file and app storage.
  Future<LyricsSaveResult> delete(Song song) async {
    return save(song, LyricsData.empty);
  }

  // ─── Online (LRCLIB) ───────────────────────────────────────────

  static const _host = 'lrclib.net';

  /// Finds lyrics online. Synced (LRCLIB) wins; otherwise plain lyrics from
  /// Bieberpedia (Justin Bieber songs), then Genius, then LRCLIB plain.
  Future<LyricsData?> fetchBestMatch(Song song) async {
    final lrclib = await _fetchLrclib(song);
    if (lrclib != null && lrclib.synced) return lrclib.copyWith(provider: 'LRCLIB');

    if (BieberpediaSource.isBieberSong(song)) {
      final info = await BieberpediaSource.instance.infoFor(song);
      if (info?.lyrics != null) {
        _log('using Bieberpedia lyrics (${info!.pageTitle})');
        return _plainFromWeb(info.markedLyrics ?? info.lyrics!, 'Bieberpedia');
      }
    }

    final title = cleanTitle(song.title, song.filePath);
    final artist = cleanArtist(song.artist);
    final genius = await GeniusSource.findLyrics(title, artist);
    if (genius != null) {
      _log('using Genius lyrics');
      return _plainFromWeb(genius, 'Genius');
    }

    return lrclib?.copyWith(provider: 'LRCLIB');
  }

  /// Plain web lyrics; "[Chorus: X]" headers become song parts (item 12).
  static LyricsData _plainFromWeb(String text, String provider) =>
      LyricsData.fromText(_dropOtherBrackets(text), LyricsSource.online).copyWith(provider: provider);

  /// LRCLIB lookup, preferring synced lyrics whose duration is within a few
  /// seconds of the song.
  Future<LyricsData?> _fetchLrclib(Song song) async {
    final title = cleanTitle(song.title, song.filePath);
    final artist = cleanArtist(song.artist);
    final secs = song.duration.inSeconds;
    _log('search title="$title" artist="$artist" secs=$secs');

    // Exact lookup first.
    if (artist.isNotEmpty && secs > 0) {
      final exact = await _getJson('/api/get', {
        'track_name': title,
        'artist_name': artist,
        if (!_isUnknown(song.album)) 'album_name': song.album,
        'duration': '$secs',
      });
      if (exact is Map<String, dynamic>) {
        final r = OnlineLyricsResult.fromJson(exact);
        if (r.hasAny) return _matchToSong(r, song);
      }
    }

    final results = await search(title: title, artist: artist);
    final best = pickBest(results, song.duration);
    return best == null ? null : _matchToSong(best, song);
  }

  /// Synced lyrics are timed for ONE specific recording. If this file's length
  /// differs (an edit, extended or sped-up version, a leak), those timings
  /// would drift, so keep only the words and let the user sync them.
  LyricsData _matchToSong(OnlineLyricsResult r, Song song) {
    final data = r.toLyrics();
    if (!data.synced) return data;
    final known = r.duration > Duration.zero && song.duration > Duration.zero;
    final diff = (r.duration - song.duration).inMilliseconds.abs();
    if (known && diff <= 2000) return data;
    _log('synced lyrics are for a ${r.duration.inSeconds}s recording, this file is '
        '${song.duration.inSeconds}s → using them unsynced');
    final keep = [for (var i = 0; i < data.lines.length; i++) if (data.lines[i].text.trim().isNotEmpty) i];
    return LyricsData(
      lines: [for (final i in keep) LyricLine(timestamp: Duration.zero, text: data.lines[i].text)],
      synced: false,
      source: data.source,
      provider: data.provider,
      parts: [
        for (final p in data.parts)
          if (keep.indexWhere((i) => i >= p.index) >= 0) p.at(keep.indexWhere((i) => i >= p.index)),
      ],
    );
  }

  /// Searches LRCLIB, Genius and (for Justin Bieber) Bieberpedia together.
  Future<List<OnlineLyricsResult>> searchAll({required String title, required String artist}) async {
    final isBieber = artist.toLowerCase().contains('bieber');
    final results = await Future.wait([
      search(title: title, artist: artist),
      _geniusResults('$artist $title'.trim()),
      if (isBieber) _bieberpediaResults(title) else Future.value(<OnlineLyricsResult>[]),
    ]);
    // Bieberpedia first for Bieber songs, then LRCLIB, then Genius.
    return [...results[2], ...results[0], ...results[1]];
  }

  Future<List<OnlineLyricsResult>> _geniusResults(String query) async {
    final hits = await GeniusSource.search(query);
    return [
      for (final h in hits.take(5))
        OnlineLyricsResult(
          trackName: h.title,
          artistName: h.artist,
          albumName: '',
          duration: Duration.zero,
          source: 'Genius',
          loader: () => GeniusSource.fetchLyrics(h.url),
        ),
    ];
  }

  Future<List<OnlineLyricsResult>> _bieberpediaResults(String title) async {
    var info = await BieberpediaSource.instance.lookupTitle(title);
    if (info != null && info.multi && !AppFeatures.isOn(Feature.bpVersions)) {
      info = info.pick(info.versions.first.name);
    }
    if (info != null && info.multi) {
      return [
        OnlineLyricsResult(
          trackName: '${info.pageTitle} · ${info.versions.length} versions',
          artistName: 'Justin Bieber',
          albumName: '',
          duration: Duration.zero,
          source: 'Bieberpedia',
          versions: info.versions.length,
        ),
      ];
    }
    if (info?.lyrics == null) return [];
    return [
      OnlineLyricsResult(
        trackName: info!.pageTitle,
        artistName: 'Justin Bieber',
        albumName: '',
        duration: Duration.zero,
        plainLyrics: info.markedLyrics ?? info.lyrics,
        source: 'Bieberpedia',
      ),
    ];
  }

  /// Free-text / structured search on LRCLIB.
  Future<List<OnlineLyricsResult>> search({String? title, String? artist, String? query}) async {
    final params = <String, String>{};
    if (query != null && query.trim().isNotEmpty) {
      params['q'] = query.trim();
    } else {
      if (title != null && title.isNotEmpty) params['track_name'] = title;
      if (artist != null && artist.isNotEmpty) params['artist_name'] = artist;
    }
    if (params.isEmpty) return [];

    var json = await _getJson('/api/search', params);
    if ((json is! List || json.isEmpty) && params.containsKey('artist_name') && title != null) {
      // Retry with a looser query.
      json = await _getJson('/api/search', {'q': '$title ${artist ?? ''}'.trim()});
    }
    if (json is! List) return [];
    return json
        .whereType<Map<String, dynamic>>()
        .map(OnlineLyricsResult.fromJson)
        .where((r) => r.hasAny)
        .toList();
  }

  OnlineLyricsResult? pickBest(List<OnlineLyricsResult> results, Duration songDuration) {
    if (results.isEmpty) return null;
    int score(OnlineLyricsResult r) {
      var s = 0;
      if (r.hasSynced) s += 100;
      if (songDuration > Duration.zero && r.duration > Duration.zero) {
        final diff = (r.duration - songDuration).inSeconds.abs();
        if (diff <= 2) {
          s += 60;
        } else if (diff <= 5) {
          s += 40;
        } else if (diff <= 15) {
          s += 10;
        } else {
          s -= 50;
        }
      }
      return s;
    }

    final sorted = [...results]..sort((a, b) => score(b).compareTo(score(a)));
    return score(sorted.first) > -50 ? sorted.first : null;
  }

  Future<dynamic> _getJson(String path, Map<String, String> params) async {
    // Wait for our turn so requests never pile up.
    final previous = _httpQueue;
    final release = Completer<void>();
    _httpQueue = release.future;
    await previous;

    if (_cooldownUntil != null && DateTime.now().isBefore(_cooldownUntil!)) {
      _networkProblem = true;
      release.complete();
      return null;
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.https(_host, path, params));
      req.headers.set(HttpHeaders.userAgentHeader, 'LocalWave music player (Android)');
      final res = await req.close().timeout(const Duration(seconds: 12));
      _log('GET $path $params -> ${res.statusCode}');
      if (res.statusCode == 429) {
        _networkProblem = true;
        _cooldownUntil = DateTime.now().add(const Duration(seconds: 30));
      }
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      final body = await res.transform(utf8.decoder).join();
      lastNetworkError = null;
      return jsonDecode(body);
    } catch (e) {
      _log('GET $path failed: $e');
      _networkProblem = true;
      lastNetworkError = e.toString();
      return null;
    } finally {
      client.close(force: true);
      release.complete();
    }
  }

  /// Last connection error (null after a successful request) — shown to the
  /// user so "no internet access" isn't mistaken for "no lyrics found".
  static String? lastNetworkError;

  /// Set when the last online lookup failed for network/rate-limit reasons.
  bool _networkProblem = false;
  DateTime? _cooldownUntil;

  /// Serializes HTTP requests: at most one in flight at a time.
  Future<void> _httpQueue = Future.value();

  // ─── Helpers ───────────────────────────────────────────────────

  static void _log(String msg) => debugPrint('[Lyrics] $msg');


  static bool _isUnknown(String s) {
    final l = s.trim().toLowerCase();
    return l.isEmpty || l == '<unknown>' || l.startsWith('unknown');
  }

  /// Strips "(Official Video)", "[Lyrics]", "feat. X", track numbers, etc.
  static String cleanTitle(String title, String filePath) {
    var t = title.trim();
    if (_isUnknown(t)) {
      t = filePath.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'\.[^.]+$'), '');
    }
    // "Artist - Title" filenames
    if (t.contains(' - ')) {
      final parts = t.split(' - ');
      t = parts.sublist(1).join(' - ');
    }
    t = t
        .replaceAll(RegExp(r'^\d{1,3}[\s.\-_]+'), '')
        .replaceAll(
            RegExp(r'[\(\[][^\)\]]*(official|video|audio|lyric|lyrics|visualizer|hd|hq|remaster|explicit|clean)[^\)\]]*[\)\]]',
                caseSensitive: false),
            '')
        .replaceAll(RegExp(r'\s(feat|ft)\.?\s.*$', caseSensitive: false), '')
        .replaceAll('_', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return t;
  }

  static String cleanArtist(String artist) {
    if (_isUnknown(artist)) return '';
    return artist
        .split(RegExp(r'\s*(,|&|;| x | feat\.? | ft\.? )\s*', caseSensitive: false))
        .first
        .trim();
  }

  static Future<String?> _readSidecar(String audioPath) async {
    final base = audioPath.replaceAll(RegExp(r'\.[^.\\/]+$'), '');
    for (final ext in const ['.lrc', '.LRC']) {
      try {
        final f = File('$base$ext');
        if (await f.exists()) {
          final s = await f.readAsString();
          if (s.trim().isNotEmpty) return s;
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<File> _appFile(String songId) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/lyrics/$songId.lrc');
  }

  static Future<String?> _readAppStorage(String songId) async {
    try {
      final f = await _appFile(songId);
      if (await f.exists()) {
        final s = await f.readAsString();
        if (s.trim().isNotEmpty) return s;
      }
    } catch (_) {}
    return null;
  }

  static Future<void> _writeAppStorage(String songId, String text) async {
    final f = await _appFile(songId);
    if (text.isEmpty) {
      if (await f.exists()) await f.delete();
      return;
    }
    await f.parent.create(recursive: true);
    await f.writeAsString(text);
  }

  static Future<void> _deleteAppStorage(String songId) async {
    try {
      final f = await _appFile(songId);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
