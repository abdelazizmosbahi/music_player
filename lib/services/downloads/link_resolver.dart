import 'dart:convert';
import 'dart:io';
import 'free_music_sources.dart';

/// An audio file found behind a pasted link.
class PageAudio {
  final String url, title, artist, ext;
  const PageAudio({required this.url, required this.title, required this.artist, required this.ext});
}

/// What a pasted link leads to.
class LinkResult {
  final String pageTitle;
  final List<PageAudio> files; // audio files linked from a web page (or the link itself)
  final Release? archiveRelease; // an archive.org album page
  final List<SongHit> fmaHits; // a freemusicarchive.org page
  const LinkResult({this.pageTitle = '', this.files = const [], this.archiveRelease, this.fmaHits = const []});

  bool get isEmpty => files.isEmpty && archiveRelease == null && fmaHits.isEmpty;
}

class LinkResolver {
  LinkResolver._();

  static const audioExt = {'mp3', 'm4a', 'flac', 'ogg', 'opus', 'wav', 'aac', 'oga', 'weba'};

  static bool isYouTube(Uri u) {
    final h = u.host.toLowerCase();
    return h == 'youtu.be' || h.endsWith('youtube.com') || h.endsWith('youtube-nocookie.com');
  }

  static String? _ext(Uri u) {
    final last = u.pathSegments.isEmpty ? '' : u.pathSegments.last.toLowerCase();
    final dot = last.lastIndexOf('.');
    if (dot < 0) return null;
    final e = last.substring(dot + 1);
    return audioExt.contains(e) ? e : null;
  }

