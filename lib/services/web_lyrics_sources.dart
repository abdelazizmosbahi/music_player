import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../data/models/song.dart';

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

  /// YouTube id of the song's official video as listed on Genius, if any.
  static Future<String?> officialVideoId(GeniusHit hit) async {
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
    text = text
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    text = decodeHtmlEntities(text)
        .split('\n')
        .map((l) => l.trim())
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return text.isEmpty ? null : text;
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

class BieberpediaInfo {
  final String pageTitle;
  final String? description;
  final String? lyrics;

  /// Full release date from the page ("released = October 22, 2015"); null
  /// when the page only gives a year or nothing.
  final DateTime? released;
  const BieberpediaInfo({required this.pageTitle, this.description, this.lyrics, this.released});

  Map<String, dynamic> toJson() => {
        'pageTitle': pageTitle,
        'description': description,
        'lyrics': lyrics,
        'released': released?.toIso8601String().substring(0, 10),
      };
  factory BieberpediaInfo.fromJson(Map<String, dynamic> j) => BieberpediaInfo(
        pageTitle: j['pageTitle'] as String? ?? '',
        description: j['description'] as String?,
        lyrics: j['lyrics'] as String?,
        released: DateTime.tryParse(j['released'] as String? ?? ''),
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
    final hay = '${s.artist} ${s.filePath}'.toLowerCase();
    return hay.contains('bieber') || hay.contains('biebs');
  }

  Future<BieberpediaInfo?> infoFor(Song song) {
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
      if (info.description != null || info.lyrics != null) return (info: info, networkOk: true);
    }
    return (info: null, networkOk: true);
  }

  Future<File> _cacheFile(String songId) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/bieberpedia_v4/$songId.json'); // v4: + release date, numbered titles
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

    // Split "== Heading ==" sections.
    final sections = <String, String>{};
    final headingRe = RegExp(r'^==\s*([^=].*?)\s*==\s*$', multiLine: true);
    final matches = headingRe.allMatches(wikitext).toList();
    final intro = matches.isEmpty ? wikitext : wikitext.substring(0, matches.first.start);
    for (var i = 0; i < matches.length; i++) {
      final end = i + 1 < matches.length ? matches[i + 1].start : wikitext.length;
      sections[matches[i][1]!.toLowerCase()] = wikitext.substring(matches[i].end, end);
    }

    final rel = RegExp(r'^\|\s*released\s*=(.*)$', multiLine: true).firstMatch(wikitext);
    final released = rel == null ? null : BieberpediaInfo.parseDate(rel[1]!);

    final introText = _plain(intro);
    final background = _plain(sections['background'] ?? '');
    final description = _shorten([introText, background].where((s) => s.isNotEmpty).join('\n\n'), 700);

    String? lyrics;
    final lyricsSection = sections['lyrics'];
    if (lyricsSection != null) {
      final poem = RegExp(r'<poem>([\s\S]*?)</poem>').firstMatch(lyricsSection);
      final raw = poem != null ? poem[1]! : lyricsSection;
      final cleaned = _plain(raw, keepLines: true);
      if (cleaned.split('\n').where((l) => l.trim().isNotEmpty).length >= 4) lyrics = cleaned;
    }

    return BieberpediaInfo(
      pageTitle: page,
      description: description.isEmpty ? null : description,
      lyrics: lyrics,
      released: released,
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
