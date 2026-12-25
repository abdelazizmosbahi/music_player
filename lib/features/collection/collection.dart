import '../../shared_widgets/song_file_section.dart';
import 'tracker_screen.dart';
import '../../shared_widgets/mini_player.dart';
import 'tracker.dart';
import '../../services/app_features.dart';
import 'era_organizer.dart';
import 'package:flutter/foundation.dart';
import '../instrumental/instrumental.dart';
import '../now_playing/now_playing_screen.dart';
import '../../shared_widgets/album_art_placeholder.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/song_store.dart';
import '../../services/web_lyrics_sources.dart';
import '../era/era_mode.dart';

/// Item 30: per era, which songs and versions you have and which are
/// missing. Built from Bieberpedia album pages and the unreleased list,
/// cached offline. Entries link to your own files (found by title or
/// located by you); there are no download links.
class CollectionEra {
  final String key, name, look;
  final List<String> albums;
  final List<String> unreleased; // era names on "List of unreleased songs"
  const CollectionEra(this.key, this.name, this.look, this.albums, this.unreleased);
}

const collectionEras = [
  CollectionEra('prefame', 'Pre-fame', 'y00', [], ['Pre-fame']),
  CollectionEra('myworld', 'My World', 'myworld', ['My World', 'My World 2.0'], ['My Worlds']),
  CollectionEra('mistletoe', 'Under the Mistletoe', 'holiday', ['Under the Mistletoe'], ['Under the Mistletoe']),
  CollectionEra('believe', 'Believe', 'believe', ['Believe', 'Believe Acoustic'], ['Believe']),
  CollectionEra('journals', 'Journals', 'journals', ['Journals'], ['Journals']),
  CollectionEra('bizzle', 'Bizzle', 'journals', [], ['Bizzle']),
  CollectionEra('jbxcs', 'JBxCS', 'y10', [], ['JBxCS']),
  CollectionEra('purpose', 'Purpose', 'purpose', ['Purpose'], ['Purpose']),
  CollectionEra('changes', 'Changes', 'changes', ['Changes'], ['Changes']),
  CollectionEra('justice', 'Justice', 'justice', ['Justice'], ['Justice']),
  CollectionEra('postjustice', 'Post-Justice', 'y20', [], ['Post-Justice']),
  CollectionEra('swag', 'SWAG', 'swag', ['SWAG', 'SWAG II'], ['SWAG']),
];

class CollectionEntry {
  final String title, group;
  final String? version, feat, notes, status; // status: leaked / unleaked (unreleased only)
  /// A demo, not the song itself: "Poo Bear demo", or just "Demo".
  final String? demo;
  const CollectionEntry(this.title, this.group, {this.version, this.feat, this.notes, this.status, this.demo});
  // A demo has its own id: "Breathe" and "Breathe (Ed Sheeran demo)" are two entries.
  String get id => '$group|$title|${version ?? ''}${demo == null ? '' : '|$demo'}';
  bool get unreleased => status != null;
  /// Who sings the demo, when known ("Poo Bear").
  String? get demoBy => demo == null || demo == 'Demo' ? null : demo!.replaceAll(RegExp(r'\s*demo$'), '');
  Map<String, dynamic> toJson() =>
      {'t': title, 'g': group, 'v': version, 'f': feat, 'n': notes, 's': status, 'd': demo};
  static CollectionEntry fromJson(Map m) => CollectionEntry(m['t'] as String, m['g'] as String,
      version: m['v'] as String?, feat: m['f'] as String?, notes: m['n'] as String?, status: m['s'] as String?,
      demo: m['d'] as String?);
}

class CollectionParser {
  static final _link = RegExp(r'\[\[([^\]|]+)(?:\|([^\]]+))?\]\]');

  static String _clean(String s) => s
      .replaceAll(RegExp(r'<ref[^>]*/>|<ref[\s\S]*?</ref>'), '')
      .replaceAllMapped(_link, (m) => m[2] ?? m[1]!)
      .replaceAll(RegExp(r'\{\{[^{}]*\}\}'), '')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll(RegExp(r"'{2,}"), '')
      .replaceAll(RegExp(r'https?://\S+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String? _feat(String line) {
    final m = RegExp(r'\{\{(?:ft|w)\|([^}]+)\}\}').firstMatch(line);
    return m?[1]!.split('|').where((s) => !s.contains('=')).join(', ');
  }

  /// The "Track list" section of an album page → entries per group
  /// ("Purpose", "Purpose · Deluxe songs", ...). Skips videos, DVDs and
  /// "early / possible" tracklists.
  static List<CollectionEntry> album(String page, String w) {
    final head = RegExp(r'^==\s*Track ?list\s*==\s*$', multiLine: true, caseSensitive: false).firstMatch(w);
    if (head == null) return const [];
    final rest = w.substring(head.end);
    final next = RegExp(r'^==[^=]', multiLine: true).firstMatch(rest);
    final section = next == null ? rest : rest.substring(0, next.start);
    final out = <CollectionEntry>[];
    final seen = <String>{};
    var group = page;
    var skip = false;
    for (final raw in section.split('\n')) {
      final line = raw.trim();
      final sub = RegExp(r'^={3,}\s*(.*?)\s*={3,}$').firstMatch(line);
      if (sub != null) {
        final name = _clean(sub[1]!).replaceAll(RegExp(r':$'), '');
        skip = RegExp(r'early|possible|dvd|video|alternat', caseSensitive: false).hasMatch(name);
        group = '$page · $name';
        continue;
      }
      if (skip) continue;
      if (!(line.startsWith('#') || RegExp(r'^\|#\d+\s*=').hasMatch(line))) continue;
      if (RegExp(r'music video|lyric video|visualizer', caseSensitive: false).hasMatch(line)) continue;
      final m = _link.firstMatch(line);
      if (m == null) continue;
      var title = (m[2] ?? m[1]!).replaceAll('"', '').trim();
      // `[[X (Remix)|X" (Remix)]]` style labels: use the page name.
      if (m[2] != null && m[2]!.contains('"')) title = m[1]!.trim();
      title = title.replaceAll(RegExp(r'\s*\((song|album)\)$'), '');
      if (!seen.add(title.toLowerCase())) continue;
      out.add(CollectionEntry(title, group, feat: _feat(line)));
    }
    return out;
  }

  /// "List of unreleased songs" → era name → rows.
  static Map<String, List<CollectionEntry>> unreleased(String w) {
    final markers = RegExp(r'Category:([^|\]]+?) era').allMatches(w).toList();
    String eraAt(int pos) {
      String e = '';
      for (final m in markers) {
        if (m.start > pos) break;
        e = m[1]!;
      }
      return e;
    }

    final out = <String, List<CollectionEntry>>{};
    final lines = w.split('\n');
    var offset = 0;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final at = offset;
      offset += line.length + 1;
      if (!line.startsWith("|'''[[")) continue;
      final m = _link.firstMatch(line);
      if (m == null) continue;
      final title = (m[2] ?? m[1]!).trim();
      final v = RegExp(r'\[(V\d+)\]').firstMatch(line)?[1];
      String? notes, status;
      for (var j = i + 1; j < lines.length && j < i + 12; j++) {
        final l = lines[j];
        if (l.startsWith('|-') || l.startsWith('|}')) break;
        final st = RegExp(r'\|\s*(UNLEAKED|LEAKED)\s*$').firstMatch(l);
        if (st != null) {
          status = st[1]!.toLowerCase();
        } else if (notes == null && l.startsWith('|')) {
          notes = _clean(l.substring(1));
        } else if (notes != null && !l.startsWith('|') && !l.startsWith('!')) {
          notes = '$notes ${_clean(l)}'.trim();
        }
      }
      final era = eraAt(at);
      (out[era] ??= []).add(CollectionEntry(title, 'Unreleased',
          version: v, feat: _feat(line), notes: notes, status: status ?? 'unleaked', demo: demoOf(line, title, notes)));
    }
    return out;
  }

