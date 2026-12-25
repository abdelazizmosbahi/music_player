import '../../services/song_store.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../../data/models/song.dart';
import 'collection.dart';

/// One song of Justin Bieber's Unreleased Tracker (built into the app:
/// assets/tracker.json, made by tool/tracker_to_json.py). The reference
/// for original titles, versions and lengths. No links.
class TrackerSong {
  final String era, title;
  final String? version, notes, length, recorded, leaked, available, hq, og, prod, section;
  final List<String> aka;
  final bool star;
  const TrackerSong(this.era, this.title,
      {this.version, this.notes, this.length, this.recorded, this.leaked, this.available, this.hq, this.og, this.prod, this.section, this.aka = const [], this.star = false});

  /// A stable id for marks: "Purpose|Hit The Ground [V1]".
  String get id => '$era|$title';

  Map<String, dynamic> toJson() => {
        'era': era,
        'title': title,
        if (aka.isNotEmpty) 'aka': aka,
        if (prod != null) 'prod': prod,
        if (version != null) 'v': version,
        if (notes != null) 'notes': notes,
        if (length != null) 'len': length,
        if (recorded != null) 'rec': recorded,
        if (leaked != null) 'leaked': leaked,
        if (available != null) 'have': available,
        if (hq != null) 'hq': hq,
        if (og != null) 'og': og,
        if (star) 'star': true,
        if (section != null) 'section': section,
      };

  factory TrackerSong.fromJson(Map m) => TrackerSong(m['era'] as String, m['title'] as String,
      version: m['v'] as String?,
      notes: m['notes'] as String?,
      length: m['len'] as String?,
      recorded: m['rec'] as String?,
      leaked: m['leaked'] as String?,
      available: m['have'] as String?,
      hq: m['hq'] as String?,
      og: m['og'] as String?,
      prod: m['prod'] as String?,
      section: m['section'] as String?,
      aka: [for (final a in (m['aka'] as List? ?? const [])) a as String],
      star: m['star'] == true);

  /// "3:55" → 235 s.
  Duration? get duration {
    final m = RegExp(r'^(\d+):(\d{2})$').firstMatch(length ?? '');
    return m == null ? null : Duration(minutes: int.parse(m[1]!), seconds: int.parse(m[2]!));
  }

  /// The title without the version and credits: "No Reason (100 Years Now)".
  String get cleanTitle => title
      .replaceAll(RegExp(r'\s*\[[^\]]*\]'), '')
      .replaceAll(RegExp(r'\s*\((by|ft\.?|feat\.?|with)\b[^)]*\)', caseSensitive: false), '')
      .trim();

  /// The title tag a file of this song gets: "Hit The Ground [V1]" (no
  /// credits: the artist tag has them).
  String get tagTitle => '$cleanTitle${version == null ? '' : ' [$version]'}';

  /// The file name: the tracker's title as written ("Camera [V1] (FT. ED
  /// SHEERAN)"), plus what the old name said about this take that the
  /// title doesn't ("writing only", "Acoustic", "Open Verse").
  String fileNameFor(String oldBase) {
    final rest = leftover(oldBase);
    return '$title${rest.isEmpty ? '' : ' ($rest)'}';
  }

