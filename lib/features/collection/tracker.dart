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
    final raw = jsonDecode(await rootBundle.loadString('assets/tracker.json')) as List;
    setAll([for (final m in raw) TrackerSong.fromJson(m as Map)]);
    return _all!;
  }

  static void setAll(List<TrackerSong> songs) {
    _all = songs;
    _byBase = {};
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
    final exact = hits.where((t) => t.version != null && TitleKey.of('x', version: t.version).version == v).toList();
    return exact.isEmpty ? hits : exact;
  }

  /// The tracker song a file is, with how sure: the OG file name or the
  /// title, version and length all agree = sure.
  static ({TrackerSong song, bool sure})? forFile(Song s) {
    final file = s.filePath.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
    String alnum(String x) => x.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    for (final t in _all ?? const <TrackerSong>[]) {
      if (t.og != null && alnum(t.og!).length > 5 && alnum(t.og!) == alnum(file)) return (song: t, sure: true);
    }
    final hits = [..._same(s.title), ..._same(file)].toSet().toList();
    if (hits.isEmpty) return null;
    final k = TitleKey.of(s.title, version: s.version.isEmpty ? null : s.version);
    final fk = TitleKey.of(file);
    final v = k.version ?? fk.version;
    final byVersion = v == null ? hits : hits.where((t) => TitleKey.of('x', version: t.version).version == v).toList();
    // The file names a version the tracker doesn't have: only a guess.
    final versionMissing = v != null && byVersion.isEmpty;
    // Closest length decides between versions.
    int gap(TrackerSong t) => t.duration == null ? 1 << 30 : (t.duration!.inSeconds - s.duration.inSeconds).abs();
    final pool = byVersion.isEmpty ? hits : byVersion;
    pool.sort((a, b) => gap(a) - gap(b));
    final best = pool.first;
    final lengthOk = gap(best) <= 3;
    final sure = lengthOk && !versionMissing && (v != null || hits.length == 1);
    return (song: best, sure: sure);
  }
}