  /// "(ref. Poo Bear)" after the title, a title with "Demo", or notes
  /// starting "Demo …" / "Reference demo …": a demo, with its singer when
  /// the notes say ("made by Ne-Yo", "with Poo Bear vocals").
  static String? demoOf(String line, String title, String? notes) {
    // Read before cleaning: the "(ref. X)" sits in a {{small|…}} template.
    final raw = line.replaceAllMapped(_link, (m) => m[2] ?? m[1]!).replaceAll(RegExp(r"'{2,}"), '');
    final ref = RegExp(r'\(ref\.?\s*([^)]*)\)', caseSensitive: false).firstMatch(raw);
    if (ref != null) {
      final who = ref[1]!.trim();
      return who.isEmpty ? 'Demo' : '$who demo';
    }
    if (RegExp(r'\bdemo\b', caseSensitive: false).hasMatch(title)) return 'Demo';
    final n = notes ?? '';
    if (!RegExp(r'^(?:original |reference )?demo\b', caseSensitive: false).hasMatch(n)) return null;
    final who = RegExp(r"(?:(?:[Mm]ade|[Ss]ung|[Rr]ecorded|[Dd]emo)\s+by|\bwith)\s+((?:[A-Z][\w'\-]*\s?){1,3})")
        .firstMatch(n.length > 80 ? n.substring(0, 80) : n);
    final name = who?[1]?.trim().replaceAll(RegExp(r'\s+(Leaked|Part|Made|Sold|Seen)$'), '');
    return name == null || name.isEmpty ? 'Demo' : '$name demo';
  }

  /// Title key that keeps "(Remix)" / "(Acoustic)" apart but drops "feat." parts.
  static String key(String t) => t
      .toLowerCase()
      .replaceAll(RegExp(r'[\(\[]\s*(feat|ft|with)\b[^\)\]]*[\)\]]'), '')
      .replaceAll(RegExp(r'\s(feat|ft)\.?\s.*$'), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '');
}

/// How a file names a song: its title key, the same without bracket
/// extras, and the version number ("[V2]", "v2", "(Version 2)").
class TitleKey {
  final String full, base;
  final int? version;
  /// The extras name another take of the song (remix, acoustic, live…).
  final bool take;
  const TitleKey(this.full, this.base, this.version, {this.take = false});
  static final _take = RegExp(r'remix|acoustic|live|cappella|edit|instrumental|french|spanish|vocal|reprise|extended|radio|sped|slowed|piano|orchestral|stripped|remaster');

  // Words that describe a file, not a different song.
  static final _noise = RegExp(
      r'\b(demo|solo|main|rough|mix|nomix|master|mastered|pass|writing|only|unreleased|leak|leaked|snippet|cdq|hq|og|final|remaster|remastered|audio|official|mp3|cover|explicit|clean|full|version|ver|jb|session|ref|reference|new|\d+k|\d+)\b');
  static final _feat = RegExp(r'^\s*(feat|ft|with|prod)\b');

  static String _alnum(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  static TitleKey of(String title, {String? version}) {
    var t = title.replaceAll('_', ' ');
    final vm = RegExp(r'(?:\bv|\bversion\s*)(\d{1,2})\b', caseSensitive: false).firstMatch(t);
    final v = int.tryParse(version?.replaceAll(RegExp(r'\D'), '') ?? '') ?? (vm == null ? null : int.parse(vm[1]!));
    if (vm != null) t = t.replaceRange(vm.start, vm.end, ' ');
    // Bracket parts: keep the ones that name a different take ("Remix",
    // "Acoustic"), drop file talk ("Demo", "MP3 128K", "feat. X").
    final extras = <String>[];
    final base = t.replaceAllMapped(RegExp(r'[\(\[]([^\)\]]*)[\)\]]'), (m) {
      final inner = m[1]!.toLowerCase();
      if (!_feat.hasMatch(inner)) {
        final left = inner.replaceAll(_noise, ' ').trim();
        if (_alnum(left).isNotEmpty) extras.add(left);
      }
      return ' ';
    });
    var b = base.toLowerCase().replaceAll(RegExp(r'\s(feat|ft)\.?\s.*$'), '');
    // Trailing file talk without brackets: "TIME FOR BED 04 MASTER JB",
    // "Element 110121", "TOO MUCH demo". A first word that's a number stays.
    final words = b.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    // Codes ("04", "110121") always go; a plain small number right after a
    // one-word title stays ("Idea 5").
    final cut = words.indexWhere((w) => RegExp(r'^\d+$').hasMatch(w));
    if (cut > 0 &&
        (words[cut].startsWith('0') || words[cut].length >= 4 || (words.length > 2 && cut == words.length - 1))) {
      words.removeRange(cut, words.length);
    }
    while (words.length > 1 &&
        !RegExp(r'^\d+$').hasMatch(words.last) && // "Idea 5" keeps its number
        _noise.hasMatch(words.last) &&
        _alnum(words.last.replaceAll(_noise, '')).isEmpty) {
      words.removeLast();
    }
    b = words.join(' ');
    final baseKey = _alnum(b);
    final ex = extras.join(' ');
    return TitleKey(baseKey + _alnum(ex), baseKey, v, take: _take.hasMatch(ex));
  }
}

/// One entry's files: sure (title and version agree) or probable (same
/// song, but the version or an extra like "(You Keep)" differs).
class EntryFiles {
  final List<Song> sure, probable;
  /// Demos of this song you have: not the song itself.
  final List<Song> demos;
  final bool located; // picked by you
  const EntryFiles(this.sure, this.probable, {this.located = false, this.demos = const []});
  static const none = EntryFiles([], []);
  bool get owned => sure.isNotEmpty;
  List<Song> get all => [...sure, ...probable];
}

class Collection {
  /// entry id → {path: 1, ...} files you located (renames follow them),
  /// 'none' (you don't have it, whatever was found) or the older 'have'
  /// tick. Backed up.
  static final marks = SongStore('collection',
      // Your copy, kept with your Bieber files: survives uninstalls (debug builds keep theirs apart).
      mirror: kDebugMode
          ? '/storage/emulated/0/Documents/LocalWave/debug/collections.json'
          : '/storage/emulated/0/ASIZ/1_emotion/1 emotion/BIEBS/collections.json');
  static Map<String, List<CollectionEntry>>? _unreleased;

