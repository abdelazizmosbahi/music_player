import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/lyric_line.dart';
import 'package:localwave/services/lyrics_aligner.dart';

List<LyricLine> _plain(List<String> l) =>
    [for (final t in l) LyricLine(timestamp: Duration.zero, text: t)];

List<HeardWord> _heard(List<(String, double)> words) =>
    [for (final w in words) HeardWord(w.$1, Duration(milliseconds: (w.$2 * 1000).round()))];

void main() {
  test('aligns lines to heard words, tolerating misheard/missing words', () {
    final lines = _plain([
      'I get my peaches out in Georgia',
      'I get my weed from California',
      'I took my chick up to the North, yeah',
      'And I see you, the way I breathe you in',
    ]);
    final heard = _heard([
      ('I', 10.0), ('get', 10.3), ('my', 10.5), ('peaches', 10.8), ('out', 11.2), ('in', 11.4), ('georgia', 11.7),
      ('uh', 13.0), // noise
      ('I', 14.1), ('get', 14.3), ('my', 14.5), ('weed', 14.8), ('California', 15.3),
      // line 3 mostly misheard
      ('took', 18.4), ('chick', 18.9), ('north', 19.6),
      ('and', 25.0), ('I', 25.2), ('see', 25.4), ('you', 25.6), ('the', 25.9), ('way', 26.1), ('breathe', 26.6),
    ]);
    final out = LyricsAligner.align(lines, heard)!;
    expect(out[0].timestamp, const Duration(seconds: 10));
    expect(out[1].timestamp, const Duration(milliseconds: 14100));
    expect(out[2].timestamp, const Duration(milliseconds: 18400));
    expect(out[3].timestamp, const Duration(seconds: 25));
  });

  test('returns null when almost nothing matches (no guesswork)', () {
    final lines = _plain(['hello darkness my old friend', 'I have come to talk with you again']);
    final heard = _heard([('yeah', 1.0), ('baby', 2.0), ('woah', 3.0)]);
    expect(LyricsAligner.align(lines, heard), isNull);
  });

  test('interpolates un-heard lines between anchors', () {
    final lines = _plain(['one two three four', 'la la la', 'five six seven eight']);
    final heard = _heard([
      ('one', 2.0), ('two', 2.5), ('three', 3.0), ('four', 3.5),
      ('five', 10.0), ('six', 10.5), ('seven', 11.0), ('eight', 11.5),
    ]);
    final out = LyricsAligner.align(lines, heard, minAnchoredRatio: 0.5)!;
    expect(out[0].timestamp, const Duration(seconds: 2));
    expect(out[2].timestamp, const Duration(seconds: 10));
    expect(out[1].timestamp > out[0].timestamp && out[1].timestamp < out[2].timestamp, isTrue);
  });
}
