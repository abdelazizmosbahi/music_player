// Tracker songs known (sure) before and after tidying: which were lost.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/song.dart';
import 'package:localwave/features/collection/tracker.dart';

const phone = '/storage/emulated/0/ASIZ/1_emotion/1 emotion/';

Map<String, String> known(String f) {
  final out = <String, String>{};
  for (final r in (jsonDecode(File(f).readAsStringSync()) as List).cast<Map>()) {
    final rel = r['rel'] as String;
    if (rel.toLowerCase().contains('/stems/')) continue;
    final s = Song(
        id: rel,
        title: r['title'] as String,
        artist: r['artist'] as String,
        album: r['album'] as String,
        filePath: '$phone$rel',
        duration: Duration(milliseconds: r['ms'] as int),
        dateAdded: DateTime(2026),
        version: RegExp(r'www\.|\.com|\.pk').hasMatch(r['version'] as String) ? '' : r['version'] as String);
    final t = Tracker.forFile(s);
    if (t != null && t.sure) out.putIfAbsent(t.song.id, () => rel);
  }
  return out;
}

void main() {
  test('diff', () {
    final work = const String.fromEnvironment('ORG');
    Tracker.setAll([
      for (final m in jsonDecode(File('assets/tracker.json').readAsStringSync()) as List) TrackerSong.fromJson(m as Map)
    ]);
    final b = known('$work/files.json'), a = known('$work/files_after.json');
    // ignore: avoid_print
    print('before ${b.length} after ${a.length}');
    for (final id in b.keys.where((k) => !a.containsKey(k))) {
      // ignore: avoid_print
      print('LOST $id   was ${b[id]}');
    }
  });
}