  static Future<File> _file(String name) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/bp_collection/$name.json');
  }

  static Future<List<CollectionEntry>?> cached(CollectionEra era) async {
    try {
      final f = await _file(era.key);
      if (!await f.exists()) return null;
      return [for (final m in jsonDecode(await f.readAsString()) as List) CollectionEntry.fromJson(m as Map)];
    } catch (_) {
      return null;
    }
  }

  /// Fresh from Bieberpedia; falls back to the cache when offline.
  static Future<(List<CollectionEntry>?, bool fresh)> fetch(CollectionEra era) async {
    final bp = BieberpediaSource.instance;
    final out = <CollectionEntry>[];
    var ok = true;
    for (final a in era.albums) {
      final w = await bp.wikitext(a);
      if (w == null) {
        ok = false;
        break;
      }
      out.addAll(CollectionParser.album(a, w));
    }
    if (ok && era.unreleased.isNotEmpty) {
      if (_unreleased == null) {
        final w = await bp.wikitext('List of unreleased songs');
        if (w != null) _unreleased = CollectionParser.unreleased(w);
      }
      if (_unreleased == null) {
        ok = false;
      } else {
        for (final e in era.unreleased) {
          out.addAll(_unreleased![e] ?? const []);
        }
      }
    }
    if (!ok) return (await cached(era), false);
    try {
      final f = await _file(era.key);
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode([for (final e in out) e.toJson()]));
    } catch (_) {}
    return (out, true);
  }

  /// Bieberpedia notes give the leak's "OG Filename: X"; a file named after
  /// it is that take.
  static bool _ogName(CollectionEntry e, Song s) {
    final og = RegExp(r'OG Filename:\s*(.+?)(?:\s+(?:Seen|Leaked|Recorded|Previewed|Snippet|Played|Found|Surfaced|Registered|Teased|Originally)\b|[.;]|$)')
        .firstMatch(e.notes ?? '');
    if (og == null) return false;
    String n(String x) => x.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    final want = n(og[1]!);
    return want.length >= 6 && n(s.filePath.split('/').last).contains(want);
  }

  static final _demoWord = RegExp(r'\b(demo|demos|ref|reference)\b|\bref\d', caseSensitive: false);

  /// A demo or reference take: "Demo"/"ref" in the title, the file name or
  /// its folder; what you said in the collection wins.
  static bool isDemo(Song s) {
    final o = marks['demo_files'];
    if (o is Map && o[s.filePath] != null) return o[s.filePath] == 1;
    return autoDemo(s);
  }

  static bool autoDemo(Song s) {
    final parts = s.filePath.split('/');
    final folder = parts.length > 1 ? parts[parts.length - 2] : '';
    return _demoWord.hasMatch('${s.title} ${s.version} ${parts.last} $folder');
  }

  /// Say a file is (or isn't) a demo.
  static Future<void> setDemo(Song s, bool demo) async {
    await marks.load();
    final m = Map<String, dynamic>.from(marks['demo_files'] as Map? ?? const {});
    if (demo == autoDemo(s)) {
      m.remove(s.filePath);
    } else {
      m[s.filePath] = demo ? 1 : 0;
    }
    await marks.put('demo_files', m.isEmpty ? null : m);
  }

  /// Matches every entry of [list] to your files.
  static Map<String, EntryFiles> match(List<CollectionEntry> list, List<Song> all) {
    final byPath = {for (final s in all) s.filePath: s};
    final demo = {for (final s in all) if (isDemo(s)) s.filePath};
    // Several demo entries of one song: the singer's name tells them apart.
    final demoEntries = <String, int>{};
    for (final e in list) {
      if (e.demo != null) demoEntries.update(TitleKey.of(e.title).base, (n) => n + 1, ifAbsent: () => 1);
    }
    final full = <String, List<(Song, TitleKey)>>{}, base = <String, List<(Song, TitleKey)>>{};
    for (final s in all) {
      // Instrumentals aren't the song (you can still locate one by hand).
      if (!BieberpediaSource.isBieberSong(s) || Instrumentals.isInstrumental(s)) continue;
      // The version field counts as much as "[V2]" in the title.
      final v = RegExp(r'^v?\d{1,2}$', caseSensitive: false).hasMatch(s.version.trim()) ? s.version.trim() : null;
      final k = TitleKey.of(BieberpediaSource.cleanTitle(s), version: v);
      if (k.base.isEmpty) continue;
      (full[k.full] ??= []).add((s, k));
      (base[k.base] ??= []).add((s, k));
    }
    // Which versions each title has on the list, to place unnumbered files.
    final versions = <String, Set<int>>{};
    for (final e in list) {
      final k = TitleKey.of(e.title, version: e.version);
      if (k.version != null) (versions[k.full] ??= {}).add(k.version!);
    }
    // Files you located for one entry aren't offered for the others.
    final taken = <String>{
      for (final e in list)
        if (marks[e.id] is Map) ...(marks[e.id] as Map).keys.cast<String>(),
    };
    final out = <String, EntryFiles>{};
    for (final e in list) {
      final m = marks[e.id];
      if (m == 'none') {
        out[e.id] = const EntryFiles([], [], located: true); // you said you don't have it
        continue;
      }
      if (m is Map && m.isNotEmpty) {
        final files = [for (final p in m.keys) if (byPath[p] != null) byPath[p]!];
        if (files.isNotEmpty) {
          out[e.id] = EntryFiles(files, const [], located: true);
          continue;
        }
      }
      final k = TitleKey.of(e.title, version: e.version);
      final sure = <Song>[], probable = <Song>[];
      if (e.demo != null) {
        // A demo entry: only demo files of this song.
        final by = e.demoBy?.toLowerCase();
        for (final (s, fk) in base[k.base] ?? const <(Song, TitleKey)>[]) {
          if (taken.contains(s.filePath) || !demo.contains(s.filePath)) continue;
          if (k.version != null && fk.version != null && k.version != fk.version) continue;
          final hay = '${s.artist} ${s.title} ${s.filePath}'.toLowerCase();
          final named = by != null && hay.contains(by);
          ((demoEntries[k.base] ?? 0) <= 1 || named ? sure : probable).add(s);
        }
        out[e.id] = EntryFiles(sure, probable);
        continue;
      }
      // The song itself: demos are listed apart, never counted as it. (An
      // unreleased song whose only leak is a demo, with no demo entry of
      // its own, is that demo.)
      final apart = !e.unreleased || (demoEntries[k.base] ?? 0) > 0;
      bool isDemoFile(Song s) => apart && demo.contains(s.filePath);
      final demos = [
        for (final (s, _) in base[k.base] ?? const <(Song, TitleKey)>[])
          if (!taken.contains(s.filePath) && isDemoFile(s)) s,
      ];
      for (final (s, fk) in full[k.full] ?? const <(Song, TitleKey)>[]) {
        if (taken.contains(s.filePath) || isDemoFile(s)) continue;
        if (k.version == fk.version) {
          sure.add(s);
        } else if (k.version == null || fk.version == null) {
          // "Camera" file vs "Camera V2" entry (or the reverse): only sure
          // when the list has a single take of it.
          // ...or when the file names this take's guest ("I'd Say V1" is the
          // one with Quavo).
          final guests = (e.feat ?? '').toLowerCase().split(RegExp(r',|&| and ')).map((g) => g.trim()).where((g) => g.length > 2);
          final hay = '${s.artist} ${s.title} ${s.filePath.split('/').last}'.toLowerCase();
          final sureTake = k.version == null ||
              (versions[k.full]?.length ?? 0) <= 1 ||
              guests.any(hay.contains) ||
              _ogName(e, s);
          (sureTake ? sure : probable).add(s);
        }
      }
      if (sure.isEmpty && probable.isEmpty) {
        for (final (s, fk) in base[k.base] ?? const <(Song, TitleKey)>[]) {
          if (taken.contains(s.filePath) || isDemoFile(s) || k.take != fk.take) continue; // "Boyfriend (Acoustic)" isn't your studio "Boyfriend"
          if (k.version == null || fk.version == null || fk.version == k.version) probable.add(s);
        }
      }
      out[e.id] = EntryFiles(sure, probable, demos: demos);
    }
    return out;
  }
}

