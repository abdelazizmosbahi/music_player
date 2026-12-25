import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/song.dart';
import 'package:localwave/features/collection/collection.dart';
import 'package:localwave/features/collection/tracker.dart';

Song song(String path, String title, int secs) => Song(
    id: '1', title: title, artist: 'Justin Bieber', album: '', filePath: path, duration: Duration(seconds: secs), dateAdded: DateTime(2026));

void main() {
  setUpAll(() {
    final raw = jsonDecode(File('assets/tracker.json').readAsStringSync()) as List;
    Tracker.setAll([for (final m in raw) TrackerSong.fromJson(m as Map)]);
  });

  test('versions of an entry, with lengths', () {
    final purpose = collectionEras.firstWhere((e) => e.key == 'purpose');
    final v = Tracker.forEntry(const CollectionEntry('Hit The Ground', 'Unreleased'), purpose);
    expect(v.map((t) => t.length), containsAll(['3:55', '3:52']));
    final v1 = Tracker.forEntry(const CollectionEntry('Hit The Ground', 'Unreleased', version: 'V1'), purpose);
    expect(v1.single.length, '3:55');
    expect(v1.single.fileName, 'Hit The Ground [V1]');
  });

  test('a file is found by its original name, or title and length', () {
    final og = Tracker.forFile(song('/x/Post Malone - No Reason (feat - JB) (Super Rough 1).mp3', 'No Reason', 199))!;
    expect(og.sure, isTrue);
    expect(og.song.version, 'V1');
    final byLen = Tracker.forFile(song('/x/Justin Bieber Hit The Ground [V1].mp3', 'Hit The Ground [V1]', 235))!;
    expect(byLen.song.version, 'V1');
    expect(byLen.sure, isTrue);
  });
}
