import 'app_features.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../data/models/song.dart';
import 'song_store.dart';

void _log(String m) => debugPrint('[WebLyrics] $m');

/// Last connection error from Genius/Bieberpedia lookups (null after success).
String? lastWebError;

/// Small shared HTTP helper (GET → body string, or null on any failure).
Future<String?> _get(Uri uri, {String? userAgent}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await client.getUrl(uri);
    req.headers.set(HttpHeaders.userAgentHeader,
        userAgent ?? 'LocalWave music player (Android)');
    final res = await req.close().timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      _log('GET ${uri.host}${uri.path} -> ${res.statusCode}');
      await res.drain<void>();
      return null;
    }
    final body = await res.transform(utf8.decoder).join();
    lastWebError = null;
    return body;
  } catch (e) {
    _log('GET ${uri.host}${uri.path} failed: $e');
    lastWebError = e.toString();
    return null;
  } finally {
    client.close(force: true);
  }
}

String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
    .replaceAll(RegExp(r'[^a-z0-9]+'), '');

String decodeHtmlEntities(String s) => s
    .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'),
        (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)))
    .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m[1]!)))
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&');

// ═══════════════════════════════════════════════════════════════
// Genius
// ═══════════════════════════════════════════════════════════════

class GeniusHit {
  final String title;
  final String artist;
  final String url;

  /// e.g. "/songs/6326342" — used to look up the official music video.
  final String? apiPath;
  const GeniusHit(this.title, this.artist, this.url, [this.apiPath]);
}

class GeniusSource {
  static const _ua = 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36';

  static Future<List<GeniusHit>> search(String query) async {
    return const []; // not in LocalWave Player (fan-wiki / Genius text)

    final body = await _get(
      Uri.https('genius.com', '/api/search/song', {'q': query, 'per_page': '5'}),
      userAgent: _ua,
    );
    if (body == null) return [];
    try {
      final j = jsonDecode(body) as Map<String, dynamic>;
      final sections = (j['response']?['sections'] as List?) ?? const [];
      final hits = <GeniusHit>[];
      for (final s in sections) {
        for (final h in ((s as Map)['hits'] as List? ?? const [])) {
          final r = (h as Map)['result'] as Map?;
          if (r == null || r['url'] == null) continue;
          hits.add(GeniusHit(
            (r['title'] ?? '') as String,
            (r['artist_names'] ?? '') as String,
            r['url'] as String,
            r['api_path'] as String?,
          ));
        }
      }
      return hits;
    } catch (_) {
      return [];
    }
  }

  /// Best hit whose title matches the song title.
  static Future<String?> findLyrics(String title, String artist) async {
    return null; // not in LocalWave Player (fan-wiki / Genius text)

    final hits = await search('$artist $title'.trim());
    final want = _norm(title);
    final artistKey = _norm(artist);
    for (final h in hits) {
      final t = _norm(h.title);
      if (t.isEmpty || want.isEmpty) continue;
      final titleOk = t == want || t.contains(want) || want.contains(t);
      final artistOk = artistKey.isEmpty || _norm(h.artist).contains(artistKey);
      if (titleOk && artistOk) {
        final lyrics = await fetchLyrics(h.url);
        if (lyrics != null) return lyrics;
      }
    }
    return null;
  }

  /// Best hit whose title (and artist, if known) matches the song.
  static Future<GeniusHit?> bestHit(String title, String artist) async {
    return null; // not in LocalWave Player (fan-wiki / Genius text)

    final hits = await search('$artist $title'.trim());
    final want = _norm(title);
    final artistKey = _norm(artist);
    for (final h in hits) {
      final t = _norm(h.title);
      if (t.isEmpty || want.isEmpty) continue;
      final titleOk = t == want || t.contains(want) || want.contains(t);
      final artistOk = artistKey.isEmpty || _norm(h.artist).contains(artistKey);
      if (titleOk && artistOk) return h;
    }
    return null;
  }

