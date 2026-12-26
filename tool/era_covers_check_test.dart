import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/features/collection/collection.dart';
import 'package:localwave/features/collection/era_covers.dart';

void main() {
  test('era covers found by name', () {
    final root = Directory.systemTemp.createTempSync('eracov').path.replaceAll('\\', '/');
    Directory('$root/Leaks/Covers').createSync(recursive: true);
    for (final n in ['Believe_unreleased.webp', 'Bizzle_Unreleased.jpg', 'Bizzle_unreleased.webp', 'Changes intended.webp', 'JBxCS_unreleased.webp',
      'Journals_unreleased.png', 'Journals_unreleased.webp', 'Justice intended.webp', 'Post-Justice_Album.jpg', 'Purpose intended.webp',
      'Rumoured EDM Album.png', 'Swag intended.webp', 'justin bieber believe era.jpg']) {
      File('$root/Leaks/Covers/$n').writeAsStringSync('x');
    }
    for (final e in collectionEras) {
      final folder = '$root/Leaks/${e.name} Era';
      final era = EraCovers.eraOf(folder);
      // ignore: avoid_print
      print('${e.name} Era -> ${era?.key} -> ${EraCovers.sourceFor(e, folder)?.path.split(RegExp(r'[\\/]')).last}');
    }
  });
}