  static String _decode(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#039;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ')
      .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)));

  static String _text(String html) =>
      _decode(html.replaceAll(RegExp(r'<[^>]*>'), ' ')).replaceAll(RegExp(r'\s+'), ' ').trim();

  /// "Artist - Title" (or just a title) from a file name or link text.
  static (String artist, String title) _split(String name) {
    var n = name.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    n = n.replaceFirst(RegExp(r'\.(mp3|m4a|flac|ogg|opus|wav|aac)$', caseSensitive: false), '');
    String noNumber(String x) => x.replaceFirst(RegExp(r'^\d{1,3}(\s*[.\-–—)]\s*|\s+)'), '').trim(); // "01 - "
    n = noNumber(n);
    final parts = n.split(RegExp(r'\s+[-–—]\s+')).map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    // "Artist - 01 - Title"
    if (parts.length >= 3 && RegExp(r'^\d{1,3}$').hasMatch(parts[1])) parts.removeAt(1);
    if (parts.length >= 2) return (parts.first, noNumber(parts.sublist(1).join(' - ')));
    return ('', n);
  }

  static Future<LinkResult> resolve(String input) async {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
      throw 'That is not a valid link';
    }
    if (isYouTube(uri)) {
      throw "YouTube links can't be downloaded: YouTube doesn't allow saving its audio, and most of its "
          'music is copyrighted. Search for the song in Downloads instead, or paste a page that offers the file.';
    }
    final host = uri.host.toLowerCase();

    // archive.org album/concert page → its own page in the app.
    if (host.endsWith('archive.org')) {
      final seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (seg.length >= 2 && (seg[0] == 'details' || seg[0] == 'download') && _ext(uri) == null) {
        final r = Release(id: seg[1], title: seg[1], artist: '', year: '', license: '');
        final d = await FreeMusicCatalog.load(r);
        return LinkResult(
          pageTitle: d.album,
          archiveRelease: Release(id: r.id, title: d.album, artist: d.tracks.firstOrNull?.artist ?? '', year: '', license: ''),
        );
      }
    }

    // A direct audio link.
    final directExt = _ext(uri);
    if (directExt != null) {
      final (a, t) = _split(Uri.decodeComponent(uri.pathSegments.last).replaceAll(RegExp(r'\.[^.]+$'), ''));
      return LinkResult(files: [PageAudio(url: uri.toString(), title: t, artist: a, ext: directExt)]);
    }

    // Anything else: open the page and see what it is.
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..userAgent = 'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36';
    try {
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 25));
      if (res.statusCode >= 400) throw 'The page answered ${res.statusCode}';
      final type = res.headers.contentType?.mimeType ?? '';
      final finalUri = res.redirects.isEmpty ? uri : uri.resolveUri(res.redirects.last.location);
      if (type.startsWith('audio/')) {
        await res.drain<void>().catchError((_) {});
        final name = finalUri.pathSegments.isEmpty ? 'Song' : Uri.decodeComponent(finalUri.pathSegments.last);
        final (a, t) = _split(name.replaceAll(RegExp(r'\.[^.]+$'), ''));
        final ext = type.contains('mpeg') ? 'mp3' : (type.split('/').last.replaceAll('x-', ''));
        return LinkResult(files: [PageAudio(url: finalUri.toString(), title: t, artist: a, ext: ext)]);
      }
      final html = await res.transform(const Utf8Decoder(allowMalformed: true)).join();
      final title = _text(RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false).firstMatch(html)?.group(1) ?? '');

      if (host.endsWith('freemusicarchive.org')) {
        final hits = await FreeMusicCatalog.resolveFmaTracks(FreeMusicCatalog.parseFmaTracks(html));
        if (hits.isNotEmpty) return LinkResult(pageTitle: title, fmaHits: hits);
      }
      return LinkResult(pageTitle: title, files: scrape(html, finalUri));
    } on SocketException {
      throw 'No internet connection, or the site could not be reached';
    } finally {
      client.close(force: true);
    }
  }

  /// Every audio file linked from an HTML page, with the best name we can find.
  static List<PageAudio> scrape(String html, Uri base) {
    final out = <String, PageAudio>{};
    void add(String raw, String label) {
      var link = _decode(raw.trim()).replaceAll(r'\/', '/');
      if (link.isEmpty || link.startsWith('data:') || link.startsWith('javascript:')) return;
      Uri u;
      try {
        u = base.resolve(link);
      } catch (_) {
        return;
      }
      if (!(u.scheme == 'http' || u.scheme == 'https')) return;
      final ext = _ext(u);
      if (ext == null) return;
      final key = u.removeFragment().toString();
      final file = Uri.decodeComponent(u.pathSegments.last).replaceAll(RegExp(r'\.[^.]+$'), '');
      final l = label.trim();
      final useLabel = l.length >= 2 &&
          l.length <= 120 &&
          !RegExp(r'^(download|play|listen|mp3|link|here|click|\d+\s*(kbps|mb)?)\b', caseSensitive: false).hasMatch(l);
      final (a, t) = _split(useLabel ? l : file);
      final existing = out[key];
      if (existing == null || (useLabel && existing.title == _split(file).$2)) {
        out[key] = PageAudio(url: key, title: t.isEmpty ? file : t, artist: a, ext: ext);
      }
    }

    // <a href="...">text</a>
    for (final m in RegExp(r'''<a\b[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</a>''', caseSensitive: false)
        .allMatches(html)) {
      add(m.group(1)!, _text(m.group(2)!));
    }
    // src / data-* attributes (audio players), og:audio meta
    for (final m in RegExp(
            r'''(?:src|data-src|data-url|data-audio|data-mp3|data-file|data-track|content)\s*=\s*["']([^"']+)["']''',
            caseSensitive: false)
        .allMatches(html)) {
      add(m.group(1)!, '');
    }
    // URLs inside scripts / JSON
    for (final m in RegExp(r'''https?:(?:\\?/){2}[^\s"'<>()]+?\.(?:mp3|m4a|flac|ogg|opus|wav|aac)(?:\?[^\s"'<>()]*)?''',
            caseSensitive: false)
        .allMatches(html)) {
      add(m.group(0)!, '');
    }
    return out.values.toList();
  }
}