  /// The song's "About" text on Genius (null when it has none).
  static Future<String?> description(GeniusHit hit) async {
    return null; // not in LocalWave Player (fan-wiki / Genius text)

    final path = hit.apiPath;
    if (path == null) return null;
    final body = await _get(Uri.https('genius.com', '/api$path', {'text_format': 'plain'}), userAgent: _ua);
    if (body == null) return null;
    try {
      final song = (jsonDecode(body) as Map)['response']?['song'] as Map?;
      final d = ((song?['description'] as Map?)?['plain'] as String?)?.trim();
      // Genius puts "?" for songs nobody has written about.
      return d == null || d.isEmpty || d == '?' ? null : d;
    } catch (_) {
      return null;
    }
  }

  /// YouTube id of the song's official video as listed on Genius, if any.
  static Future<String?> officialVideoId(GeniusHit hit) async {
    return null; // not in LocalWave Player (fan-wiki / Genius text)

    final path = hit.apiPath;
    if (path == null) return null;
    final body = await _get(Uri.https('genius.com', '/api$path'), userAgent: _ua);
    if (body == null) return null;
    try {
      final song = (jsonDecode(body) as Map)['response']?['song'] as Map?;
      final candidates = <String?>[
        song?['youtube_url'] as String?,
        for (final m in (song?['media'] as List? ?? const []))
          if ((m as Map)['provider'] == 'youtube') m['url'] as String?,
      ];
      for (final url in candidates) {
        final id = youtubeIdFromUrl(url);
        if (id != null) return id;
      }
    } catch (_) {}
    return null;
  }

  static String? youtubeIdFromUrl(String? url) {
    if (url == null) return null;
    final m = RegExp(r'(?:v=|youtu\.be/|/embed/)([\w-]{11})').firstMatch(url);
    return m?.group(1);
  }

  /// Scrapes the lyrics containers from a Genius song page.
  static Future<String?> fetchLyrics(String url) async {
    return null; // not in LocalWave Player (fan-wiki / Genius text)

    final html = await _get(Uri.parse(url), userAgent: _ua);
    if (html == null) return null;
    final parts = <String>[];
    var from = 0;
    const marker = 'data-lyrics-container="true"';
    while (true) {
      final at = html.indexOf(marker, from);
      if (at < 0) break;
      final open = html.lastIndexOf('<div', at);
      final end = _matchingDivEnd(html, open);
      if (open < 0 || end < 0) break;
      parts.add(html.substring(html.indexOf('>', at) + 1, end));
      from = end;
    }
    if (parts.isEmpty) return null;
    var text = parts.join('\n');
    text = _removeExcluded(text);
    text = _keepMarkings(text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n'))
        .replaceAll(RegExp(r'<[^>]+>'), '');
    text = decodeHtmlEntities(text)
        .split('\n')
        .map((l) => l.trim())
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return text.isEmpty ? null : text;
  }

  /// <i> → *x*, <b>/<strong> → **x** (who sings what on shared parts,
  /// item 12), closed and reopened at line ends so every line is balanced.
  static String _keepMarkings(String html) {
    final out = StringBuffer();
    var italic = false, bold = false;
    final re = RegExp(r'<(/?)(i|em|b|strong)\b[^>]*>|\n', caseSensitive: false);
    var last = 0;
    for (final m in re.allMatches(html)) {
      out.write(html.substring(last, m.start));
      last = m.end;
      if (m[0] == '\n') {
        if (bold) out.write('**');
        if (italic) out.write('*');
        out.write('\n');
        if (italic) out.write('*');
        if (bold) out.write('**');
        continue;
      }
      final close = m[1] == '/';
      final isBold = const {'b', 'strong'}.contains(m[2]!.toLowerCase());
      if (isBold) {
        if (bold != !close) out.write('**');
        bold = !close;
      } else {
        if (italic != !close) out.write('*');
        italic = !close;
      }
    }
    out.write(html.substring(last));
    // Lines left with only markers ("**", "* *") become empty.
    return out
        .toString()
        .split('\n')
        .map((l) => l.replaceAll('*', '').trim().isEmpty ? l.replaceAll('*', '') : l)
        .join('\n');
  }

  /// Index of the `</div>` closing the div that starts at [start].
  static int _matchingDivEnd(String html, int start) {
    if (start < 0) return -1;
    var depth = 0;
    final re = RegExp(r'<div\b|</div>');
    for (final m in re.allMatches(html, start)) {
      if (m[0] == '</div>') {
        depth--;
        if (depth == 0) return m.start;
      } else {
        depth++;
      }
    }
    return -1;
  }

  /// Drops Genius' non-lyric blocks (contributors header, ads) inside containers.
  static String _removeExcluded(String html) {
    var out = html;
    while (true) {
      final at = out.indexOf('data-exclude-from-selection="true"');
      if (at < 0) return out;
      final open = out.lastIndexOf('<div', at);
      final end = _matchingDivEnd(out, open);
      if (open < 0 || end < 0) return out;
      out = out.replaceRange(open, end + 6, '');
    }
  }
}

// ═══════════════════════════════════════════════════════════════
// Bieberpedia (justinbieber.fandom.com, MediaWiki API)
// ═══════════════════════════════════════════════════════════════

/// One version of a song on a Bieberpedia page (a tab such as "V2 (Tyga)"
/// or "Demo", or a sub-heading in the Lyrics section).
class BpVersion {
  final String name;
  final String artists;
  final String? lyrics;

