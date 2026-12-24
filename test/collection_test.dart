import 'package:localwave/data/models/song.dart';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/features/collection/collection.dart';

String _fx(String n) => File('test/fixtures/bieberpedia/$n.wiki').readAsStringSync();

void main() {
  test('album tracklist with deluxe and bonus groups', () {
    final l = CollectionParser.album('Purpose', _fx('album_Purpose'));
    final std = l.where((e) => e.group == 'Purpose').map((e) => e.title).toList();
    expect(std.length, 13);
    expect(std.first, 'Mark My Words');
    expect(std.last, 'Purpose');
    expect(l.firstWhere((e) => e.title == 'No Pressure').feat, 'Big Sean');
    expect(l.where((e) => e.group == 'Purpose · Deluxe songs').length, 5);
    final bonus = l.where((e) => e.group == 'Purpose · Bonus songs').map((e) => e.title).toList();
    expect(bonus, contains('What Do You Mean? (Remix)'));
  });

  test('unreleased list per era, with versions and status, no links', () {
    final u = CollectionParser.unreleased(_fx('List_of_unreleased_songs'));
    expect(u.keys, containsAll(['Purpose', 'Changes', 'Justice', 'SWAG']));
    final p = u['Purpose']!;
    final hit = p.where((e) => e.title == 'Hit the Ground').toList();
    expect(hit.map((e) => e.version), ['V1', 'V2']);
    expect(hit.first.status, 'leaked');
    expect(p.firstWhere((e) => e.title == 'If I Would Have Met You In 5 Years').status, 'unleaked');
    for (final list in u.values) {
      for (final e in list) {
        expect(e.notes ?? '', isNot(contains('http')));
      }
    }
  });

  test('title keys keep versions apart but ignore feat', () {
    expect(CollectionParser.key('Children (Feat. Skrillex)'), CollectionParser.key('Children'));
    expect(CollectionParser.key('Children (Acoustic)'), isNot(CollectionParser.key('Children')));
    expect(CollectionParser.key('No Pressure ft. Big Sean'), 'nopressure');
  });

  test('file names match collection titles', () {
    TitleKey k(String t, [String? v]) => TitleKey.of(t, version: v);
    expect(k('Trust In Me [V1]').full, k('Trust In Me', 'V1').full);
    expect(k('Trust In Me [V1]').version, 1);
    expect(k('Element [V1] 110121').full, 'element');
    expect(k('TIME FOR BED 04 MASTER JB KHALIL').full, 'timeforbed');
    expect(k('HARD 2 FACE REALITY (DEMO)').full, 'hard2facereality');
    expect(k('Janet Jackson (Solo)').full, 'janetjackson');
    expect(k('Change The Weather (Version 2) Unreleased(MP3_128K) (Cover)').full, 'changetheweather');
    expect(k('Idea 5').full, isNot(k('Idea 6').full));
    expect(k('Boyfriend (Acoustic Version)').full, isNot(k('Boyfriend').full));
    expect(k('Boyfriend (Acoustic Version)').take, isTrue);
    expect(k('Forgiving Me (You Keep)').base, k('FORGIVING ME').base);
    expect(k('CAMERA [V2] (ft. Ed Sheeran)').full, 'camera');
  });

  test('OG filename picks the take', () {
    final e = CollectionEntry('Along The Way', 'Unreleased', version: 'V2', status: 'leaked',
        notes: "OG Filename: Along The Way (02) JBJG recut nomix Seen on notecard in October 2020. Didn't make final cut.");
    final e1 = CollectionEntry('Along The Way', 'Unreleased', version: 'V1', status: 'leaked', notes: 'OG Filename: ALONG THE WAY JBJGREF Seen on notecard.');
    Song f(String name) => Song(id: name, title: 'Along The Way', artist: 'Justin Bieber', album: 'Justice Era',
        filePath: '/x/BIEBS/$name', duration: Duration.zero, dateAdded: DateTime(2020));
    final a = f('Justin Bieber Along The Way (02) JBJG recut nomix.mp3'), b = f('Justin Bieber ALONG THE WAY JBJGREF.mp3');
    final m = Collection.match([e1, e], [a, b]);
    expect(m[e.id]!.sure, [a]);
    expect(m[e1.id]!.sure, [b]);
  });
}
