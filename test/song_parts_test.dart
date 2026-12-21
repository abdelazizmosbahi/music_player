import 'package:localwave/data/models/lyric_line.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/lyrics_data.dart';
import 'package:localwave/data/models/song_parts.dart';

void main() {
  test('LRC headers become parts, not lines, and round-trip', () {
    const lrc = '[00:01.00][Verse 1: Justin Bieber]\n[00:01.00]First line here\n[00:05.00]Second line\n'
        '[Chorus: Justin Bieber & *Tyga*]\n[00:09.00]Chorus line one\n[00:12.00]*Tyga line*\n';
    final d = LyricsData.fromText(lrc, LyricsSource.online);
    expect(d.synced, isTrue);
    expect(d.lines.map((l) => l.text), ['First line here', 'Second line', 'Chorus line one', '*Tyga line*']);
    expect(d.parts.map((p) => p.index), [0, 2]);
    expect(d.parts[1].kind, PartKind.chorus);
    final again = LyricsData.fromText(d.toText(), LyricsSource.online);
    expect(again.lines.length, 4);
    expect(again.parts.map((p) => p.label), ['Verse 1: Justin Bieber', 'Chorus: Justin Bieber & *Tyga*']);
  });

  test('plain headers and who sings', () {
    final d = LyricsData.fromText('[Intro]\nOh\n[Chorus: Justin Bieber & *Tyga*]\nMine\n*His*\n', LyricsSource.online);
    expect(d.lines.length, 3);
    final of = SongParts.partOfLines(3, d.parts);
    expect(of[0]!.kind, PartKind.intro);
    expect(SongParts.singerOf('Mine', of[1]).lead, 'Justin Bieber');
    expect(SongParts.singerOf('*His*', of[2]).lead, 'Tyga');
    expect(SongParts.singerOf('Oh', of[0]).lead, isNull); // never guessed
    final both = PartMark(0, 'Chorus: A & B');
    expect(SongParts.singerOf('x', both).together, ['A', 'B']);
  });

  test('word times survive a save', () {
    final d = LyricsData.fromText('[00:01.00]<00:01.00>Hey <00:01.50>you\n[00:03.00]Next\n', LyricsSource.online);
    expect(d.lines.first.text, 'Hey you');
    expect(d.toText(), contains('<00:01.50>'));
  });

  test('manual flag and parts survive a save', () {
    final d = LyricsData(
      lines: [LyricLine(timestamp: const Duration(seconds: 2), text: 'a b c'), LyricLine(timestamp: const Duration(seconds: 6), text: 'd e f')],
      synced: true,
      source: LyricsSource.appStorage,
      parts: [PartMark(1, 'Bridge: Tyga')],
    ).withMeta('parts', 'manual');
    final again = LyricsData.fromText(d.toText(), LyricsSource.appStorage);
    expect(again.meta['parts'], 'manual');
    expect(again.parts.single.index, 1);
    expect(again.parts.single.kind, PartKind.bridge);
  });

  test('headers copied onto timed lyrics by text', () {
    final p = SongParts.transfer(['Hello there', 'Second', 'Chorus here', 'More chorus'],
        '[Verse 1]\nHello there\nSecond\n[Chorus: X]\nChorus here\nMore chorus');
    expect(p!.map((e) => e.index), [0, 2]);
    expect(lyricDisplay('**bold** and *it*'), 'bold and it');
  });
}