class CollectionScreen extends ConsumerStatefulWidget {
  const CollectionScreen({super.key});
  @override
  ConsumerState<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends ConsumerState<CollectionScreen> {
  final _counts = <String, (int, int)>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await Collection.marks.load();
    final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
    for (final era in collectionEras) {
      final list = await Collection.cached(era);
      if (list == null || !mounted) continue;
      final m = Collection.match(list, all);
      setState(() => _counts[era.key] = (list.where((e) => _owned(e, m[e.id])).length, list.length));
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    return Scaffold(
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
      appBar: AppBar(title: const Text('Collection'), actions: [
        IconButton(
          tooltip: 'Tracker',
          icon: const Icon(Icons.table_chart_rounded),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TrackerScreen())),
        ),
        IconButton(
          tooltip: 'Search the collection',
          icon: const Icon(Icons.search_rounded),
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CollectionSearchScreen()));
            _load();
          },
        ),
        if (AppFeatures.isOn(Feature.eraOrganizer))
          IconButton(
            tooltip: 'Organize by era',
            icon: const Icon(Icons.drive_file_move_rounded),
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EraOrganizerScreen()));
              if (mounted) setState(() {});
            },
          ),
      ]),
      body: ListView(children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Text('Songs and versions per era from Bieberpedia, checked against your files.',
              style: TextStyle(color: Colors.white60)),
        ),
        ListTile(
          leading: const CircleAvatar(backgroundColor: Colors.white10, child: Icon(Icons.table_chart_rounded, color: AppColors.accent)),
          title: const Text('Unreleased Tracker', style: TextStyle(fontSize: 17)),
          subtitle: const Text('Every unreleased song and version, and which you have'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TrackerScreen())),
        ),
        for (final era in collectionEras)
          ListTile(
            leading: EraCover(era: era, songs: all, size: 48),
            title: Text(eraTitleText(era.look, era.name), style: eraTitleStyle(era.look, const TextStyle(fontSize: 17))),
            subtitle: Text(_counts[era.key] == null
                ? 'Tap to load'
                : 'You have ${_counts[era.key]!.$1} of ${_counts[era.key]!.$2}'),
            trailing: _counts[era.key] == null
                ? null
                : Text(
                    '${_counts[era.key]!.$2 == 0 ? 0 : (_counts[era.key]!.$1 * 100 / _counts[era.key]!.$2).round()}%',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
            onTap: () async {
              await Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => EraCollectionScreen(era: era)));
              _load();
            },
          ),
      ]),
    );
  }
}

class _DemoBadge extends StatelessWidget {
  const _DemoBadge();
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(border: Border.all(color: Colors.white54), borderRadius: BorderRadius.circular(4)),
        child: const Text('DEMO', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 1, color: Colors.white70)),
      );
}

bool _owned(CollectionEntry e, EntryFiles? f) => (f?.owned ?? false) || Collection.marks[e.id] == 'have';

enum _Filter { all, missing, check, have }



class EraCollectionScreen extends ConsumerStatefulWidget {
  final CollectionEra era;
  /// An entry to open the details of once the list is there (from search).
  final String? openEntry;
  const EraCollectionScreen({super.key, required this.era, this.openEntry});
  @override
  ConsumerState<EraCollectionScreen> createState() => _EraCollectionScreenState();
}

