// Live check against justinbieber.fandom.com (needs internet).
// Run: flutter test test/bieberpedia_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/services/web_lyrics_sources.dart';

void main() {
  for (final title in ['EMMA STONED', 'EYE CANDY', 'EVIDENCE feat FUTURE', 'E.T.A.', 'ESSENCE', 'Peaches']) {
    test('Bieberpedia: $title', () async {
      final info = await BieberpediaSource.instance.lookupTitle(title);
      // ignore: avoid_print
      print('--- $title -> page=${info?.pageTitle} '
          'desc=${info?.description?.length} lyrics=${info?.lyrics?.split('\n').length} lines');
      // ignore: avoid_print
      print('DESC: ${info?.description?.substring(0, (info.description!.length).clamp(0, 200))}');
      // ignore: avoid_print
      print('LYRICS: ${info?.lyrics?.split('\n').take(4).join(' / ')}');
    }, timeout: const Timeout(Duration(seconds: 60)));
  }
}
