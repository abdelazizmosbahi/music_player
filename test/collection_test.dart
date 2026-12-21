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
}