class _EraCollectionScreenState extends ConsumerState<EraCollectionScreen> {
  List<CollectionEntry>? _list;
  bool _loading = true, _offline = false;
  _Filter _filter = _Filter.all;
  // Both ticked = every song; untick one to hide those.
  bool _showLeaked = true, _showUnleaked = true;
  bool _searching = false;
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    await Collection.marks.load();
    await Tracker.load();
    final c = await Collection.cached(widget.era);
    if (!mounted) return;
    setState(() => _list = c);
    _openAsked();
    await _refresh();
    _openAsked();
  }

  bool _opened = false;

  /// From search: straight to that song's details.
  void _openAsked() {
    final id = widget.openEntry;
    if (_opened || id == null || _list == null) return;
    final e = _list!.where((e) => e.id == id).firstOrNull;
    if (e == null) return;
    _opened = true;
    final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _details(e, Collection.match([e], all)[e.id] ?? EntryFiles.none);
    });
  }

  /// The tracker's versions of [e], with their lengths.
  List<TrackerSong> _versions(CollectionEntry e) => Tracker.forEntry(e, widget.era);

  /// "3:55" (or "3:55 / 3:52" for several versions).
  String? _lengths(CollectionEntry e) {
    // The tracker lists unreleased takes: an album song's length isn't there.
    if (!e.unreleased) return null;
    final ls = {for (final t in _versions(e)) if (t.length != null) t.length!}.take(3).toList();
    return ls.isEmpty ? null : ls.join(' / ');
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final (list, fresh) = await Collection.fetch(widget.era);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _list = list ?? _list;
      _offline = !fresh;
    });
  }

  void _play(Song s, List<Song> queue) => ref.read(audioServiceProvider).playSong(s, fromList: queue);

  /// Pick the files that are this entry (several for takes you keep apart).
  Future<void> _locate(CollectionEntry e, EntryFiles f) async {
    final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
    final picked = await Navigator.of(context).push<Set<String>>(MaterialPageRoute(
      builder: (_) => LocateSongScreen(
        entry: e,
        songs: all,
        // Every take, not only this one: lengths tell them apart.
        versions: Tracker.forEntry(CollectionEntry(e.title, e.group, status: e.status), widget.era),
        // What was found is ticked already: untick what isn't this song.
        initial: {for (final s in f.sure) s.filePath},
        suggested: [...f.sure, ...f.probable, ...f.demos],
        onPlay: (ctx, s) {
          _play(s, [s]);
          Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const NowPlayingScreen()));
        },
      ),
    ));
    if (picked == null) return;
    // Nothing ticked = you don't have it (not "find it again automatically").
    await Collection.marks.put(e.id, picked.isEmpty ? 'none' : {for (final p in picked) p: 1});
    if (mounted) setState(() {});
  }

  Future<void> _details(CollectionEntry e, EntryFiles f) async {
    final mark = Collection.marks[e.id];
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(eraTitleText(widget.era.look, '${e.title}${e.version == null ? '' : ' · ${e.version}'}'),
                  style: eraTitleStyle(widget.era.look, const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
              const SizedBox(height: 4),
              Text([e.group, if (e.demo != null) e.demo!, if (e.feat != null) 'with ${e.feat}', if (e.status != null) _status(e.status!)].join(' · '),
                  style: const TextStyle(color: Colors.white60)),
              if (e.demo != null) ...[
                const SizedBox(height: 6),
                const Text('A demo of the song, not the song itself: only demo files count here.',
                    style: TextStyle(color: Colors.white54, fontSize: 12)),
              ],
              if (e.notes != null && e.notes!.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(e.notes!, style: const TextStyle(color: Colors.white70, height: 1.35)),
              ],
              TrackerVersions(
                  versions: _versions(e), title: e.unreleased ? 'Tracker' : 'Other versions in the tracker', skipNotes: e.notes),
              const SizedBox(height: 14),
              Text(
                  mark == 'none'
                      ? 'You marked: not in your library'
                      : f.located
                      ? 'Located by you'
                      : f.sure.isNotEmpty
                          ? 'Found in your library'
                          : f.probable.isNotEmpty
                              ? 'Maybe one of these (locate it to be sure)'
                              : 'Not found in your library',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              for (final s in f.all.take(8)) _fileTile(ctx, s, f.all),
              if (f.demos.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('Demos you have (not the song itself)', style: TextStyle(fontWeight: FontWeight.w600)),
                for (final s in f.demos.take(8)) _fileTile(ctx, s, f.demos),
              ],
              const SizedBox(height: 10),
              Wrap(spacing: 10, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _locate(e, f);
                  },
                  icon: const Icon(Icons.my_location_rounded, size: 18),
                  label: Text(f.located || f.sure.isNotEmpty ? 'Change files' : 'Locate song'),
                ),
                if (mark == null && f.sure.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () {
                      Collection.marks.put(e.id, 'none');
                      Navigator.pop(ctx);
                    },
                    icon: const Icon(Icons.remove_done_rounded, size: 18),
                    label: const Text('Not mine: I don\'t have it'),
                  ),
                if (mark is Map || mark == 'none')
                  OutlinedButton.icon(
                    onPressed: () {
                      Collection.marks.put(e.id, null);
                      Navigator.pop(ctx);
                    },
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    label: const Text('Back to automatic'),
                  ),
                if (mark == 'have')
                  OutlinedButton(
                    onPressed: () {
                      Collection.marks.put(e.id, null);
                      Navigator.pop(ctx);
                    },
                    child: const Text('Remove old tick'),
                  ),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  static String _status(String s) => s == 'leaked' ? 'Leaked' : 'Not leaked';

  /// A file in the details: tap plays it; the button says it is (or
  /// isn't) a demo.
  Widget _fileTile(BuildContext ctx, Song s, List<Song> queue) {
    final demo = Collection.isDemo(s);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: const Icon(Icons.play_circle_fill_rounded, color: AppColors.accent),
      title: Text(s.title),
      subtitle: Text(s.filePath.replaceFirst(RegExp(r'^/storage/emulated/0/'), ''), style: const TextStyle(fontSize: 11)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
          tooltip: 'Open file location',
          icon: const Icon(Icons.folder_open_rounded, size: 20),
          onPressed: () => openSongFolder(ctx, s.filePath),
        ),
        TextButton(
        onPressed: () async {
          Navigator.pop(ctx);
          await Collection.setDemo(s, !demo);
          if (!mounted) return;
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(demo ? '"${s.title}" counts as the song again' : '"${s.title}" is a demo now: it no longer counts as the song')));
        },
        child: Text(demo ? 'Not a demo' : 'It\'s a demo'),
      ),
      ]),
      onTap: () {
        Navigator.pop(ctx);
        _play(s, queue);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    final list = _list ?? const <CollectionEntry>[];
    final matched = Collection.match(list, all);
    final groups = <String, List<CollectionEntry>>{};
    var have = 0, check = 0;
    for (final e in list) {
      final owned = _owned(e, matched[e.id]);
      final maybe = !owned && (matched[e.id]?.probable.isNotEmpty ?? false);
      if (owned) have++;
      if (maybe) check++;
      if (_filter == _Filter.missing && (owned || maybe)) continue;
      if (_filter == _Filter.check && !maybe) continue;
      if (_filter == _Filter.have && !owned) continue;
      // One box only: just those songs (the album's released songs hide).
      if (!(_showLeaked && _showUnleaked) && !e.unreleased) continue;
      if (e.unreleased && e.status == 'leaked' && !_showLeaked) continue;
      if (e.unreleased && e.status != 'leaked' && !_showUnleaked) continue;
      if (_q.text.trim().isNotEmpty) {
        final hay = '${e.title} ${e.version ?? ''} ${e.feat ?? ''} ${e.demo ?? ''}'.toLowerCase();
        if (!_q.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).every(hay.contains)) continue;
      }
      (groups[e.group] ??= []).add(e);
    }
    final hasUnreleased = list.any((e) => e.unreleased);
    final era = eraByKey(widget.era.look);
    return Scaffold(
      // What's playing, with its controls: tap it for the player.
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
      body: EraCoverBackground(
        era: widget.era,
        songs: all,
        child: CustomScrollView(slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 200,
            backgroundColor: (era?.colors.last ?? Colors.black).withValues(alpha: 0.9),
            actions: [
              IconButton(
                tooltip: 'Search this era',
                icon: Icon(_searching ? Icons.search_off_rounded : Icons.search_rounded),
                onPressed: () => setState(() {
                  _searching = !_searching;
                  if (!_searching) _q.clear();
                }),
              ),
              IconButton(tooltip: 'Refresh from Bieberpedia', icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
            ],
            flexibleSpace: FlexibleSpaceBar(
              titlePadding: const EdgeInsetsDirectional.only(start: 56, bottom: 14, end: 56),
              title: Text(eraTitleText(widget.era.look, widget.era.name),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: eraTitleStyle(widget.era.look, const TextStyle(fontSize: 22))),
              background: Padding(
                padding: const EdgeInsets.fromLTRB(20, 70, 20, 50),
                child: Align(alignment: Alignment.centerLeft, child: EraCover(era: widget.era, songs: all, size: 90)),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Column(children: [
              if (_loading) const LinearProgressIndicator(minHeight: 2, color: AppColors.accent),
              if (_searching)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: TextField(
                    controller: _q,
                    autofocus: true,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: 'Search ${widget.era.name}',
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('You have $have of ${list.length}${check == 0 ? '' : ' · $check to check'}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                child: Row(children: [
                  for (final f in _Filter.values)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text(switch (f) {
                          _Filter.all => 'All',
                          _Filter.missing => 'Missing',
                          _Filter.check => 'Check',
                          _Filter.have => 'Have',
                        }),
                        selected: _filter == f,
                        onSelected: (_) => setState(() => _filter = f),
                        visualDensity: VisualDensity.compact,
                        showCheckmark: false,
                        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      ),
                    ),
                ]),
              ),
              if (hasUnreleased)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: Row(children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FilterChip(
                        label: Text('Leaked (${list.where((e) => e.status == 'leaked').length})'),
                        selected: _showLeaked,
                        onSelected: (v) => setState(() => _showLeaked = v),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FilterChip(
                        label: Text('Not leaked (${list.where((e) => e.unreleased && e.status != 'leaked').length})'),
                        selected: _showUnleaked,
                        onSelected: (v) => setState(() => _showUnleaked = v),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ]),
                ),
              if (_offline && !_loading)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(list.isEmpty ? 'Offline and nothing saved yet. Connect once to build this list.' : 'Offline: showing the saved list',
                      style: const TextStyle(color: Colors.white54, fontSize: 12)),
                ),
            ]),
          ),
          for (final g in groups.entries) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
                child: Text(g.key.toUpperCase(),
                    style: TextStyle(color: era?.accent ?? AppColors.accent, letterSpacing: 1.5, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ),
            SliverList.list(children: [
              for (final e in g.value)
                Builder(builder: (_) {
                  final f = matched[e.id] ?? EntryFiles.none;
                  final owned = _owned(e, f);
                  return ListTile(
                    dense: true,
                    leading: Icon(
                        f.located && owned
                            ? Icons.my_location_rounded
                            : owned
                                ? Icons.check_circle_rounded
                                : f.probable.isNotEmpty
                                    ? Icons.help_outline_rounded
                                    : Icons.radio_button_unchecked_rounded,
                        color: owned ? (era?.accent ?? AppColors.accent) : Colors.white38),
                    title: Row(children: [
                      Flexible(
                        child: Text(eraTitleText(widget.era.look, '${e.title}${e.version == null ? '' : '  ${e.version}'}'),
                            style: eraTitleStyle(widget.era.look, const TextStyle(fontSize: 15))),
                      ),
                      if (e.demo != null) ...[const SizedBox(width: 8), const _DemoBadge()],
                    ]),
                    subtitle: Text(
                      [
                        if (e.demo != null) e.demo!,
                        if (e.feat != null) 'with ${e.feat}',
                        if (e.status != null) _status(e.status!),
                        if (_lengths(e) != null) _lengths(e)!,
                        if (Collection.marks[e.id] == 'none') 'Marked: you don\'t have it'
                        else if (f.located) 'Located · ${f.sure.length} file${f.sure.length == 1 ? '' : 's'}'
                        else if (f.sure.isNotEmpty) '${f.sure.length} file${f.sure.length == 1 ? '' : 's'}'
                        else if (f.probable.isNotEmpty) 'Maybe: ${f.probable.first.title}'
                        else if (f.demos.isNotEmpty) 'Only a demo: ${f.demos.first.title}',
                        if (owned && f.demos.isNotEmpty) '+ ${f.demos.length} demo${f.demos.length == 1 ? '' : 's'}',
                        if (Collection.marks[e.id] == 'have' && !f.owned) 'Ticked by you',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: f.sure.isNotEmpty
                        ? IconButton(
                            tooltip: 'Play',
                            icon: const Icon(Icons.play_arrow_rounded),
                            onPressed: () => _play(f.sure.first, f.sure),
                          )
                        : null,
                    onTap: f.sure.length == 1 ? () => _play(f.sure.first, f.sure) : () => _details(e, f),
                    onLongPress: () => _details(e, f),
                  );
                }),
            ]),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ]),
      ),
    );
  }
}

