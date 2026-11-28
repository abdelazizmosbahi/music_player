import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/services/web_lyrics_sources.dart';

void main() {
  for (final s in [('Peaches', 'Justin Bieber'), ('Ghost', 'Justin Bieber'), ('EYE CANDY', 'Justin Bieber'), ('Emma Stoned', 'Justin Bieber')]) {
    test('video ${s.$1}', () async {
      final hit = await GeniusSource.bestHit(s.$1, s.$2);
      final id = hit == null ? null : await GeniusSource.officialVideoId(hit);
      // ignore: avoid_print
      print('VIDEO ${s.$1}: hit=${hit?.title} id=$id');
    }, timeout: const Timeout(Duration(seconds: 60)));
  }
}