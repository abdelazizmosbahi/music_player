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

  test('demos are told apart from the song', () {
    expect(CollectionParser.demoOf("|'''[[Swap It Out]]'''<br>{{small|''(ref. [[Poo Bear]])''}}", 'Swap It Out', null), 'Poo Bear demo');
    expect(CollectionParser.demoOf('|x', 'X', 'Demo made by Ne-Yo leaked on March 17, 2021.'), 'Ne-Yo demo');
    expect(CollectionParser.demoOf('|x', 'X', 'Demo version with Poo Bear vocals. Part of a mass leak'), 'Poo Bear demo');
    expect(CollectionParser.demoOf('|x', 'X', 'Demo Justin made for Rihanna.'), 'Demo');
    expect(CollectionParser.demoOf('|x', 'X', 'Leaked in 2020.'), isNull);
    final u = CollectionParser.unreleased(_fx('List_of_unreleased_songs'));
    expect(u.values.expand((l) => l).firstWhere((e) => e.title == 'Swap It Out').demo, 'Poo Bear demo');

    Song f(String title, String name) => Song(id: name, title: title, artist: 'Justin Bieber', album: 'Changes',
        filePath: '/x/BIEBS/$name', duration: Duration.zero, dateAdded: DateTime(2020));
    final song = const CollectionEntry('Get Me', 'Changes');
    final demo = const CollectionEntry('Get Me', 'Unreleased', status: 'leaked', demo: 'Poo Bear demo');
    final real = f('Get Me', 'Get Me.mp3'), pb = f('Get Me (Poo Bear Demo)', 'Get Me Poo Bear Demo.mp3');
    var m = Collection.match([song, demo], [real, pb]);
    expect(m[song.id]!.sure, [real]);
    expect(m[song.id]!.demos, [pb]);
    expect(m[demo.id]!.sure, [pb]);
    // Only the demo: the album song is not yours.
    m = Collection.match([song, demo], [pb]);
    expect(m[song.id]!.owned, isFalse);
    expect(m[demo.id]!.owned, isTrue);
    // An unreleased song whose leak is a demo, with no demo entry: that's it.
    final leak = const CollectionEntry('Hard 2 Face Reality', 'Unreleased', status: 'leaked');
    final hd = f('HARD 2 FACE REALITY (DEMO)', 'h2fr.mp3');
    expect(Collection.match([leak], [hd])[leak.id]!.sure, [hd]);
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