/// Pick the files for one collection entry: suggestions first, then search.
class LocateSongScreen extends StatefulWidget {
  final CollectionEntry entry;
  final List<Song> songs, suggested;
  /// The tracker's versions: their description and length tell takes apart.
  final List<TrackerSong> versions;
  final Set<String> initial;
  /// Plays the file and opens the player, to check it is the right one.
  final void Function(BuildContext context, Song song)? onPlay;
  const LocateSongScreen(
      {super.key, required this.entry, required this.songs, required this.initial, required this.suggested, this.onPlay, this.versions = const []});
  @override
  State<LocateSongScreen> createState() => _LocateSongScreenState();
}

class _LocateSongScreenState extends State<LocateSongScreen> {
  late final Set<String> _picked = {...widget.initial};
  late final _q = TextEditingController(text: widget.entry.title);

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  /// " · same length as V2" when exactly one take is that long (±1 s;
  /// tracker lengths are rounded and sometimes a few seconds off).
  String _lengthMatch(Song s) {
    final same = [
      for (final t in widget.versions)
        if (t.duration != null && (t.duration!.inSeconds - s.duration.inSeconds).abs() <= 1) t,
    ];
    if (same.length != 1) return '';
    final t = same.single;
    return ' · same length as ${t.version ?? t.cleanTitle} (${t.length})';
  }