  /// Lyrics with part headers and who-sings-what kept: '''bold''' → **bold**,
  /// ''italic'' → *italic* (item 12 styles each singer from these).
  final String? marked;
  final String story;
  final String? date; // released / leaked, as written
  const BpVersion({required this.name, this.artists = '', this.lyrics, this.marked, this.story = '', this.date});

  Map<String, dynamic> toJson() =>
      {'name': name, 'artists': artists, 'lyrics': lyrics, 'marked': marked, 'story': story, 'date': date};
  factory BpVersion.fromJson(Map<String, dynamic> j) => BpVersion(
        name: j['name'] as String? ?? '',
        artists: j['artists'] as String? ?? '',
        lyrics: j['lyrics'] as String?,
        marked: j['marked'] as String?,
        story: j['story'] as String? ?? '',
        date: j['date'] as String?,
      );
}

class BieberpediaInfo {
  final String pageTitle;
  final String? description;
  final String? lyrics;

  /// Full release date from the page ("released = October 22, 2015"); null
  /// when the page only gives a year or nothing.
  final DateTime? released;

  /// Every version on the page (empty or one = a single-version page).
  final List<BpVersion> versions;

  /// History that belongs to the whole page, shown under each version's own.
  final String pageStory;

  /// The version you chose for this file (null = not chosen / single).
  final String? chosen;
  const BieberpediaInfo({
    required this.pageTitle,
    this.description,
    this.lyrics,
    this.released,
    this.versions = const [],
    this.pageStory = '',
    this.chosen,
  });

  bool get multi => versions.length > 1;

  /// Lyrics with headers and singer markings (*x*, **x**) for the chosen
  /// (or only) version; null when there are none.
  String? get markedLyrics {
    final v = versions.where((v) => v.name == chosen).firstOrNull ?? (versions.length == 1 ? versions.first : null);
    return v?.marked;
  }

  /// This info as seen through one version: its lyrics, its story + the page's.
  BieberpediaInfo pick(String? name) {
    if (!multi) return this;
    final v = versions.where((v) => v.name == name).firstOrNull;
    if (v == null) {
      // Not chosen yet: no lyrics are used, the story is the shared part.
      return BieberpediaInfo(
          pageTitle: pageTitle,
          description: pageStory.isEmpty ? null : pageStory,
          released: released,
          versions: versions,
          pageStory: pageStory);
    }
    final story = [v.story, pageStory].where((s) => s.isNotEmpty).join('\n\n');
    return BieberpediaInfo(
      pageTitle: pageTitle,
      description: story.isEmpty ? null : BieberpediaSource._shorten(story, 900),
      lyrics: v.lyrics,
      released: released,
      versions: versions,
      pageStory: pageStory,
      chosen: v.name,
    );
  }

  Map<String, dynamic> toJson() => {
        'pageTitle': pageTitle,
        'description': description,
        'lyrics': lyrics,
        'released': released?.toIso8601String().substring(0, 10),
        'versions': [for (final v in versions) v.toJson()],
        'pageStory': pageStory,
      };
  factory BieberpediaInfo.fromJson(Map<String, dynamic> j) => BieberpediaInfo(
        pageTitle: j['pageTitle'] as String? ?? '',
        description: j['description'] as String?,
        lyrics: j['lyrics'] as String?,
        released: DateTime.tryParse(j['released'] as String? ?? ''),
        versions: [
          for (final v in (j['versions'] as List? ?? const [])) BpVersion.fromJson((v as Map).cast<String, dynamic>()),
        ],
        pageStory: j['pageStory'] as String? ?? '',
      );

