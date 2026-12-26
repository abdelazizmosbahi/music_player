import '../../services/app_features.dart';
import 'era_covers.dart';
import 'tracker.dart';
import '../../services/song_store.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/song_file_actions.dart';
import '../../services/task_queue.dart';
import '../../services/web_lyrics_sources.dart';
import '../instrumental/instrumental.dart';
import 'collection.dart';

enum OrganizeKind { era, instrumental, demo, rename }

/// One file to put where Bieberpedia says it belongs, or to name as the
/// tracker does.
class OrganizeMove {
  final Song song;
  final String toFolder;
  /// New album tag ("Changes Era"), or null to keep it.
  final String? album;
  final String reason;
  final OrganizeKind kind;
  /// New file name (no extension), title and version, for [OrganizeKind.rename].
  final String? newName, newTitle, newVersion;
  /// Not sure enough to do it unasked: listed unticked.
  final bool suggestion;
  const OrganizeMove(this.song, this.toFolder, this.album, this.reason,
      {this.kind = OrganizeKind.era, this.newName, this.newTitle, this.newVersion, this.suggestion = false});
  bool get instrumental => kind == OrganizeKind.instrumental;
}

/// A folder whose name doesn't say what's in it: every file in it moves
/// to [to] (its subfolders too), then the empty folder goes.
class FolderRename {
  final String from, to, reason;
  final int files;
  const FolderRename(this.from, this.to, this.reason, this.files);
}