  @override
  Widget build(BuildContext context) {
    final words = _q.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.length > 1).toList();
    final sugg = {for (final s in widget.suggested) s.filePath};
    final hits = <Song>[
      ...widget.suggested,
      ...widget.songs.where((s) {
        if (sugg.contains(s.filePath) || words.isEmpty) return false;
        final hay = '${s.title} ${s.filePath.split('/').last}'.toLowerCase();
        return words.every(hay.contains);
      }).take(80),
    ];
    // Order from what was ticked on opening, so a row never jumps when you tick it.
    final picked = [for (final s in widget.songs) if (widget.initial.contains(s.filePath)) s];
    return Scaffold(
      appBar: AppBar(
        title: Text('Locate ${widget.entry.title}${widget.entry.version == null ? '' : ' ${widget.entry.version}'}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, _picked), child: Text('Done (${_picked.length})')),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _q,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search your files'),
            onChanged: (_) => setState(() {}),
          ),
        ),
        _LocateAbout(entry: widget.entry, versions: widget.versions),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text('Tick every file that is this song (several if you keep more than one take); untick what isn\'t. ▶ plays it and opens the player so you can check.',
              style: TextStyle(color: Colors.white60, fontSize: 12)),
        ),
        Expanded(
          child: ListView(children: [
            for (final s in {...picked, ...hits})
              CheckboxListTile(
                value: _picked.contains(s.filePath),
                onChanged: (on) => setState(() => on == true ? _picked.add(s.filePath) : _picked.remove(s.filePath)),
                title: Text(s.title),
                // The whole path, never cut: the folder tells takes apart.
                subtitle: Text(
                    '${s.filePath.replaceFirst(RegExp(r'^/storage/emulated/0/'), '')}\n'
                    '${s.duration.inMinutes}:${(s.duration.inSeconds % 60).toString().padLeft(2, '0')}'
                    '${_lengthMatch(s)}'
                    '${Collection.isDemo(s) ? ' · demo' : ''}'
                    '${sugg.contains(s.filePath) ? ' · suggested' : ''}',
                    style: const TextStyle(fontSize: 11)),
                secondary: widget.onPlay == null
                    ? null
                    : IconButton(
                        tooltip: 'Play and open the player',
                        icon: const Icon(Icons.play_circle_outline_rounded, color: AppColors.accent),
                        onPressed: () => widget.onPlay!(context, s),
                      ),
                controlAffinity: ListTileControlAffinity.trailing,
                dense: true,
              ),
          ]),
        ),
      ]),
    );
  }
}

/// Songs of yours whose cover can stand for [era]: the official album
/// first, then files tagged "<Era> Era".
List<Song> eraCoverSongs(CollectionEra era, List<Song> songs) {
  String n(String s) => s.toLowerCase().replaceAll(RegExp(r'\s*[\(\[].*$'), '').replaceAll(RegExp(r'[^a-z0-9]+'), '');
  final albums = {for (final a in era.albums) n(a)};
  final eraNames = {n(era.name), for (final u in era.unreleased) n(u)};
  final first = <Song>[], second = <Song>[];
  for (final s in songs) {
    if (!BieberpediaSource.isBieberSong(s) || int.tryParse(s.id) == null) continue;
    final a = n(s.album);
    if (albums.contains(a)) {
      first.add(s);
    } else if (a.endsWith('era') && eraNames.contains(a.substring(0, a.length - 3))) {
      second.add(s);
    }
  }
  return [...first, ...second];
}

/// A song of yours whose cover stands for [era]: the official album first,
/// then a file tagged "<Era> Era".
Song? eraCoverSong(CollectionEra era, List<Song> songs) {
  String n(String s) => s.toLowerCase().replaceAll(RegExp(r'\s*[\(\[].*$'), '').replaceAll(RegExp(r'[^a-z0-9]+'), '');
  final albums = {for (final a in era.albums) n(a)};
  final eraNames = {n(era.name), for (final u in era.unreleased) n(u)};
  Song? second;
  for (final s in songs) {
    if (!BieberpediaSource.isBieberSong(s) || int.tryParse(s.id) == null) continue;
    final a = n(s.album);
    if (albums.contains(a)) return s;
    if (second == null && a.endsWith('era') && eraNames.contains(a.substring(0, a.length - 3))) second = s;
  }
  return second;
}

/// The era's cover picture: the first of its songs that has one (the
/// official album, then "<Era> Era" files, then any file of yours from
/// the era's list). Remembered per era.
class EraArt {
  static final _found = <String, Uint8List?>{};
  static final _busy = <String, Future<Uint8List?>>{};
  static List<Song>? _for;