  /// Words of [oldBase] that are not the artist, title, version or credits.
  String leftover(String oldBase) {
    String a(String w) => w.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final words = oldBase.replaceAll(RegExp(r'[\[\]\(\)_]'), ' ').split(RegExp(r'\s+')).where((w) => a(w).isNotEmpty).toList();
    void take(Iterable<String> ws) {
      for (final w in ws) {
        final i = words.indexWhere((x) => a(x) == a(w));
        if (i >= 0) words.removeAt(i);
      }
    }
    // Title first, then the people credited: "ft. Pooh Bear Just Like You".
    take(cleanTitle.split(RegExp(r'\s+')));
    // Words of the full title (its [OG], [V2]…) aren't repeated after it.
    final inTitle = {for (final w in title.split(RegExp(r'[\s\[\]\(\)]+'))) a(w)}..remove('');
    words.removeWhere((w) => inTitle.contains(a(w)));
    final credits = RegExp(r'\((?:by|ft\.?|feat\.?|with)\s+([^)]*)\)', caseSensitive: false).allMatches(title).map((m) => m[1]!).join(' ');
    take(credits.replaceAll('&', ' ').split(RegExp(r'\s+')));
    // Credits written another way: "JBalvin" (J BALVIN), "Sign" ($IGN).
    final c = a(credits);
    words.removeWhere((w) => a(w).length >= 3 && c.isNotEmpty && (c.contains(a(w)) || (a(w).length <= 5 && a(w).endsWith(c.substring(c.length - 3)))));
    words.removeWhere((w) {
      final x = a(w);
      return {'justin', 'bieber', 'jb', 'feat', 'ft', 'with', 'by', 'x', 'and', 'copy', 'mp3', 'wav', 'pooh', 'poo', 'bear', 'version'}.contains(x) ||
          RegExp(r'^v\d+$').hasMatch(x) ||
          RegExp(r'^\d{1,2}$').hasMatch(x); // "(01)", "(1)": copy numbers
    });
    return words.join(' ').replaceAll(RegExp(r'^[\s\-–&]+|[\s\-–&]+$'), '').trim();
  }

  bool get isLeaked => leaked != null && !RegExp(r'^(n/?a|no|-)$', caseSensitive: false).hasMatch(leaked!.trim());

  /// "3:55 · leaked Aug 11, 2026 · HQ"
  String get summary => [
        if (length != null) length!,
        if (recorded != null) 'recorded $recorded',
        if (isLeaked) 'leaked $leaked',
        if (available != null) available!,
      ].join(' · ');
}

class Tracker {
  static List<TrackerSong>? _all;
  static Map<String, List<TrackerSong>> _byBase = {};
  static Map<String, TrackerSong> _byOg = {};

  /// Where the tracker comes from: built in, or a link you gave.
  static final source = SongStore('tracker_source'); // url, fetched, count

  static Future<File> _customFile() async =>
      File('${(await getApplicationDocumentsDirectory()).path}/tracker_custom.json');