/// Leaks in "<Era> Era" folders that Bieberpedia places in another era go
/// to that era's folder (album tag updated); an instrumental goes next to
/// its song. Files you lock are never moved. Nothing happens without your
/// OK: [plan] only lists, the screen moves what you keep ticked.
class EraOrganizer {
  static String _n(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'\s*era$'), '').replaceAll(RegExp(r'[^a-z0-9]+'), '');

  // ─── Locks (kept with the collection, so in BIEBS/collections.json) ───
  static Map<String, dynamic> get _locks =>
      Map<String, dynamic>.from(Collection.marks['locked_files'] as Map? ?? const {});

  static bool isLocked(Song s) => _locks.containsKey(s.filePath);

  static Future<void> setLocked(Song s, bool on) async {
    await Collection.marks.load();
    final m = _locks;
    on ? m[s.filePath] = 1 : m.remove(s.filePath);
    await Collection.marks.put('locked_files', m.isEmpty ? null : m);
  }

  /// The era a folder named "<Era> Era" stands for (null for any other folder).
  static CollectionEra? eraOfFolder(String name) {
    if (!name.toLowerCase().trim().endsWith(' era')) return null;
    final n = _n(name);
    for (final e in collectionEras) {
      if ({_n(e.name), e.key, for (final u in e.unreleased) _n(u), for (final a in e.albums) _n(a)}.contains(n)) return e;
    }
    return null;
  }

  static String _dir(String path) => path.substring(0, path.lastIndexOf('/'));

  /// [era]'s folder beside [parent]'s other era folders (made if missing).
  static String folderFor(String parent, CollectionEra era) {
    try {
      for (final d in Directory(parent).listSync().whereType<Directory>()) {
        if (eraOfFolder(d.path.split('/').last) == era) return d.path;
      }
    } catch (_) {}
    return '$parent/${era.name} Era';
  }

  static Future<List<OrganizeMove>> plan(List<Song> all, {void Function(String)? onStep}) async {
    await Collection.marks.load();
    // Which eras Bieberpedia puts each file in (sure matches and your picks).
    final erasOf = <String, Set<CollectionEra>>{};
    final lists = <CollectionEra, List<CollectionEntry>>{};
    final entriesOf = <String, Set<CollectionEntry>>{}; // file → Bieberpedia entries it is
    for (final era in collectionEras) {
      onStep?.call(era.name);
      final list = await Collection.cached(era) ?? (await Collection.fetch(era)).$1;
      if (list == null) continue;
      lists[era] = list;
      final m = Collection.match(list, all);
      for (final e in list) {
        for (final s in m[e.id]?.sure ?? const <Song>[]) {
          (erasOf[s.filePath] ??= {}).add(era);
          (entriesOf[s.filePath] ??= {}).add(e);
        }
      }
    }
    final moves = <OrganizeMove>[];
    final after = <String, OrganizeMove>{}; // song path → its move
    await Tracker.load();
    for (final s in all) {
      if (isLocked(s)) continue;
      final parts = s.filePath.split('/');
      if (parts.length < 3) continue;
      final here = eraOfFolder(parts[parts.length - 2]);
      if (here == null) continue; // only files already sorted by era
      // Demos follow their song's era (the demo rule below), not their own
      // recording date: Been You's 2014 Poo Bear demo stays with Purpose.
      if (Collection.isDemo(s)) continue;
      final bp = erasOf[s.filePath];
      final bpEra = bp != null && bp.length == 1 ? bp.single : null;
      // The tracker's era, when it knows the file: for sure, or by the
      // version or credits it names. Bieberpedia gives a song page's era to
      // every version on it ("Double Negative" V1 is bizzle, the Chris
      // Brown one Changes), so the tracker's version counts more.
      final tr = Tracker.forFile(s);
      final trSong = tr != null && (tr.sure || tr.named) ? tr.song : null;
      final trEra = trSong == null ? null : collectionEraOf(trSong.era);
      final pick = decideEra(bpEra, trEra, trSong?.recorded);
      if (pick == null) continue; // no info: it stays as it is
      final to = pick.era;
      final why = [
        if (bpEra != null) 'Bieberpedia: ${bpEra.name} era',
        if (trEra != null) 'Tracker: ${trEra.name} era${trSong?.recorded == null ? '' : ' (recorded ${trSong!.recorded})'}',
        if (bpEra != null && trEra != null && bpEra != trEra) '→ ${to.name}: ${pick.why}',
      ].join(' · ');
      if (to == here) {
        // Right folder, but the album tag names another era: only the tag.
        final tagEra = eraOfFolder(s.album);
        if (tagEra != null && tagEra != here) {
          moves.add(OrganizeMove(s, _dir(s.filePath), parts[parts.length - 2], '$why · album says "${s.album}"'));
        }
        continue;
      }
      final folder = folderFor(parts.sublist(0, parts.length - 2).join('/'), to);
      // The album is the folder's own name, spelled as you wrote it.
      final m = OrganizeMove(s, folder, folder.split('/').last, '$why · now in "${parts[parts.length - 2]}"');
      moves.add(m);
      after[s.filePath] = m;
    }
    // Instrumentals go to their song's folder (where it is going, if it moves).
    final byPath = {for (final s in all) s.filePath: s};
    final moving = {for (final m in moves) m.song.filePath};
    for (final e in Instrumentals.links(all).entries) {
      final song = byPath[e.key], ins = byPath[e.value];
      if (song == null || ins == null || isLocked(ins) || moving.contains(ins.filePath)) continue;
      if (!BieberpediaSource.isBieberSong(song)) continue;
      final folder = after[song.filePath]?.toFolder ?? _dir(song.filePath);
      // Never out of the collection's folder (a "2U" in another folder).
      if (_biebs(folder) == null || _biebs(folder) != _biebs(ins.filePath)) continue;
      if (_dir(ins.filePath) == folder) continue;
      final album = after[song.filePath]?.album ?? song.album;
      moves.add(OrganizeMove(ins, folder, album == ins.album ? null : album, 'Instrumental of ${song.title}',
          kind: OrganizeKind.instrumental));
      moving.add(ins.filePath);
    }
    _demos(all, lists, moves, moving, after, erasOf);
    await _renames(all, moves, entriesOf, lists);
    return moves;
  }

  /// The collection era a tracker era belongs to ("Rumoured EDM Album" →
  /// Purpose).
  static CollectionEra? collectionEraOf(String trackerEra) {
    for (final e in Tracker.eras.entries) {
      if (e.value.contains(trackerEra)) return collectionEras.where((c) => c.key == e.key).firstOrNull;
    }
    return null;
  }

  /// The years each era's songs were recorded in.
  static const _years = {
    'prefame': (2000, 2008),
    'myworld': (2009, 2010),
    'mistletoe': (2011, 2011),
    'believe': (2011, 2012),
    'journals': (2013, 2013),
    'bizzle': (2014, 2015),
    'jbxcs': (2014, 2014),
    'purpose': (2015, 2018),
    'changes': (2019, 2020),
    'justice': (2020, 2021),
    'postjustice': (2021, 2024),
    'swag': (2024, 2026),
  };

  /// When Bieberpedia and the tracker disagree, the recording date says
  /// which one is right (the era whose years it falls in); without a date,
  /// or when it fits both, the tracker is the reference.
  static ({CollectionEra era, String why})? decideEra(CollectionEra? bp, CollectionEra? tr, String? recorded) {
    if (bp == null && tr == null) return null;
    if (tr == null) return (era: bp!, why: 'Bieberpedia');
    if (bp == null || bp == tr) return (era: tr, why: 'tracker');
    final y = int.tryParse(RegExp(r'(19|20)\d\d').firstMatch(recorded ?? '')?[0] ?? '');
    bool fits(CollectionEra e) {
      final r = _years[e.key];
      return y != null && r != null && y >= r.$1 && y <= r.$2;
    }
    if (fits(bp) && !fits(tr)) return (era: bp, why: 'recorded in $y');
    if (fits(tr) && !fits(bp)) return (era: tr, why: 'recorded in $y');
    return (era: tr, why: 'the tracker');
  }

  /// ".../BIEBS" of a path (null outside it).
  static String? _biebs(String path) {
    final i = path.toLowerCase().indexOf('/biebs/');
    return i < 0 ? null : path.substring(0, i + 6);
  }

  /// "…/BIEBS/Leak updated": where the era folders are.
  static String? _leakRoot(List<Song> all) {
    for (final s in all) {
      final parts = s.filePath.split('/');
      if (parts.length > 3 && eraOfFolder(parts[parts.length - 2]) != null) return parts.sublist(0, parts.length - 2).join('/');
    }
    return null;
  }

  /// Demos go to their song's place: a leak's era folder, or the album
  /// folder of an official song (where your copy of the song is).
  static void _demos(List<Song> all, Map<CollectionEra, List<CollectionEntry>> lists, List<OrganizeMove> moves,
      Set<String> moving, Map<String, OrganizeMove> after, Map<String, Set<CollectionEra>> erasOf) {
    final root = _leakRoot(all);
    final seen = <String>{};
    for (final l in lists.entries) {
      final m = Collection.match(l.value, all);
      for (final e in l.value) {
        final f = m[e.id];
        if (f == null || f.demos.isEmpty) continue;
        // Demos stay with the leaks: the era folder of the song (official
        // songs too), never the album folder.
        if (root == null) continue;
        final folder = folderFor(root, l.key);
        for (final d in f.demos) {
          if (isLocked(d) || moving.contains(d.filePath) || !seen.add(d.filePath)) continue;
          // Already counted as a song of the era it is in ("All In It (Demo)"
          // is Bizzle's unreleased All In It): it stays.
          final hereEra = eraOfFolder(_dir(d.filePath).split('/').last);
          if (hereEra != null && (erasOf[d.filePath]?.contains(hereEra) ?? false)) continue;
          // Only demos sorted with the leaks (not your edits or other folders).
          if (!d.filePath.startsWith('$root/')) continue;
          if (_dir(d.filePath) == folder) continue;
          final album = folder.split('/').last;
          moves.add(OrganizeMove(d, folder, album == d.album ? null : album,
              '${e.demo ?? 'Demo'} of ${e.title} (${l.key.name} era)',
              kind: OrganizeKind.demo));
          moving.add(d.filePath);
        }
      }
    }
  }

  static String _alnum(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
  static final _jb = RegExp(r'^justin\s*bieber\s*[-–]?\s*', caseSensitive: false);

  /// Leaks named as the tracker does ("Hit The Ground [V1]"): sure ones are
  /// ticked, the others suggested.
  /// The Bieberpedia entry a tracker song is, by what both agree on: the
  /// original file name quoted in Bieberpedia's notes, the guest, or the
  /// song having one entry only. Never by version number (they count
  /// differently: the tracker's Double Negative V4 is Bieberpedia's V3).
  static CollectionEntry? bieberpediaEntryFor(TrackerSong t, Map<CollectionEra, List<CollectionEntry>> lists) {
    final tk = TitleKey.of(t.cleanTitle);
    final base = tk.base;
    // A remix, acoustic or live take is never the plain song's entry.
    final same = [
      for (final l in lists.values)
        for (final e in l)
          if (e.demo == null && TitleKey.of(e.title).base == base && TitleKey.of(e.title).take == tk.take) e,
    ];
    if (same.isEmpty) return null;
    String k(String x) => x.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    if (t.og != null) {
      final og = Tracker.ogKey(t.og!);
      final byOg = [for (final e in same) if (og.length > 5 && e.notes != null && k(e.notes!).contains(og)) e];
      if (byOg.length == 1) return byOg.single;
    }
    final credits = RegExp(r'\((?:by|ft\.?|feat\.?|with)\s+([^)]*)\)', caseSensitive: false).allMatches(t.title).map((m) => k(m[1]!)).join();
    if (credits.isNotEmpty) {
      final byGuest = [for (final e in same) if (e.feat != null && credits.contains(k(e.feat!.split(',').first))) e];
      if (byGuest.length == 1) return byGuest.single;
    }
    // One entry on Bieberpedia and one version in the tracker: the same.
    // (One entry but several tracker versions: which one it is, nobody says.)
    final ids = {for (final e in same) '${e.title}|${e.version}'};
    final takes = Tracker.all.where((x) => TitleKey.of(x.cleanTitle).base == base).length;
    return ids.length == 1 && takes == 1 ? same.first : null;
  }

  static Future<void> _renames(List<Song> all, List<OrganizeMove> moves, Map<String, Set<CollectionEntry>> entriesOf,
      Map<CollectionEra, List<CollectionEntry>> lists) async {
    await Tracker.load();
    final planned = {for (final m in moves) m.song.filePath: m};
    final taken = <String>{};
    for (final s in all) {
      if (isLocked(s)) continue;
      final parts = s.filePath.split('/');
      if (parts.length < 3) continue;
      final era = eraOfFolder(parts[parts.length - 2]);
      if (era == null || Instrumentals.isInstrumental(s) || Collection.isDemo(s)) continue;
      final r = Tracker.forFile(s);
      if (r == null) continue;
      final t = r.song;
      final base = fileBaseName(s.filePath);
      final keep = _jb.hasMatch(base) ? 'Justin Bieber - ' : '';
      // The title as Bieberpedia names it (one sure entry), else the tracker's.
      final es = entriesOf[s.filePath];
      // What both sources agree on first; else the one entry the file matches.
      final e = bieberpediaEntryFor(t, lists) ?? (es != null && es.length == 1 ? es.single : null);
      // Shown while playing: Bieberpedia's title, the take in the version
      // field ("V2"); a version like "Demo" you set yourself is kept.
      final title = e?.title ?? t.cleanTitle;
      // Bieberpedia's numbering when it knows the file: the collection
      // checks files against its lists (the tracker counts differently:
      // its "Double Negative [V4]" is Bieberpedia's V1 with Chris Brown).
      final v = (e != null ? e.version : t.version)?.replaceAll(RegExp(r'[\[\]]'), '').trim();
      final version = v == null || v.isEmpty ? s.version : v;
      // On disk: the original file name the tracker gives, else its title.
      final og = t.og?.replaceAll(RegExp(r'\.(mp3|wav|m4a|flac|aac|ogg)$', caseSensitive: false), '');
      final want = og ?? '$keep${t.fileNameFor(base)}';
      // Named as the original already (words you added after it stay).
      final nameOk = _alnum(base) == _alnum(want) ||
          (og != null && Tracker.ogKey(base).startsWith(Tracker.ogKey(og))) ||
          (og == null && _alnum(base.replaceFirst(_jb, '')) == _alnum(t.fileNameFor(base)));
      if (nameOk && title == s.title && version == s.version) continue;
      final name = nameOk ? base : want.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      final folder = planned[s.filePath]?.toFolder ?? _dir(s.filePath);
      final key = '$folder/${name.toLowerCase()}';
      if (!taken.add(key) || (!nameOk && File('$folder/$name${fileExtension(s.filePath)}').existsSync())) continue;
      final sameEra = (Tracker.eras[era.key] ?? const []).contains(t.era);
      // Proven by the original name, the guests or a song with one version;
      // a number in the name (perhaps written by an earlier rename) or a
      // length alone is only a suggestion.
      final proven = r.sure && {'og', 'credits', 'single'}.contains(r.by);
      moves.add(OrganizeMove(s, _dir(s.filePath), null,
          '${nameOk ? 'Title' : 'Tracker'}: ${t.title}${t.length == null ? '' : ' · ${t.length}'} (${t.era})${proven && sameEra ? '' : ' · check it'}'
          '${t.og != null && !nameOk ? '\nOriginal file name (tracker)' : ''}'
          '${title == s.title ? '' : '\nTitle → $title${e == null ? '' : ' (Bieberpedia)'}'}'
          '${version == s.version ? '' : '\nVersion → $version'}',
          kind: OrganizeKind.rename, newName: name, newTitle: title, newVersion: version, suggestion: !(proven && sameEra)));
    }
  }

  /// Album folders named as their songs' album ("JUSTICE" → "Justice (The
  /// Complete Edition)"), era folders as the collection's eras.
  static List<FolderRename> folderRenames(List<Song> all) {
    final byDir = <String, List<Song>>{};
    for (final s in all) {
      (byDir[_dir(s.filePath)] ??= []).add(s);
    }
    final out = <FolderRename>[];
    final dirs = byDir.keys.toList()..sort();
    for (final dir in dirs) {
      final parts = dir.split('/');
      final name = parts.last;
      final parent = parts.sublist(0, parts.length - 1).join('/');
      String? to;
      String reason = '';
      final era = eraOfFolder(name);
      if (era != null) {
        final want = '${era.name} Era';
        if (_alnum(want) != _alnum(name)) {
          to = want;
          reason = 'Collection era: ${era.name}';
        }
      } else if ({'STUDIO ALBUM', 'OFFICIAL'}.contains(parent.split('/').last.toUpperCase())) {
        // Songs in subfolders (CD 1, CD 2) count for the album folder.
        final songs = [for (final e in byDir.entries) if (e.key == dir || e.key.startsWith('$dir/')) ...e.value];
        final counts = <String, int>{};
        for (final s in songs) {
          final a = s.album.trim();
          if (a.isEmpty || a.toLowerCase() == '<unknown>') continue;
          counts[a] = (counts[a] ?? 0) + 1;
        }
        if (counts.isEmpty) continue;
        final top = (counts.entries.toList()..sort((a, b) => b.value - a.value)).first;
        if (top.value * 10 < songs.length * 6) continue; // no clear album
        final want = top.key.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
        // Same name in other letters can't be told apart by Android: skip.
        if (_alnum(want) != _alnum(name)) {
          to = want;
          reason = '${top.value} of ${songs.length} songs: album "${top.key}"';
        }
      }
      if (to == null) continue;
      if (Directory('$parent/$to').existsSync()) continue; // never merge into another folder
      final n = [for (final e in byDir.entries) if (e.key == dir || e.key.startsWith('$dir/')) ...e.value].length;
      if (out.any((f) => dir.startsWith('${f.from}/'))) continue;
      out.add(FolderRename(dir, '$parent/$to', reason, n));
    }
    return out;
  }

  // ─── Names given by LocalWave, so they can be put back ───
  // Kept in BIEBS too, so a reinstall (or the other build) can still put
  // names back.
  static final renamed = SongStore('renamed_files', // new path → {name, title}
      mirror: '/storage/emulated/0/ASIZ/1_emotion/1 emotion/BIEBS/renamed_files.json');

  static Future<Song> rename(WidgetRef ref, Song s, String name, String title, [String? version]) async {
    await renamed.load();
    // A second rename keeps the very first name (read before the file
    // moves: its entry follows the file).
    final first = Map<String, dynamic>.from(
        renamed[s.filePath] as Map? ?? {'name': fileBaseName(s.filePath), 'title': s.title, 'version': s.version});
    var out = s;
    if (title != s.title || (version != null && version != s.version)) {
      final edited = out.copyWith(title: title, version: version ?? s.version);
      await saveSongEdits(ref, out, edited);
      out = edited;
    }
    out = await renameSongFile(ref, out, name);
    await renamed.put(out.filePath, first);
    return out;
  }

  static Future<void> putBack(WidgetRef ref, Song s) async {
    await renamed.load();
    final m = renamed[s.filePath] as Map?;
    if (m == null) return;
    var out = s;
    final title = m['title'] is String ? m['title'] as String : s.title;
    final version = m['version'] is String ? m['version'] as String : s.version;
    if (title != s.title || version != s.version) {
      final edited = out.copyWith(title: title, version: version);
      await saveSongEdits(ref, out, edited);
      out = edited;
    }
    await renamed.put(s.filePath, null);
    await renameSongFile(ref, out, m['name'] as String);
  }

  /// Moves every file of [f.from] into [f.to] (same subfolders), then
  /// covers and lyrics files, then removes the empty folders.
  static Future<void> renameFolder(WidgetRef ref, FolderRename f, List<Song> all) async {
    for (final s in all.where((s) => s.filePath.startsWith('${f.from}/'))) {
      if (isLocked(s)) continue;
      final rel = _dir(s.filePath).substring(f.from.length);
      final to = '${f.to}$rel';
      await Directory(to).create(recursive: true);
      await moveSongFile(ref, s, to);
    }
    final old = Directory(f.from);
    if (!old.existsSync()) return;
    for (final e in old.listSync(recursive: true).whereType<File>()) {
      final rel = e.path.substring(f.from.length);
      final ext = fileExtension(e.path).toLowerCase();
      // Covers, lyrics, notes: they belong with the songs.
      if (!{'.jpg', '.jpeg', '.png', '.webp', '.lrc', '.txt', '.nfo', '.cue'}.contains(ext)) continue;
      await Directory(_dir('${f.to}$rel')).create(recursive: true);
      try {
        await e.rename('${f.to}$rel');
      } catch (_) {}
    }
    // Only empty folders are removed: anything left stays where it was.
    for (final d in old.listSync(recursive: true).whereType<Directory>().toList().reversed) {
      try {
        if (d.listSync().isEmpty) d.deleteSync();
      } catch (_) {}
    }
    try {
      if (old.listSync().isEmpty) old.deleteSync();
    } catch (_) {}
  }
}