  static Future<Uint8List?> of(CollectionEra era, List<Song> songs) {
    if (!identical(songs, _for) && songs.isNotEmpty) {
      _for = songs;
      _found.clear();
      _busy.clear();
    }
    if (_found.containsKey(era.key)) return Future.value(_found[era.key]);
    return _busy[era.key] ??= () async {
      final tried = <String>{};
      Future<Uint8List?> tryAll(Iterable<Song> cands) async {
        for (final s in cands) {
          final id = int.tryParse(s.id);
          if (id == null || !tried.add(s.id)) continue;
          final b = await ArtworkCache.load(id);
          if (b != null) return b;
          if (tried.length > 40) break;
        }
        return null;
      }

      var b = await tryAll(eraCoverSongs(era, songs));
      if (b == null) {
        final list = await Collection.cached(era);
        if (list != null) {
          final m = Collection.match(list, songs);
          b = await tryAll([for (final f in m.values) ...f.sure]);
        }
      }
      if (songs.isNotEmpty) _found[era.key] = b;
      return b;
    }();
  }
}

class EraCover extends StatelessWidget {
  final CollectionEra era;
  final List<Song> songs;
  final double size;
  const EraCover({super.key, required this.era, required this.songs, this.size = 48});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: EraArt.of(era, songs),
      builder: (_, snap) => snap.data == null
          ? _gradient()
          : ClipRRect(
              borderRadius: BorderRadius.circular(size * 0.16),
              child: Image.memory(snap.data!, width: size, height: size, fit: BoxFit.cover, gaplessPlayback: true),
            ),
    );
  }

  Widget _gradient() {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: eraByKey(era.look)?.colors ?? const [Colors.grey, Colors.black],
        ),
      ),
    );
  }
}

/// The era's own cover, blurred, behind a page.
class EraCoverBackground extends StatelessWidget {
  final CollectionEra era;
  final List<Song> songs;
  final Widget child;
  const EraCoverBackground({super.key, required this.era, required this.songs, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: [
      ColoredBox(color: eraByKey(era.look)?.colors.last ?? Colors.black),
        FutureBuilder<Uint8List?>(
          future: EraArt.of(era, songs),
          builder: (_, snap) => snap.data == null
              ? const SizedBox.shrink()
              : ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                  child: Image.memory(snap.data!, fit: BoxFit.cover, gaplessPlayback: true),
                ),
        ),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x66000000), Color(0xCC000000), Color(0xEE000000)],
          ),
        ),
      ),
      child,
    ]);
  }
}

/// The tracker's versions of a song: length, dates, quality, original
/// file name and notes, so you can tell which file is which.
class TrackerVersions extends StatelessWidget {
  final List<TrackerSong> versions;
  final int max;
  final String title;
  /// Notes already shown above (Bieberpedia often has the same text).
  final String? skipNotes;
  const TrackerVersions({super.key, required this.versions, this.max = 8, this.title = 'Tracker', this.skipNotes});

  @override
  Widget build(BuildContext context) {
    if (versions.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 14),
      Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      for (final t in versions.take(max))
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${t.star ? '★ ' : ''}${t.title}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text([t.era, if (t.summary.isNotEmpty) t.summary].join(' · '), style: const TextStyle(color: Colors.white60, fontSize: 12)),
            if (t.og != null) Text('Original file: ${t.og}', style: const TextStyle(color: Colors.white60, fontSize: 12)),
            if (t.notes != null && t.notes!.trim() != skipNotes?.trim())
              Text(t.notes!.replaceAll(RegExp(r'OG Filenames?:[^\n]*\n?'), '').trim(),
                  style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.3)),
          ]),
        ),
    ]);
  }
}

/// Top of Locate: what the song is, and each version's length.
class _LocateAbout extends StatelessWidget {
  final CollectionEntry entry;
  final List<TrackerSong> versions;
  const _LocateAbout({required this.entry, required this.versions});

  @override
  Widget build(BuildContext context) {
    final notes = entry.notes;
    if ((notes == null || notes.isEmpty) && versions.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        dense: true,
        initiallyExpanded: versions.length > 1,
        title: Text(
            versions.isEmpty
                ? 'About this song'
                : 'About this song · ${versions.length} version${versions.length == 1 ? '' : 's'} in the tracker',
            style: const TextStyle(fontWeight: FontWeight.w600)),
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.3),
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (notes != null && notes.isNotEmpty) Text(notes, style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.3)),
                TrackerVersions(versions: versions, max: 12),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

/// Search every era's list (as saved) and open a song's details.
class CollectionSearchScreen extends StatefulWidget {
  const CollectionSearchScreen({super.key});
  @override
  State<CollectionSearchScreen> createState() => _CollectionSearchScreenState();
}

class _CollectionSearchScreenState extends State<CollectionSearchScreen> {
  final _q = TextEditingController();
  final _lists = <CollectionEra, List<CollectionEntry>>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await Tracker.load();
    for (final era in collectionEras) {
      final l = await Collection.cached(era);
      if (l != null && mounted) setState(() => _lists[era] = l);
    }
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = _q.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final hits = <(CollectionEra, CollectionEntry)>[
      if (words.isNotEmpty)
        for (final l in _lists.entries)
          for (final e in l.value)
            if (words.every('${e.title} ${e.version ?? ''} ${e.feat ?? ''}'.toLowerCase().contains)) (l.key, e),
    ];
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _q,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Search the collection', border: InputBorder.none),
          onChanged: (_) => setState(() {}),
        ),
      ),
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
      body: words.isEmpty
          ? const Center(child: Text('Type a title', style: TextStyle(color: Colors.white54)))
          : hits.isEmpty
              ? const Center(child: Text('Nothing in the eras you have opened', style: TextStyle(color: Colors.white54)))
              : ListView(children: [
                  for (final (era, e) in hits.take(150))
                    ListTile(
                      leading: EraCover(era: era, songs: const [], size: 40),
                      title: Row(children: [
                        Flexible(child: Text('${e.title}${e.version == null ? '' : '  ${e.version}'}')),
                        if (e.demo != null) ...[const SizedBox(width: 8), const _DemoBadge()],
                      ]),
                      subtitle: Text([
                        era.name,
                        e.group,
                        if (e.status != null) EraCollectionStatus.label(e.status!),
                        if (e.unreleased) ...{for (final t in Tracker.forEntry(e, era)) if (t.length != null) t.length!}.take(2),
                      ].join(' · ')),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => EraCollectionScreen(era: era, openEntry: e.id))),
                    ),
                ]),
    );
  }
}

class EraCollectionStatus {
  static String label(String s) => s == 'leaked' ? 'Leaked' : 'Not leaked';
}