  /// Fetches the tracker at [url] (a Google Sheets link, or a CSV file
  /// link) and uses it from now on. Returns how many songs it has.
  static Future<int> fetchFrom(String url) async {
    // Keyboards add spaces after dots; links never have any.
    url = url.replaceAll(RegExp(r'\s+'), '');
    final csvUrl = csvLink(url);
    final uri = Uri.tryParse(csvUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) throw 'That isn\'t a link: paste the whole address of the sheet';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    final String body;
    try {
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 40));
      if (res.statusCode != 200) throw 'The link answered ${res.statusCode}: is the sheet shared with anyone who has the link?';
      body = await res.transform(utf8.decoder).join();
    } on SocketException {
      throw 'No connection';
    } on HandshakeException {
      throw 'Couldn\'t open that address securely';
    } finally {
      client.close();
    }
    if (body.trimLeft().startsWith('<')) throw 'That link gives a web page, not the sheet: share it as "Anyone with the link"';
    final songs = TrackerParser.parse(body);
    if (songs.isEmpty) throw 'No songs found there: is it the "Unreleased songs" tab?';
    await (await _customFile()).writeAsString(jsonEncode([for (final s in songs) s.toJson()]));
    await source.load();
    await source.put('url', url);
    await source.put('fetched', DateTime.now().toIso8601String());
    await source.put('count', songs.length);
    setAll(songs);
    return songs.length;
  }

  /// Back to the tracker built into the app.
  static Future<void> useBuiltIn() async {
    final f = await _customFile();
    if (f.existsSync()) await f.delete();
    await source.load();
    for (final k in ['url', 'fetched', 'count']) {
      await source.put(k, null);
    }
    _all = null;
    await load();
  }

  /// A Google Sheets link → its CSV export (same tab).
  static String csvLink(String url) {
    final m = RegExp(r'docs\.google\.com/spreadsheets/d/([\w-]+)').firstMatch(url);
    if (m == null) return url;
    final gid = RegExp(r'[#&?]gid=(\d+)').firstMatch(url)?[1];
    return 'https://docs.google.com/spreadsheets/d/${m[1]}/export?format=csv${gid == null ? '' : '&gid=$gid'}';
  }

  /// Collection era key → tracker eras.
  static const eras = {
    'prefame': ['Before My World'],
    'myworld': ['My World', 'My World 2.0', 'Our World', 'My Worlds Acoustic', 'Never Say Never'],
    'mistletoe': ['Under The Mistletoe'],
    'believe': ['Believe'],
    'journals': ['Journals'],
    'bizzle': ['bizzle'],
    'jbxcs': ['JB X CS'],
    'purpose': ['Purpose', 'Rumoured EDM Album', 'Post-Purpose'],
    'changes': ['Changes'],
    'justice': ['Justice'],
    'postjustice': ['Post-Justice'],
    'swag': ['Swag'],
  };

  static Future<List<TrackerSong>> load() async {
    if (_all != null) return _all!;
    String json;
    try {
      final f = await _customFile();
      json = f.existsSync() ? await f.readAsString() : await rootBundle.loadString('assets/tracker.json');
    } catch (_) {
      json = await rootBundle.loadString('assets/tracker.json');
    }
    final raw = jsonDecode(json) as List;
    setAll([for (final m in raw) TrackerSong.fromJson(m as Map)]);
    return _all!;
  }

  static void setAll(List<TrackerSong> songs) {
    _all = songs;
    _byBase = {};
    _byOg = {
      for (final t in songs)
        if (t.og != null && ogKey(t.og!).length > 5) ogKey(t.og!): t,
    };
    for (final t in songs) {
      for (final name in [t.title, ...t.aka]) {
        final b = TitleKey.of(name).base;
        if (b.length > 1) (_byBase[b] ??= []).add(t);
      }
    }
  }

  static bool get loaded => _all != null;
  static List<TrackerSong> get all => _all ?? const [];

  static List<TrackerSong> _same(String title) => {...?_byBase[TitleKey.of(title).base]}.toList();

  /// Every version of the entry's song (its era first), or the one version
  /// it names.
  static List<TrackerSong> forEntry(CollectionEntry e, CollectionEra era) {
    final mine = eras[era.key] ?? const [];
    final hits = _same(e.title)..sort((a, b) => (mine.contains(a.era) ? 0 : 1) - (mine.contains(b.era) ? 0 : 1));
    final v = TitleKey.of(e.title, version: e.version).version;
    if (v == null) return hits;
    // The two count versions differently: what they agree on first.
    // Bieberpedia's notes quote the original file name…
    final notes = (e.notes ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    if (notes.isNotEmpty) {
      final byOg = hits.where((t) => t.og != null && ogKey(t.og!).length > 5 && notes.contains(ogKey(t.og!))).toList();
      if (byOg.isNotEmpty) return byOg;
    }
    // …or the guest ("with Chris Brown" is the tracker's FT. CHRIS BROWN).
    if (e.feat != null) {
      final guest = e.feat!.split(',').first.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
      final byGuest = hits.where((t) => _credits(t.title).join().contains(guest) || guest.contains(_credits(t.title).join())).where((t) => _credits(t.title).isNotEmpty).toList();
      if (byGuest.isNotEmpty) return byGuest;
    }
    final exact = hits.where((t) => t.version != null && TitleKey.of('x', version: t.version).version == v).toList();
    return exact.isEmpty ? hits : exact;
  }

  /// The tracker song a file is, with how sure: the OG file name or the
  /// title, version and length all agree = sure.
  /// "Justin Bieber MOMENTS_9.24.21.mp3" → "moments92421": what an original
  /// file name is compared by (the artist in front and the extension
  /// don't count).
  static String ogKey(String name) => name
      .replaceAll(RegExp(r'\.(mp3|wav|m4a|flac|aac|ogg|aiff?)$', caseSensitive: false), '')
      .toLowerCase()
      .replaceFirst(RegExp(r'^justin[\s_]*bieber[\s_\-–]*'), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '');

  /// Words of the people credited in a title: "(FT. CHRIS BROWN)" → chris, brown.
  static Set<String> _credits(String title) => {
        for (final m in RegExp(r'\((?:by|ft\.?|feat\.?|with)\s+([^)]*)\)', caseSensitive: false).allMatches(title))
          for (final w in m[1]!.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
            if (w.length > 2 && !{'and', 'the'}.contains(w)) w,
      };

  /// The tracker song a file is, with how sure, and whether its version
  /// (V1, or the credits) was named, not guessed. Sure: the original file
  /// name, or the version with the length, or one version alone that
  /// long.
  /// [by]: how it was found — 'og' (original file name), 'credits',
  /// 'single' (the only version), 'version' (a number in the name),
  /// 'length'. Only the first three prove it.
  static ({TrackerSong song, bool sure, bool named, String by})? forFile(Song s) {
    final file = s.filePath.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
    final og = _byOg[ogKey(file)];
    if (og != null) return (song: og, sure: true, named: true, by: 'og');
    final hits = [..._same(s.title), ..._same(file)].toSet().toList();
    if (hits.isEmpty) return null;
    // Not the version field: it counts the way Bieberpedia does, the
    // tracker's numbers differ (only the title and file name are read).
    final k = TitleKey.of(s.title);
    final fk = TitleKey.of(file);
    final v = k.version ?? fk.version;
    int gap(TrackerSong t) => t.duration == null ? 1 << 30 : (t.duration!.inSeconds - s.duration.inSeconds).abs();
    // Someone credited in the file and in one version only: that version
    // ("feat. Chris Brown" is V4 even when the name says V1).
    final said = '${s.title} ${s.artist} $file'.toLowerCase();
    final byCredit = hits.where((t) {
      final c = _credits(t.title);
      return c.isNotEmpty && c.every(said.contains);
    }).toList();
    if (byCredit.length == 1) {
      return (song: byCredit.single, sure: gap(byCredit.single) <= 4, named: true, by: 'credits');
    }
    // A version whose credits the file doesn't mention is another take.
    final plain = hits.where((t) => _credits(t.title).every(said.contains)).toList();
    final pool0 = plain.isEmpty ? hits : plain;
    final byVersion = v == null ? <TrackerSong>[] : pool0.where((t) => TitleKey.of('x', version: t.version).version == v).toList();
    if (byVersion.isNotEmpty) {
      byVersion.sort((a, b) => gap(a) - gap(b));
      return (song: byVersion.first, sure: gap(byVersion.first) <= 4, named: true, by: hits.length == 1 ? 'single' : 'version');
    }
    // No version named (or one the tracker doesn't have): the length.
    final pool = [...pool0]..sort((a, b) => gap(a) - gap(b));
    final best = pool.first;
    final next = pool.length > 1 ? gap(pool[1]) : 1 << 30;
    // One version that long, the others clearly not.
    final sure = v == null && gap(best) <= 2 && next >= 6;
    return (song: best, sure: sure, named: false, by: hits.length == 1 ? 'single' : 'length');
  }
}

/// Reads the tracker's "Unreleased songs" tab (CSV). Era sections are
/// rows with the song counts in the first column; their names are
/// pictures in the sheet, so they are told by their description. The
/// links column is never read.
class TrackerParser {
  static const _eras = [
    ('Justin Bieber was first born', 'Before My World'),
    ('The very first EP', 'My World'),
    ('My World 2.0 is the first', 'My World 2.0'),
    ('Our World was a mixtape', 'Our World'),
    ('A week after the compilation album My Worlds', 'My Worlds Acoustic'),
    ('To accompany the release of the documentary', 'Never Say Never'),
    ('While working on Believe', 'Under The Mistletoe'),
    ('Believe marks an evolution', 'Believe'),
    ('Journals marks', 'Journals'),
    ('Throughout 2014', 'bizzle'),
    ('During the summer of 2014, Justin began working with Cody', 'JB X CS'),
    ('Purpose was the album', 'Purpose'),
    ('In a recent interview, Martin Garrix', 'Rumoured EDM Album'),
    ('Refers to era in between', 'Post-Purpose'),
    ('Changes brings back', 'Changes'),
    ('Just a year after the release of Changes', 'Justice'),
    ('After the release of Justice', 'Post-Justice'),
    ('After cancelling the Justice World Tour', 'Swag'),
  ];

  static String _era(List<String> header, int n) {
    final d = header.length > 6 ? header[6].trim() : '';
    for (final (start, name) in _eras) {
      if (d.startsWith(start)) return name;
    }
    // A new era: its name if the sheet has one, else its number.
    final named = header.length > 2 ? header[2].trim().split('\n').first : '';
    return named.isNotEmpty ? named : 'Era $n';
  }

  static String _clean(String s) => s.replaceAll('⭐', '').replaceAll('✨', '').replaceAll(RegExp(r'[ \t]+'), ' ').trim();

  static List<TrackerSong> parse(String csv) {
    final rows = _rows(csv);
    final out = <TrackerSong>[];
    String? era, section;
    var n = 0;
    for (final raw in rows.skip(1)) {
      final r = [...raw, ...List.filled(10, '')].sublist(0, 9); // never the links column
      if (r[0].trim().isNotEmpty) {
        era = _era(r, ++n);
        section = null;
        continue;
      }
      final name = r[2];
      if (name.trim().isEmpty || era == null) continue;
      if (r.sublist(3, 9).every((x) => x.trim().isEmpty)) {
        section = _clean(name); // "Features with Justin Bieber"
        continue;
      }
      final lines = [for (final l in name.split('\n')) if (_clean(l).isNotEmpty) _clean(l)];
      final title = lines.first;
      final notes = r[3].trim();
      final og = RegExp(r'OG Filenames?:\s*([^\n]+)').firstMatch('$notes\n$name')?[1]?.trim();
      String? v(String s) => s.trim().isEmpty ? null : s.trim();
      out.add(TrackerSong(era, title,
          version: RegExp(r'\[(V\d+[^\]]*)\]').firstMatch(title)?[1],
          notes: v(notes),
          length: v(r[4]),
          recorded: v(r[5]),
          leaked: v(r[6]),
          available: v(r[7]),
          hq: v(r[8]),
          og: og,
          prod: lines.skip(1).where((l) => l.toLowerCase().startsWith('(prod')).map((l) => l.replaceAll(RegExp(r'^\(prod\.?\s*|\)$', caseSensitive: false), '').trim()).firstOrNull,
          section: section,
          aka: [for (final l in lines.skip(1)) if (!l.toLowerCase().startsWith('(prod')) l],
          star: name.contains('⭐')));
    }
    return out;
  }

  /// CSV with quoted fields that hold commas, quotes and line breaks.
  static List<List<String>> _rows(String s) {
    final rows = <List<String>>[];
    var row = <String>[];
    final f = StringBuffer();
    var q = false;
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (q) {
        if (c == '"') {
          if (i + 1 < s.length && s[i + 1] == '"') {
            f.write('"');
            i++;
          } else {
            q = false;
          }
        } else {
          f.write(c);
        }
      } else if (c == '"') {
        q = true;
      } else if (c == ',') {
        row.add(f.toString());
        f.clear();
      } else if (c == '\n' || c == '\r') {
        if (c == '\r' && i + 1 < s.length && s[i + 1] == '\n') i++;
        row.add(f.toString());
        f.clear();
        rows.add(row);
        row = <String>[];
      } else {
        f.write(c);
      }
    }
    if (f.isNotEmpty || row.isNotEmpty) {
      row.add(f.toString());
      rows.add(row);
    }
    return rows;
  }
}
