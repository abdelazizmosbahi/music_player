// Live check of the full online lyrics pipeline (needs internet).
// Run: flutter test test/lyrics_fetch_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/song.dart';
import 'package:localwave/services/lyrics_service.dart';

Song _song(String title, String path, int secs) => Song(
      id: path.hashCode.toString(),
      title: title,
      artist: 'Justin Bieber',
      album: 'Purpose Era',
      filePath: path,
      duration: Duration(seconds: secs),
      dateAdded: DateTime(2024),
    );

void main() {
  final songs = [
    _song("Ain't Afraid", "/m/BIEBS/Leak updated/Purpose Era/Justin Bieber AIN'T AFRAID.mp3", 135),
    _song('EMMA STONED', '/m/BIEBS/EMMA STONED.mp3', 128),
  ];
  for (final s in songs) {
    test('fetchBestMatch ${s.title}', () async {
      try {
        final r = await LyricsService.instance.fetchBestMatch(s);
        // ignore: avoid_print
        print('RESULT ${s.title}: ${r == null ? 'null' : '${r.lines.length} lines synced=${r.synced} via ${r.provider}'}');
      } catch (e, st) {
        // ignore: avoid_print
        print('THREW ${s.title}: $e\n$st');
        rethrow;
      }
    }, timeout: const Timeout(Duration(seconds: 90)));
  }
}