  static const _months = ['january', 'february', 'march', 'april', 'may', 'june', 'july', 'august',
      'september', 'october', 'november', 'december'];

  /// First full date in a wikitext value: "October 22, 2015", "22 October
  /// 2015" or "2015-10-22". A year alone isn't enough.
  static DateTime? parseDate(String raw) {
    final t = raw.replaceAllMapped(RegExp(r'\[\[[^\]|]*\|([^\]]*)\]\]'), (m) => m[1]!).replaceAll(RegExp(r'[\[\]]'), '');
    final mon = _months.join('|');
    DateTime? make(int y, int m, int d) =>
        (m >= 1 && m <= 12 && d >= 1 && d <= 31 && y > 1900) ? DateTime(y, m, d) : null;
    var r = RegExp('($mon)\\s+(\\d{1,2}),?\\s+(\\d{4})', caseSensitive: false).firstMatch(t);
    if (r != null) return make(int.parse(r[3]!), _months.indexOf(r[1]!.toLowerCase()) + 1, int.parse(r[2]!));
    r = RegExp('(\\d{1,2})\\s+($mon),?\\s+(\\d{4})', caseSensitive: false).firstMatch(t);
    if (r != null) return make(int.parse(r[3]!), _months.indexOf(r[2]!.toLowerCase()) + 1, int.parse(r[1]!));
    r = RegExp(r'(\d{4})-(\d{2})-(\d{2})').firstMatch(t);
    if (r != null) return make(int.parse(r[1]!), int.parse(r[2]!), int.parse(r[3]!));
    return null;
  }
}

class BieberpediaSource {
  BieberpediaSource._();
  static final instance = BieberpediaSource._();

  static const _host = 'justinbieber.fandom.com';
  final Map<String, BieberpediaInfo?> _memory = {};
  final Map<String, Future<BieberpediaInfo?>> _inflight = {};

  /// True for Justin Bieber songs (by artist tag, or a Bieber folder).
  static bool isBieberSong(Song s) {
    return false; // LocalWave Player has no artist-specific features
    // ignore: dead_code
    final hay = '${s.artist} ${s.filePath}'.toLowerCase();
    return hay.contains('bieber') || hay.contains('biebs');
  }

  /// Your version choice per file (item 14): path → {"v": version name}.
  static final choices = SongStore('bp_version', mirror: SongStore.inBiebs('bieberpedia_versions.json'));

  /// The page as seen through the version you chose for this file.
  Future<BieberpediaInfo?> infoFor(Song song) async {
    final raw = await rawInfoFor(song);
    if (raw == null || !raw.multi) return raw;
    // Switched off: the first version, as before.
    if (!AppFeatures.isOn(Feature.bpVersions)) return raw.pick(raw.versions.first.name);
    await choices.load();
    return raw.pick((choices[song.filePath] as Map?)?['v'] as String?);
  }

  Future<void> choose(Song song, String? version) =>
      choices.put(song.filePath, version == null ? null : {'v': version});

  /// Every version, before any choice.
  Future<BieberpediaInfo?> rawInfoFor(Song song) {
    if (!isBieberSong(song)) return Future.value(null);
    if (_memory.containsKey(song.id)) return Future.value(_memory[song.id]);
    return _inflight[song.id] ??= _load(song).then((v) {
      _memory[song.id] = v;
      return v;
    }).whenComplete(() {
      // Block body on purpose: an arrow would return the removed Future, and
      // whenComplete would then wait on itself forever (deadlock).
      _inflight.remove(song.id);
    });
  }

  /// Looks up a page by song title (used by the manual search sheet).
  Future<BieberpediaInfo?> lookupTitle(String title) async =>
      (await _lookup(_cleanTitle(title, ''))).info;

