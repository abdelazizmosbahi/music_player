import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/features/liner_notes/liner_notes.dart';

String _fx(String n) => File('test/fixtures/bieberpedia/$n.wiki').readAsStringSync();

void main() {
  test('facts from background and trivia, per version tab', () {
    final sorry = LinerNotes.build(_fx('Sorry'));
    final page = (sorry['page'] as List).cast<Map>();
    expect(page, isNotEmpty);
    expect(page.any((f) => (f['t'] as String).contains('40 minutes')), isTrue);
    for (final f in page) {
      expect(f['t'] as String, isNot(contains('<ref')));
      expect(f['t'] as String, isNot(contains('{{')));
    }
    final children = LinerNotes.build(_fx('Children'));
    expect((children['v'] as Map).keys, isNotEmpty);
  });

  test('a fact is timed only when it contains a lyric line word for word', () {
    const f = LinerFact('x', 'He wrote "is it too late now to say sorry" in the booth.', '', 'Background');
    final lines = [
      (1000, LinerNotes.norm('You gotta go and get angry at all of my honesty')),
      (45000, LinerNotes.norm('Is it too late now to say sorry?')),
    ];
    expect(LinerNotes.quotedAt(f, lines), 45000);
    const g = LinerFact('y', 'The song was written in about 40 minutes.', '', 'Background');
    expect(LinerNotes.quotedAt(g, lines), isNull);
    // Short lines ("Sorry") never place a fact.
    expect(LinerNotes.quotedAt(g, [(5, LinerNotes.norm('Sorry'))]), isNull);
  });
}
