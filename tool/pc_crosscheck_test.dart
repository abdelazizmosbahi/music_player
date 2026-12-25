// For every file the tracker knows for sure, finds its Bieberpedia entry by
// what both sources agree on (the original file name in Bieberpedia's
// notes, the guests credited, or a song with a single version) and lists
// files whose title/version tag points at another entry.
//   flutter test tool/pc_crosscheck_test.dart --dart-define=ORG=<work dir>
// Writes fixes.json: [{rel, title, version, why}].
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/song.dart';
import 'package:localwave/features/collection/collection.dart';
import 'package:localwave/features/collection/tracker.dart';

const phone = '/storage/emulated/0/ASIZ/1_emotion/1 emotion/';

String key(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

void main() {
  test('crosscheck', () {
    final work = const String.fromEnvironment('ORG');
    Tracker.setAll([
      for (final m in jsonDecode(File('assets/tracker.json').readAsStringSync()) as List) TrackerSong.fromJson(m as Map)
    ]);
    final entries = <(CollectionEra, CollectionEntry)>[
      for (final e in collectionEras)
        if (File('$work/bp/${e.key}.json').existsSync())
          for (final m in jsonDecode(File('$work/bp/${e.key}.json').readAsStringSync()) as List) (e, CollectionEntry.fromJson(m as Map)),
    ];
    final rows = (jsonDecode(File('$work/files_after.json').readAsStringSync()) as List).cast<Map>();
    final fixes = <Map<String, dynamic>>[];
    var checked = 0, ok = 0;
    for (final r in rows) {
      final rel = r['rel'] as String;
      if (!rel.startsWith('BIEBS/Leaks/')) continue;
      final s = Song(
        id: rel,
        title: r['title'] as String,
        artist: r['artist'] as String,
        album: r['album'] as String,
        filePath: '$phone$rel',
        duration: Duration(milliseconds: r['ms'] as int),
        dateAdded: DateTime(2026),
        version: r['version'] as String,
      );
      if (s.version.toLowerCase() == 'demo') continue; // demos were placed by Bieberpedia's demo entries
      final t = Tracker.forFile(s);
      if (t == null || !t.sure) continue;
      final tr = t.song;
      final base = TitleKey.of(tr.cleanTitle).base;
      final same = [for (final x in entries) if (TitleKey.of(x.$2.title).base == base && x.$2.demo == null) x];
      if (same.isEmpty) continue;
      checked++;
      // 1. Bieberpedia's notes name the original file.
      (CollectionEra, CollectionEntry)? bp;
      var how = '';
      if (tr.og != null) {
        final og = Tracker.ogKey(tr.og!);
        final byOg = [for (final x in same) if (x.$2.notes != null && key(x.$2.notes!).contains(og)) x];
        if (byOg.length == 1) {
          bp = byOg.single;
          how = 'original file name in Bieberpedia';
        }
      }
      // 2. The guests credited.
      if (bp == null) {
        final credits = RegExp(r'\((?:by|ft\.?|feat\.?|with)\s+([^)]*)\)', caseSensitive: false)
            .allMatches(tr.title)
            .map((m) => key(m[1]!))
            .join();
        final withFeat = [for (final x in same) if (x.$2.feat != null && credits.isNotEmpty && credits.contains(key(x.$2.feat!.split(',').first))) x];
        if (withFeat.length == 1) {
          bp = withFeat.single;
          how = 'guest ${bp.$2.feat}';
        } else if (credits.isEmpty) {
          // No guest: not a version that has one.
          final plain = [for (final x in same) if (x.$2.feat == null) x];
          if (plain.length == 1) {
            bp = plain.single;
            how = 'the only version without a guest';
          }
        }
      }
      // 3. One version only.
      if (bp == null && same.length == 1) {
        bp = same.single;
        how = 'the only version on Bieberpedia';
      }
      if (bp == null) continue;
      final e = bp.$2;
      final want = (e.version ?? '').replaceAll(RegExp(r'[\[\]]'), '').trim();
      final has = s.version.trim();
      if (want == has && (TitleKey.of(s.title).base == TitleKey.of(e.title).base)) {
        ok++;
        continue;
      }
      fixes.add({'rel': rel, 'title': e.title, 'version': want, 'was': '${s.title} / ${s.version}', 'why': '${tr.title} = Bieberpedia ${bp.$1.name} ${e.title} ${e.version ?? ''} ($how)'});
    }
    File('$work/fixes.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(fixes));
    // ignore: avoid_print
    print('checked $checked · right $ok · to fix ${fixes.length}');
    for (final f in fixes) {
      // ignore: avoid_print
      print('${(f['rel'] as String).substring(12)}  [${f['was']}] -> ${f['version']}   ${f['why']}');
    }
  });
}