/// Lists what [EraOrganizer] would do; you untick or lock, then go.
class EraOrganizerScreen extends ConsumerStatefulWidget {
  const EraOrganizerScreen({super.key});
  @override
  ConsumerState<EraOrganizerScreen> createState() => _EraOrganizerScreenState();
}

class _EraOrganizerScreenState extends ConsumerState<EraOrganizerScreen> {
  List<OrganizeMove>? _moves;
  List<FolderRename> _folders = const [];
  final _off = <String>{}; // unticked: file paths, and folder paths
  String _step = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
    final m = await EraOrganizer.plan(all, onStep: (s) {
      if (mounted) setState(() => _step = s);
    });
    await EraOrganizer.renamed.load();
    if (!mounted) return;
    setState(() {
      _moves = m;
      _folders = EraOrganizer.folderRenames(all);
      // Suggestions wait for your tick.
      _off.addAll([for (final x in m) if (x.suggestion) x.song.filePath]);
    });
  }

  static String _short(String p) => p.replaceFirst(RegExp(r'^/storage/emulated/0/'), '');

  Future<void> _lock(OrganizeMove m) async {
    await EraOrganizer.setLocked(m.song, true);
    if (!mounted) return;
    setState(() => _moves!.remove(m));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('"${m.song.title}" is locked: it stays as it is'),
      action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            await EraOrganizer.setLocked(m.song, false);
            _load();
          }),
    ));
  }

  Future<void> _run() async {
    final todo = [for (final m in _moves!) if (!_off.contains(m.song.filePath)) m];
    final folders = [for (final f in _folders) if (!_off.contains(f.from)) f];
    final n = todo.length + folders.length;
    if (n == 0) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Do $n change${n == 1 ? '' : 's'}?'),
        content: const Text('Files move to their folder, get their era as album or the tracker\'s name; folders get their album\'s name. '
            'Original info is kept (restore it from the song menu), and renamed files can be put back here.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Go')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (!await ensureMusicFileAccess()) return;
    final jobs = <(String, Future<void> Function())>[
      for (final m in todo)
        (
          m.song.title,
          () async {
            var s = m.song;
            // Into an era folder: that era's cover and album, from your Covers folder.
            final era = AppFeatures.isOn(Feature.eraCovers) ? EraCovers.eraOf(m.toFolder) : null;
            final cover = era == null ? null : await EraCovers.pngFor(era, m.toFolder);
            // The tag first: if anything stops halfway, the file is still where it was.
            if ((m.album != null && m.album != s.album) || cover != null) {
              await saveSongEdits(ref, s, s.copyWith(album: m.album ?? s.album), newArtSource: cover);
              s = s.copyWith(album: m.album ?? s.album);
            }
            if (m.kind == OrganizeKind.rename) {
              s = await EraOrganizer.rename(ref, s, m.newName!, m.newTitle!, m.newVersion);
            }
            if (m.toFolder != s.filePath.substring(0, s.filePath.lastIndexOf('/'))) {
              await Directory(m.toFolder).create(recursive: true);
              await moveSongFile(ref, s, m.toFolder);
            }
          }
        ),
      // Folders last: by then their files are the ones that stay.
      for (final f in folders)
        (
          f.from.split('/').last,
          () async {
            final all = await ref.read(mediaRepositoryProvider).getAllSongs();
            await EraOrganizer.renameFolder(ref, f, all);
          }
        ),
    ];
    TaskQueue.instance.run<(String, Future<void> Function())>(
      'Organizing BIEBS',
      jobs,
      (j) => j.$2(),
      summary: (task) => '${task.done - task.failed} change${task.done - task.failed == 1 ? '' : 's'} done',
    );
    if (mounted) Navigator.pop(context);
  }

  Widget _header(String text, [String? sub]) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text.toUpperCase(), style: const TextStyle(color: AppColors.accent, letterSpacing: 1.2, fontSize: 12, fontWeight: FontWeight.w700)),
          if (sub != null) Text(sub, style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ]),
      );

  Widget _tile(OrganizeMove m) {
    final here = m.song.filePath.substring(0, m.song.filePath.lastIndexOf('/'));
    return CheckboxListTile(
      value: !_off.contains(m.song.filePath),
      onChanged: (v) => setState(() => v == true ? _off.remove(m.song.filePath) : _off.add(m.song.filePath)),
      controlAffinity: ListTileControlAffinity.leading,
      dense: true,
      title: Text(m.song.title),
      subtitle: Text(
          '${m.reason}\n${_short(m.song.filePath)}'
          '${m.newName != null ? '\nName → ${m.newName}${fileExtension(m.song.filePath)}' : ''}'
          '${m.toFolder == here ? (m.kind == OrganizeKind.rename ? '' : '\nStays in this folder') : '\n→ ${_short(m.toFolder)}'}'
          '${m.album == null ? '' : '\nAlbum: ${m.song.album} → ${m.album}'}',
          style: const TextStyle(fontSize: 11)),
      secondary: IconButton(
        tooltip: 'Lock: never move or rename this file',
        icon: const Icon(Icons.lock_open_rounded),
        onPressed: () => _lock(m),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final moves = _moves;
    final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    final on = moves == null
        ? 0
        : moves.where((m) => !_off.contains(m.song.filePath)).length + _folders.where((f) => !_off.contains(f.from)).length;
    List<OrganizeMove> of(Set<OrganizeKind> k) => [for (final m in moves ?? const <OrganizeMove>[]) if (k.contains(m.kind)) m];
    final eraMoves = of({OrganizeKind.era, OrganizeKind.instrumental});
    final demos = of({OrganizeKind.demo});
    final renames = of({OrganizeKind.rename});
    final renamedSongs = [for (final s in all) if (EraOrganizer.renamed[s.filePath] is Map) s];
    final empty = moves != null && moves.isEmpty && _folders.isEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Organize by era')),
      bottomNavigationBar: moves == null || empty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(onPressed: on == 0 ? null : _run, child: Text('Go ($on)')),
              ),
            ),
      body: moves == null
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(color: AppColors.accent),
                const SizedBox(height: 12),
                Text(_step.isEmpty ? 'Checking your files…' : 'Checking $_step…'),
              ]),
            )
          : ListView(children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text('Nothing changes until you tap Go. Untick what should stay; 🔒 locks a file so it is never moved or renamed.',
                    style: TextStyle(color: Colors.white60, fontSize: 12)),
              ),
              if (empty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Everything is where Bieberpedia places it, named as the tracker does.', textAlign: TextAlign.center),
                ),
              if (eraMoves.isNotEmpty) ...[
                _header('To their era (${eraMoves.length})', 'Bieberpedia places them in another era; instrumentals go next to their song'),
                for (final m in eraMoves) _tile(m),
              ],
              if (demos.isNotEmpty) ...[
                _header('Demos (${demos.length})', 'Next to their song: the era folder of a leak, the album folder of an official song'),
                for (final m in demos) _tile(m),
              ],
              if (renames.isNotEmpty) ...[
                _header('Names from the tracker (${renames.length})',
                    'Ticked when the original file name, or the version and length, prove it; "check it" ones wait for you'),
                for (final m in renames) _tile(m),
              ],
              if (_folders.isNotEmpty) ...[
                _header('Folder names (${_folders.length})', 'Album folders as their album, era folders as the collection'),
                for (final f in _folders)
                  CheckboxListTile(
                    value: !_off.contains(f.from),
                    onChanged: (v) => setState(() => v == true ? _off.remove(f.from) : _off.add(f.from)),
                    controlAffinity: ListTileControlAffinity.leading,
                    dense: true,
                    title: Text('${f.from.split('/').last}  →  ${f.to.split('/').last}'),
                    subtitle: Text('${f.reason} · ${f.files} file${f.files == 1 ? '' : 's'}\n${_short(f.from)}',
                        style: const TextStyle(fontSize: 11)),
                  ),
              ],
              if (renamedSongs.isNotEmpty) ...[
                _header('Renamed by LocalWave (${renamedSongs.length})', 'Put a file back to the name it had'),
                for (final s in renamedSongs)
                  ListTile(
                    dense: true,
                    title: Text(fileBaseName(s.filePath)),
                    subtitle: Text('Was: ${(EraOrganizer.renamed[s.filePath] as Map)['name']}', style: const TextStyle(fontSize: 11)),
                    trailing: TextButton(
                      onPressed: () async {
                        await EraOrganizer.putBack(ref, s);
                        if (mounted) setState(() {});
                      },
                      child: const Text('Put back'),
                    ),
                  ),
              ],
              const SizedBox(height: 16),
            ]),
    );
  }
}
