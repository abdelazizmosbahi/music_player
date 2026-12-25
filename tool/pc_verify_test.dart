// Compares what the collection recognises before (files.json) and after
// (files_after.json) tidying, era by era, with LocalWave's own matching.
//   flutter test tool/pc_verify_test.dart --dart-define=ORG=<work dir>
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/song.dart';
import 'package:localwave/features/collection/collection.dart';
import 'package:localwave/features/collection/tracker.dart';
import 'package:localwave/features/instrumental/instrumental.dart';

const phone = '/storage/emulated/0/ASIZ/1_emotion/1 emotion/';

List<Song> load(String f) => [
      for (final r in (jsonDecode(File(f).readAsStringSync()) as List).cast<Map>())
        if (!(r['rel'] as String).toLowerCase().contains('/stems/'))
          Song(
            id: r['rel'] as String,
            title: r['title'] as String,
            artist: r['artist'] as String,
            album: r['album'] as String,
            // Poo Bear's own folder isn't in BIEBS (as on the phone).
            filePath: '$phone${r['rel']}',
            duration: Duration(milliseconds: r['ms'] as int),
            dateAdded: DateTime(2026),
            version: RegExp(r'www\.|\.com|\.pk').hasMatch(r['version'] as String) ? '' : r['version'] as String,
          ),
    ];

void main() {
  test('verify', () {
    final work = const String.fromEnvironment('ORG');
    Tracker.setAll([
      for (final m in jsonDecode(File('assets/tracker.json').readAsStringSync()) as List) TrackerSong.fromJson(m as Map)
    ]);
    Instrumentals.store.debugUse({});
    final before = load('$work/files.json');
    final after = load('$work/files_after.json');
    final marksBefore = Map<String, dynamic>.from(jsonDecode(File('$work/collections.json').readAsStringSync()) as Map);
    final marksAfter = Map<String, dynamic>.from(
        jsonDecode(File('$work/collections_after.json').readAsStringSync()) as Map);
    var totalB = 0, totalA = 0, demoB = 0, demoA = 0, maybeB = 0, maybeA = 0;
    final out = StringBuffer();
    for (final e in collectionEras) {
      final f = File('$work/bp/${e.key}.json');
      if (!f.existsSync()) continue;
      final list = [for (final m in jsonDecode(f.readAsStringSync()) as List) CollectionEntry.fromJson(m as Map)];
      Collection.marks.debugUse(marksBefore);
      final mb = Collection.match(list, before);
      Collection.marks.debugUse(marksAfter);
      final ma = Collection.match(list, after);
      final hb = list.where((x) => mb[x.id]?.owned ?? false).length;
      final ha = list.where((x) => ma[x.id]?.owned ?? false).length;
      final lost = [for (final x in list) if ((mb[x.id]?.owned ?? false) && !(ma[x.id]?.owned ?? false)) x.id];
      totalB += hb;
      totalA += ha;
      demoB += list.where((x) => (mb[x.id]?.demos.isNotEmpty ?? false)).length;
      demoA += list.where((x) => (ma[x.id]?.demos.isNotEmpty ?? false)).length;
      maybeB += list.where((x) => !(mb[x.id]?.owned ?? false) && (mb[x.id]?.probable.isNotEmpty ?? false)).length;
      maybeA += list.where((x) => !(ma[x.id]?.owned ?? false) && (ma[x.id]?.probable.isNotEmpty ?? false)).length;
      out.writeln('${e.name.padRight(20)} have $hb -> $ha of ${list.length}${lost.isEmpty ? '' : '   LOST: ${lost.join(' ; ')}'}');
    }
    // Tracker: songs you have, before and after.
    int trackerHave(List<Song> songs) => {
          for (final s in songs)
            if (Tracker.forFile(s) case final r? when r.sure) r.song.id,
        }.length;
    out.writeln('ALL have $totalB -> $totalA · demos found $demoB -> $demoA · "maybe" $maybeB -> $maybeA');
    out.writeln('tracker songs you have (sure) ${trackerHave(before)} -> ${trackerHave(after)}');
    File('$work/verify.txt').writeAsStringSync(out.toString());
    // ignore: avoid_print
    print(out);
  });
}