  /// Tries the best-matching pages in order until one is a real song page.
  Future<({BieberpediaInfo? info, bool networkOk})> _lookup(String title) async {
    final candidates = await _findPages(title);
    if (candidates == null) return (info: null, networkOk: false);
    for (final page in candidates.take(3)) {
      final info = await _parsePage(page);
      if (info == null) return (info: null, networkOk: false);
      if (info.description != null || info.lyrics != null || info.multi) return (info: info, networkOk: true);
    }
    return (info: null, networkOk: true);
  }

  Future<File> _cacheFile(String songId) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/bieberpedia_v5/$songId.json'); // v5: + every version of the song
  }

  Future<BieberpediaInfo?> _load(Song song) async {
    // Disk cache (an empty JSON object means "looked it up, no page").
    try {
      final f = await _cacheFile(song.id);
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        if (j.isEmpty) return null;
        return BieberpediaInfo.fromJson(j);
      }
    } catch (_) {}

    final title = _cleanTitle(song.title, song.filePath);
    final result = await _lookup(title);
    final networkOk = result.networkOk;
    final info = result.info;
    _log('Bieberpedia "$title" -> ${info?.pageTitle ?? 'no page'} '
        '(lyrics: ${info?.lyrics != null}, story: ${info?.description != null})');
    if (networkOk) {
      try {
        final f = await _cacheFile(song.id);
        await f.parent.create(recursive: true);
        await f.writeAsString(jsonEncode(info?.toJson() ?? {}));
      } catch (_) {}
    }
    return info;
  }

  /// Public helpers for liner notes (item 21).
  static String plainText(String w) => _plain(w, keepLines: true);
  static Map<String, String> sectionsOf(String w) => _sections(w);

  /// Public helpers for the collection tracker (item 30).
  static String cleanTitle(Song s) => _cleanTitle(s.title, s.filePath);
  static String norm(String s) => _norm(s);

  /// Raw wikitext of any page; null when offline or missing.
  Future<String?> wikitext(String page) async {
    return null; // not in LocalWave Player (fan-wiki / Genius text)

    final body = await _get(Uri.https(_host, '/api.php', {
      'action': 'parse',
      'page': page,
      'prop': 'wikitext',
      'redirects': '1',
      'format': 'json',
      'formatversion': '2',
    }));
    if (body == null) return null;
    try {
      return (jsonDecode(body) as Map)['parse']['wikitext'] as String;
    } catch (_) {
      return null;
    }
  }

  static String _cleanTitle(String title, String path) {
    var t = title.trim();
    if (t.isEmpty || t.toLowerCase().startsWith('unknown')) {
      t = path.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'\.[^.]+$'), '');
    }
    t = t
        .replaceAll(RegExp(r'justin bieber\s*-?\s*', caseSensitive: false), '')
        // Track numbers ("01 Song", "1. Song", "1 - Song"), not titles that
        // start with a number ("2 Much", "1 Step", "10,000 Hours").
        .replaceAll(RegExp(r'^(\d{1,3}\s*[.\-_]+\s*|0\d\s+)'), '')
        .replaceAll(RegExp(r'\s*-\s*\(.*?\.com\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s(feat|ft)\.?\s.*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[(e|explicit)\]', caseSensitive: false), '')
        .trim();
    return t;
  }

  /// Candidate page titles, best first. Null on network failure.
  Future<List<String>?> _findPages(String title) async {
    final body = await _get(Uri.https(_host, '/api.php', {
      'action': 'query',
      'list': 'search',
      'srsearch': title,
      'srlimit': '8',
      'format': 'json',
    }));
    if (body == null) return null;
    try {
      final results = ((jsonDecode(body) as Map)['query']?['search'] as List?) ?? const [];
      final titles = results.map((r) => (r as Map)['title'] as String).toList();
      final want = _norm(title);
      final lower = title.toLowerCase().trim();
      // 1. exact title  2. same words, no "(Remix)"-style suffix  3. same words  4. prefix
      final ordered = <String>[
        ...titles.where((t) => t.toLowerCase().trim() == lower),
        ...titles.where((t) => _norm(t) == want && !t.contains('(')),
        ...titles.where((t) => _norm(t) == want),
        ...titles.where((t) => want.length >= 4 && _norm(t).startsWith(want)),
      ];
      return ordered.toSet().toList();
    } catch (_) {
      return const [];
    }
  }

  Future<BieberpediaInfo?> _parsePage(String page) async {
    final body = await _get(Uri.https(_host, '/api.php', {
      'action': 'parse',
      'page': page,
      'prop': 'wikitext',
      'redirects': '1',
      'format': 'json',
      'formatversion': '2',
    }));
    if (body == null) return null;
    String wikitext;
    try {
      wikitext = (jsonDecode(body) as Map)['parse']['wikitext'] as String;
    } catch (_) {
      return BieberpediaInfo(pageTitle: page);
    }
    if (!wikitext.contains('{{Song')) return BieberpediaInfo(pageTitle: page);
    return parseWikitext(page, wikitext);
  }

  /// Splits "== Heading ==" sections; the text before the first is 'intro'.
  static Map<String, String> _sections(String w) {
    final sections = <String, String>{};
    final matches = RegExp(r'^==\s*([^=].*?)\s*==\s*$', multiLine: true).allMatches(w).toList();
    sections['intro'] = matches.isEmpty ? w : w.substring(0, matches.first.start);
    for (var i = 0; i < matches.length; i++) {
      final end = i + 1 < matches.length ? matches[i + 1].start : w.length;
      sections[matches[i][1]!.toLowerCase()] = w.substring(matches[i].end, end);
    }
    return sections;
  }

  static String? _field(String w, String name) {
    final m = RegExp('^\\|\\s*$name\\s*=(.*)\$', multiLine: true).firstMatch(w);
    final v = m == null ? '' : _plain(m[1]!.replaceAll(RegExp(r'<small>.*?</small>'), ''), keepLines: true).trim();
    return v.isEmpty ? null : v.replaceAll('\n', ' ');
  }

  /// All poems of a Lyrics section → (plain, marked), or null when too short.
  static (String, String)? _poems(String section) {
    final poems = RegExp(r'<poem>([\s\S]*?)</poem>').allMatches(section).map((m) => m[1]!).toList();
    final raw = poems.isEmpty ? section : poems.join('\n\n');
    final plain = _plain(raw, keepLines: true);
    if (plain.split('\n').where((l) => l.trim().isNotEmpty).length < 4) return null;
    final marked = _plain(
        raw.replaceAll("'''", '**').replaceAllMapped(RegExp(r"''(.+?)''"), (m) => '*${m[1]}*'),
        keepLines: true);
    return (plain, marked);
  }

  static String _story(Map<String, String> s) => [
        _plain(s['intro'] ?? ''),
        _plain(s['background'] ?? ''),
      ].where((t) => t.isNotEmpty).join('\n\n');

  /// Wikitext of a song page → info with every version (tabs, or several
  /// "=== Name ===" poems under Lyrics). Public for tests.
  static BieberpediaInfo parseWikitext(String page, String wikitext) {
    final rel = RegExp(r'^\|\s*released\s*=(.*)$', multiLine: true).firstMatch(wikitext);
    final released = rel == null ? null : BieberpediaInfo.parseDate(rel[1]!);

    final versions = <BpVersion>[];
    var pageStory = '';
    final tab = RegExp(r'<tabber>([\s\S]*?)</tabber>').firstMatch(wikitext);
    if (tab != null) {
      // Tabs: "Name=" first, then "|-|Name=" for the next ones.
      for (final part in tab[1]!.split(RegExp(r'^\|-\|', multiLine: true))) {
        final head = RegExp(r'^\s*([^\n=]{1,60})=\s*\n').firstMatch(part);
        if (head == null) continue;
        final body = part.substring(head.end);
        final s = _sections(body);
        final p = s['lyrics'] == null ? null : _poems(s['lyrics']!);
        final artists = [_field(body, 'artist'), _field(body, 'feat')].whereType<String>().join(' feat. ');
        versions.add(BpVersion(
          name: head[1]!.trim(),
          artists: artists,
          lyrics: p?.$1,
          marked: p?.$2,
          story: _shorten(_story(s), 700),
          date: _field(body, 'released') ?? _field(body, 'leaked'),
        ));
      }
      final outside = wikitext.substring(0, tab.start) + wikitext.substring(tab.end);
      pageStory = _shorten(_story(_sections(outside)), 700);
    } else {
      final s = _sections(wikitext);
      pageStory = _shorten(_story(s), 700);
      final lyr = s['lyrics'] ?? '';
      // Several "=== Name ===" sub-headings, each with its own poem.
      final subs = RegExp(r'^===\s*(.*?)\s*===\s*$', multiLine: true).allMatches(lyr).toList();
      for (var i = 0; i < subs.length; i++) {
        final end = i + 1 < subs.length ? subs[i + 1].start : lyr.length;
        final chunk = lyr.substring(subs[i].end, end);
        if (!chunk.contains('<poem>')) continue;
        final p = _poems(chunk);
        if (p != null) versions.add(BpVersion(name: subs[i][1]!, lyrics: p.$1, marked: p.$2));
      }
      if (versions.length < 2) {
        versions.clear();
        final p = s['lyrics'] == null ? null : _poems(s['lyrics']!);
        return BieberpediaInfo(
          pageTitle: page,
          description: pageStory.isEmpty ? null : pageStory,
          lyrics: p?.$1,
          released: released,
          versions: p == null ? const [] : [BpVersion(name: page, lyrics: p.$1, marked: p.$2, story: pageStory)],
        );
      }
    }
    if (versions.length == 1) {
      final v = versions.first;
      final story = [v.story, pageStory].where((t) => t.isNotEmpty).join('\n\n');
      return BieberpediaInfo(
          pageTitle: page, description: story.isEmpty ? null : story, lyrics: v.lyrics, released: released, versions: versions);
    }
    return BieberpediaInfo(
      pageTitle: page,
      released: released,
      versions: versions,
      pageStory: pageStory,
    );
  }

  /// Wikitext → plain text.
  static String _plain(String w, {bool keepLines = false}) {
    var s = w;
    // Remove templates {{...}} (nested) and tables {|...|}.
    s = _stripNested(s, '{{', '}}');
    s = _stripNested(s, '{|', '|}');
    s = s
        .replaceAll(RegExp(r'</?tabber>'), '')
        .replaceAll(RegExp(r'^\s*(\|-\|)?[^\n=|]{1,30}=\s*$', multiLine: true), '');
    s = s
        .replaceAll(RegExp(r'<ref[^>]*/>'), '')
        .replaceAll(RegExp(r'<ref[^>]*>[\s\S]*?</ref>'), '')
        .replaceAll(RegExp(r'<gallery[\s\S]*?</gallery>'), '')
        .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
        .replaceAll(RegExp(r'\[\[(?:File|Image|Category):[^\]]*\]\]', caseSensitive: false), '')
        .replaceAllMapped(RegExp(r'\[\[[^\]|]*\|([^\]]*)\]\]'), (m) => m[1]!)
        .replaceAllMapped(RegExp(r'\[\[([^\]]*)\]\]'), (m) => m[1]!)
        .replaceAllMapped(RegExp(r'\[https?://\S+\s([^\]]*)\]'), (m) => m[1]!)
        .replaceAll(RegExp(r"'{2,}"), '')
        .replaceAll(RegExp(r'<br\s*/?>'), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    s = decodeHtmlEntities(s);
    final lines = s.split('\n').map((l) => l.trim());
    if (keepLines) {
      return lines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    }
    // Prose: keep paragraphs, drop list/heading leftovers.
    return lines
        .where((l) => l.isNotEmpty && !l.startsWith('*') && !l.startsWith('|') && !l.startsWith('='))
        .join('\n\n')
        .trim();
  }

  static String _stripNested(String s, String open, String close) {
    final out = StringBuffer();
    var depth = 0;
    var i = 0;
    while (i < s.length) {
      if (s.startsWith(open, i)) {
        depth++;
        i += open.length;
      } else if (depth > 0 && s.startsWith(close, i)) {
        depth--;
        i += close.length;
      } else {
        if (depth == 0) out.write(s[i]);
        i++;
      }
    }
    return out.toString();
  }

  static String _shorten(String s, int max) {
    if (s.length <= max) return s;
    final cut = s.substring(0, max);
    final dot = cut.lastIndexOf('. ');
    return dot > max * 0.5 ? cut.substring(0, dot + 1) : '${cut.trimRight()}…';
  }
}
