// Plans how to tidy a computer copy of BIEBS (and a Poo Bear leaks folder)
// with LocalWave's own matching, so the files are known by the collection
// as soon as they are back on the phone. Run:
//   flutter test tool/pc_organize_test.dart --dart-define=ORG=<work dir>
// <work dir> holds files.json (from scan.py), bp/*.json (Bieberpedia lists
// cached by the app) and collections.json; plan.json is written there.
// Nothing here touches a file: apply.py does, from plan.json.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/song.dart';
import 'package:localwave/features/collection/collection.dart';
import 'package:localwave/features/collection/era_organizer.dart';
import 'package:localwave/features/collection/tracker.dart';
import 'package:localwave/features/instrumental/instrumental.dart';
import 'package:localwave/services/web_lyrics_sources.dart';

const phone = '/storage/emulated/0/ASIZ/1_emotion/1 emotion/';
const pooRoot = 'Poo Bear - LEAK/';

String _dir(String p) => p.substring(0, p.lastIndexOf('/'));
String _name(String p) => p.split('/').last;
String _base(String p) => _name(p).replaceAll(RegExp(r'\.[^.]+$'), '');
String _ext(String p) => RegExp(r'\.[^.]+$').firstMatch(_name(p))?[0] ?? '';
String _safe(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Where a file is for the app's matching: Poo Bear files as if they sat in
/// BIEBS' demo folder (they are demos for Justin when they match his songs).
String _phonePath(String rel) =>
    rel.startsWith(pooRoot) ? '${phone}BIEBS/Leak updated/Poo Bear JB Demos/${_name(rel)}' : '$phone$rel';

Song _song(Map r, String path, {String? title, String? version}) => Song(
      id: path,
      title: title ?? r['title'] as String,
      artist: r['artist'] as String,
      album: r['album'] as String,
      filePath: path,
      duration: Duration(milliseconds: r['ms'] as int),
      dateAdded: DateTime(2026),
      version: version ?? r['version'] as String,
    );

/// "Changes" → "Changes Era" folder; EDM stays its own folder.
String eraFolder(CollectionEra e, String? trackerEra) =>
    trackerEra == 'Rumoured EDM Album' ? 'Rumoured EDM Album Era' : '${e.name} Era';

/// "Justin Bieber - Under The Mistletoe (2011)" → album folder name.
String albumFolder(String old, List<Map> files) {
  final counts = <String, int>{};
  for (final f in files) {
    final a = (f['album'] as String).trim();
    if (a.isEmpty || a.toLowerCase().contains('unknown')) continue;
    counts[a] = (counts[a] ?? 0) + 1;
  }
  if (counts.isNotEmpty) {
    final top = (counts.entries.toList()..sort((a, b) => b.value - a.value)).first;
    if (top.value * 10 >= files.length * 6) return _safe(top.key);
  }
  return _safe(old.replaceFirst(RegExp(r'^Justin Bieber - '), '').replaceAll(RegExp(r'\s*-?\s*\(?\d{4}\)?$'), ''));
}

void main() {
  test('plan', () {
    final work = const String.fromEnvironment('ORG');
    expect(work, isNotEmpty, reason: 'pass --dart-define=ORG=<work dir>');
    final rows = (jsonDecode(File('$work/files.json').readAsStringSync()) as List).cast<Map>();
    Tracker.setAll([
      for (final m in jsonDecode(File('assets/tracker.json').readAsStringSync()) as List) TrackerSong.fromJson(m as Map)
    ]);
    final marks = Map<String, dynamic>.from(jsonDecode(File('$work/collections.json').readAsStringSync()) as Map);
    Collection.marks.debugUse(marks);
    Instrumentals.store.debugUse({});
    final lists = <CollectionEra, List<CollectionEntry>>{
      for (final e in collectionEras)
        if (File('$work/bp/${e.key}.json').existsSync())
          e: [for (final m in jsonDecode(File('$work/bp/${e.key}.json').readAsStringSync()) as List) CollectionEntry.fromJson(m as Map)],
    };

    // ── Who each file is now ──
    final audio = [for (final r in rows) if (!(r['rel'] as String).contains('/STEMS/')) r];
    final songs = [for (final r in audio) _song(r, _phonePath(r['rel'] as String))];
    final byPath = {for (var i = 0; i < songs.length; i++) songs[i].filePath: audio[i]};

    // Bieberpedia: file → (era, entry); demos: file → (era, entry).
    Map<String, List<(CollectionEra, CollectionEntry)>> sureOf(List<Song> all) {
      final out = <String, List<(CollectionEra, CollectionEntry)>>{};
      for (final l in lists.entries) {
        final m = Collection.match(l.value, all);
        for (final e in l.value) {
          for (final s in m[e.id]?.sure ?? const <Song>[]) {
            (out[s.filePath] ??= []).add((l.key, e));
          }
        }
      }
      return out;
    }

    Map<String, List<(CollectionEra, CollectionEntry)>> demosOf(List<Song> all) {
      final out = <String, List<(CollectionEra, CollectionEntry)>>{};
      for (final l in lists.entries) {
        final m = Collection.match(l.value, all);
        for (final e in l.value) {
          for (final s in m[e.id]?.demos ?? const <Song>[]) {
            (out[s.filePath] ??= []).add((l.key, e));
          }
        }
      }
      return out;
    }

    final sure = sureOf(songs);
    final demos = demosOf(songs);
    const dbg = String.fromEnvironment('DBG');
    if (dbg.isNotEmpty) {
      for (final s in songs.where((s) => s.filePath.contains(dbg))) {
        // ignore: avoid_print
        print('DBG ${s.filePath} title=${s.title} artist=${s.artist} demo=${Collection.isDemo(s)} '
            'key=${TitleKey.of(s.title).full}/${TitleKey.of(s.title).base} sure=${sure[s.filePath]?.map((x) => x.$2.id)} demos=${demos[s.filePath]?.map((x) => x.$2.id)} tr=${Tracker.forFile(s)?.song.title}');
      }
      for (final l in lists.entries) {
        for (final e in l.value.where((e) => e.title.toLowerCase().contains('swap') || e.title == '22')) {
          // ignore: avoid_print
          print('ENTRY ${l.key.key} ${e.id} unreleased=${e.unreleased} demo=${e.demo}');
        }
      }
    }
    final links = Instrumentals.links(songs); // song path → instrumental path
    final insOf = {for (final e in links.entries) e.value: e.key};

    final plan = <Map<String, dynamic>>[];
    final check = <Map<String, dynamic>>[];
    final newPath = <String, String>{}; // phone path now → phone path after

    String? leakRootFor(String rel) => rel.startsWith('BIEBS/') ? 'BIEBS/Leaks' : null;

    for (var i = 0; i < songs.length; i++) {
      final s = songs[i];
      final r = audio[i];
      final rel = r['rel'] as String;
      final parts = rel.split('/');
      final top = parts.length > 1 ? parts[1] : '';
      var folder = _dir(rel);
      var name = _base(rel);
      String? title, version, album;
      final why = <String>[];
      final ext = _ext(rel);

      // Junk in the version tag ("www.SongsLover.com").
      final v0 = (r['version'] as String).trim();
      if (RegExp(r'www\.|\.com|\.pk', caseSensitive: false).hasMatch(v0)) {
        version = '';
        why.add('website removed from version');
      }

      final bp = sure[s.filePath] ?? const [];
      final bpOne = bp.length == 1 ? bp.single : null;
      final tr = Tracker.forFile(s);
      final trOk = tr != null && (tr.sure || tr.named);

      /// A demo of one of his songs: to that song's era folder, named and
      /// tagged as a demo. False when the song isn't known.
      bool routeDemo(bool isPoo) {
        // The demo entry itself first ("22 · Poo Bear demo"), else the song
        // it's a demo of; of several, the one with exactly this title.
        (CollectionEra, CollectionEntry)? target = bpOne != null && bpOne.$2.demo != null ? bpOne : null;
        if (target == null) {
          var dm = demos[s.filePath] ?? const <(CollectionEra, CollectionEntry)>[];
          if (dm.length > 1) {
            final k = TitleKey.of(BieberpediaSource.cleanTitle(s)).full;
            dm = [for (final d in dm) if (TitleKey.of(d.$2.title, version: d.$2.version).full == k) d];
          }
          if (dm.length == 1) target = dm.single;
        }
        // Someone else singing his song (a Poo Bear file the app took for
        // the song itself): a demo of that song.
        final poo0 = isPoo || RegExp(r'poo(h)? ?bear', caseSensitive: false).hasMatch('${s.artist} ${_base(rel)}');
        if (target == null && poo0 && bpOne != null) target = bpOne;
        if (target == null) return false;
        final e = target.$2;
        folder = 'BIEBS/Leaks/${eraFolder(target.$1, null)}';
        title = e.title;
        version = 'Demo';
        final poo = isPoo || RegExp(r'poo(h)? ?bear', caseSensitive: false).hasMatch(s.artist);
        final by = e.demoBy ?? (poo ? 'Poo Bear' : null);
        name = _safe('${e.title} (${by == null ? 'Demo' : '$by demo'})');
        album = '${target.$1.name} Era';
        why.add('Demo of ${e.title} (${target.$1.name} era, ${e.group})');
        return true;
      }

      // Your own edits ("ASIZ EDIT") wherever they are: with the edits.
      final isEdit = RegExp(r'\basiz\b', caseSensitive: false).hasMatch(_base(rel)) && !rel.startsWith(pooRoot);
      // A file named as an original leak file: a leak, even in an album folder.
      final ogLeak = tr != null && tr.sure && tr.song.og != null && Tracker.ogKey(_base(rel)) == Tracker.ogKey(tr.song.og!);
      final inOfficial = rel.startsWith('BIEBS/STUDIO ALBUM/') || rel.startsWith('BIEBS/SINGLES/');

      if (inOfficial && isEdit) {
        folder = 'BIEBS/Edits';
      } else if (inOfficial && !ogLeak) {
        // ── Official ──
        if (rel.startsWith('BIEBS/SINGLES/')) {
          folder = 'BIEBS/Official/Singles';
        } else {
          final albumDir = parts.sublist(0, 3).join('/');
          final inAlbum = [for (final x in audio) if ((x['rel'] as String).startsWith('$albumDir/')) x];
          final sub = parts.length > 4 ? '/${parts.sublist(3, parts.length - 1).join('/')}' : '';
          folder = 'BIEBS/Official/${albumFolder(parts[2], inAlbum)}$sub';
        }
        // His own songs credit him: a Poo Bear demo doesn't.
        final byPoo = !s.artist.toLowerCase().contains('bieber') &&
            !rel.startsWith('BIEBS/SINGLES/') &&
            RegExp(r'poo(h)? ?bear', caseSensitive: false).hasMatch('${s.artist} ${_base(rel)}');
        if ((byPoo || Collection.isDemo(s)) && !Instrumentals.isInstrumental(s)) {
          // Someone's demo kept with the album: to the song's era, as a demo.
          if (!routeDemo(false)) check.add({'rel': rel, 'why': 'demo in an album folder, song not found: left there'});
        } else if (bpOne != null && !bpOne.$2.unreleased) {
          final e = bpOne.$2;
          title = e.title;
          // A clean file name: the song's own title (and guests).
          final feat = e.feat == null ? '' : ' (feat. ${e.feat})';
          final want = _safe('${e.title}$feat');
          if (!Collection.isDemo(s) && !Instrumentals.isInstrumental(s)) name = want;
          why.add('Bieberpedia: ${e.title} (${e.group})');
        }
      } else if (rel.startsWith('BIEBS/Leak updated/') || rel.startsWith(pooRoot) || ogLeak) {
        // ── Leaks and demos ──
        final isPoo = rel.startsWith(pooRoot);
        final dm = demos[s.filePath] ?? const [];
        final demoOne = dm.length == 1 ? dm.single : null;
        final here = isPoo ? null : EraOrganizer.eraOfFolder(parts.length > 3 ? parts[2] : '');
        final sub = parts.length > 3 ? parts[2] : '';
        if (Collection.isDemo(s) || isPoo || sub.toLowerCase().contains('demo')) {
          if (!routeDemo(isPoo)) {
            if (isPoo) {
              final sub = rel.substring(pooRoot.length);
              folder = 'Poo Bear Leaks${sub.contains('/') ? '/${_dir(sub)}' : ''}';
              if ((demos[s.filePath] ?? const []).length > 1) {
                check.add({'rel': rel, 'why': 'demo of several songs: ${demos[s.filePath]!.map((d) => d.$2.title).join(', ')}'});
              }
            } else if (trOk && tr.sure) {
              // Not a Bieberpedia demo, but the tracker knows the file exactly.
              final era = EraOrganizer.collectionEraOf(tr.song.era);
              folder = 'BIEBS/Leaks/${era == null ? 'Demos' : eraFolder(era, tr.song.era)}';
              album = era == null ? null : folder.split('/').last;
              title = bpOne?.$2.title ?? tr.song.cleanTitle;
              final vv = tr.song.version?.replaceAll(RegExp(r'[\[\]]'), '').trim();
              version = vv == null || vv.isEmpty ? 'Demo' : vv;
              name = _safe((tr.song.og ?? tr.song.fileNameFor(_base(rel))).replaceAll(RegExp(r'\.(mp3|wav|m4a|flac)$', caseSensitive: false), ''));
              why.add('Tracker: ${tr.song.title} (${tr.song.era})');
            } else {
              folder = 'BIEBS/Leaks/Demos';
              check.add({'rel': rel, 'why': 'demo, song not found on Bieberpedia'});
            }
          }
        } else if (Instrumentals.isInstrumental(s) && insOf[s.filePath] != null) {
          // Next to its song (planned below, once the song has its place).
        } else if (here != null || sub.endsWith('Era') || parts.length == 3 || ogLeak) {
          // A leak: its era by Bieberpedia and the tracker.
          final trSong = trOk ? tr.song : null;
          final trEra = trSong == null ? null : EraOrganizer.collectionEraOf(trSong.era);
          final pick = EraOrganizer.decideEra(bpOne?.$1, trEra, trSong?.recorded);
          final era = pick?.era ?? here;
          if (era != null) {
            folder = 'BIEBS/Leaks/${eraFolder(era, trSong?.era ?? (sub.startsWith('Rumoured') ? 'Rumoured EDM Album' : null))}';
            album = folder.split('/').last;
          } else {
            folder = 'BIEBS/Leaks/${_safe(sub.isEmpty ? 'Unsorted' : sub)}';
            check.add({'rel': rel, 'why': 'era unknown (no Bieberpedia or tracker match)'});
          }
          // Sure, or named by the people credited ("FT. CHRIS BROWN") in the file.
          final creditWords = RegExp(r'\((?:by|ft\.?|feat\.?|with)\s+([^)]*)\)', caseSensitive: false)
              .allMatches(trSong?.title ?? '')
              .expand((m) => m[1]!.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
              .where((w) => w.length > 2)
              .toList();
          final said = '${s.title} ${s.artist} ${_base(rel)}'.toLowerCase();
          final byCredits = trSong != null && tr!.named && creditWords.isNotEmpty && creditWords.every(said.contains);
          if (trSong != null && (tr!.sure || byCredits)) {
            title = bpOne?.$2.title ?? trSong.cleanTitle;
            // Bieberpedia's numbering when it knows the file (the app checks
            // your files against its lists; the tracker counts differently).
            final vv = (bpOne != null ? bpOne.$2.version : trSong.version)?.replaceAll(RegExp(r'[\[\]]'), '').trim();
            if (vv != null && vv.isNotEmpty) version = vv;
            name = _safe((trSong.og ?? trSong.fileNameFor(_base(rel))).replaceAll(RegExp(r'\.(mp3|wav|m4a|flac)$', caseSensitive: false), ''));
            why.add('Tracker: ${trSong.title}${trSong.og == null ? '' : ' (original file name)'}');
          } else if (bpOne != null) {
            title = bpOne.$2.title;
            final vv = bpOne.$2.version?.replaceAll(RegExp(r'[\[\]]'), '').trim();
            if (vv != null && vv.isNotEmpty) version = vv;
            why.add('Bieberpedia: ${bpOne.$2.title}');
            if (tr != null && !tr.sure) check.add({'rel': rel, 'why': 'tracker version not sure: ${tr.song.title}'});
          } else if (tr != null) {
            check.add({'rel': rel, 'why': 'maybe ${tr.song.title} (${tr.song.length}) — not sure'});
          }
          if (pick != null) why.add('era: ${era!.name} (${pick.why})');
        } else if (sub == 'Covers') {
          folder = 'BIEBS/Leaks/Covers';
        } else if (sub == 'SNIP PACK') {
          folder = 'BIEBS/Leaks/Snippets';
        }
        if (parts.length == 3 && !isPoo && rel.toLowerCase().contains('voice-message')) folder = 'BIEBS/Leaks/Snippets';
      } else if (top == 'MY EDITS') {
        folder = 'BIEBS/Edits';
      } else if (top == 'ai clone') {
        folder = 'BIEBS/Edits/AI clone';
      } else if (top == 'Soundzxjb' || top == 'endofnight') {
        folder = 'BIEBS/Edits/$top';
      } else if (parts.length == 2) {
        folder = 'BIEBS/Other';
      } else if (top == 'ins') {
        folder = 'BIEBS/Leaks/Instrumentals';
      }
      final to = '$folder/${_safe(name)}$ext';
      newPath[s.filePath] = to.startsWith(pooRoot) || to.startsWith('Poo Bear Leaks') ? to : '$phone$to';
      plan.add({
        'from': rel,
        'to': to,
        if (title != null && title != s.title) 'title': title,
        if (version != null && version != v0) 'version': version,
        if (album != null && album != r['album']) 'album': album,
        if (why.isNotEmpty) 'why': why.join(' · '),
      });
    }

    // Instrumentals: next to their song, wherever it goes.
    for (final p in plan) {
      final from = _phonePath(p['from'] as String);
      final songPath = insOf[from];
      if (songPath == null) continue;
      final songPlan = plan.firstWhere((x) => _phonePath(x['from'] as String) == songPath);
      final dir = _dir(songPlan['to'] as String);
      if (!dir.startsWith('BIEBS/')) continue;
      p['to'] = '$dir/${_name(p['from'] as String)}';
      p['why'] = 'Instrumental of ${_base(songPlan['to'] as String)}';
      if (songPlan['album'] != null) p['album'] = songPlan['album'];
    }

    // Two files to one name: the second keeps its own name.
    final used = <String>{};
    for (final p in plan) {
      var to = (p['to'] as String).toLowerCase();
      if (!used.add(to)) {
        p['to'] = '${_dir(p['to'] as String)}/${_name(p['from'] as String)}';
        used.add((p['to'] as String).toLowerCase());
        check.add({'rel': p['from'], 'why': 'another file has the same name in the same folder'});
      }
    }

    // ── Check: after the move the app must know every file as before ──
    final after = <Song>[];
    final afterOf = <String, String>{}; // new phone path → old phone path
    for (var i = 0; i < plan.length; i++) {
      final p = plan[i];
      final r = audio[i];
      final to = p['to'] as String;
      final path = to.startsWith('Poo Bear Leaks') ? '${phone}PooBearLeaks/${_name(to)}' : '$phone$to';
      afterOf[path] = songs[i].filePath;
      after.add(_song(r, path, title: p['title'] as String?, version: p['version'] as String?));
    }
    // Your located files follow them.
    final moved = <String, dynamic>{};
    for (final e in marks.entries) {
      final v = e.value;
      moved[e.key] = v is Map
          ? {for (final k in v.keys) (newPath[k] ?? k): v[k]}
          : v;
    }
    Collection.marks.debugUse(moved);
    final sureAfter = sureOf(after);
    final demosAfter = demosOf(after);
    var lost = 0;
    for (var i = 0; i < plan.length; i++) {
      final before = {...?sure[songs[i].filePath]?.map((x) => x.$2.id)};
      final beforeD = {...?demos[songs[i].filePath]?.map((x) => x.$2.id)};
      final a = after[i];
      final now = {...?sureAfter[a.filePath]?.map((x) => x.$2.id)};
      final nowD = {...?demosAfter[a.filePath]?.map((x) => x.$2.id)};
      // Every song known before is still known (as the song, or its demo),
      // or the file now names one of the songs it could be (V1 or V2: V2).
      final all0 = {...before, ...beforeD}, all1 = {...now, ...nowD};
      final keeps = all0.every(all1.contains) || (all1.isNotEmpty && all1.every(all0.contains));
      if (!keeps) {
        lost++;
        final p = plan[i];
        check.add({'rel': p['from'], 'why': 'would not be recognised the same after the change: kept as it is (was ${[...before, ...beforeD].join(' / ')}, would be ${[...now, ...nowD].join(' / ')})'});
        p['to'] = '${_dir(p['to'] as String)}/${_name(p['from'] as String)}';
        p.remove('title');
        p.remove('version');
      }
    }
    var gained = 0;
    for (var i = 0; i < plan.length; i++) {
      final before = (sure[songs[i].filePath]?.length ?? 0) + (demos[songs[i].filePath]?.length ?? 0);
      final now = (sureAfter[after[i].filePath]?.length ?? 0) + (demosAfter[after[i].filePath]?.length ?? 0);
      if (now > before) gained++;
    }
    File('$work/plan.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert({
      'plan': plan,
      'check': check,
      'marks': moved,
      'stats': {'files': plan.length, 'lost_then_kept': lost, 'newly_known': gained},
    }));
    // ignore: avoid_print
    print('files ${plan.length} · check ${check.length} · kept as is (would be lost) $lost · newly recognised $gained');
  });
}
