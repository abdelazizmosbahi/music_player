import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/models/song.dart';
import '../../services/app_features.dart';
import '../../services/song_file_actions.dart';

import 'collection.dart';
import 'era_organizer.dart';

/// Your era covers (BIEBS/Leaks/Covers: "Bizzle_Unreleased.jpg", "Changes
/// intended.webp"…) for songs placed in an era folder. Converted to PNG
/// once: a .webp inside an MP3 shows in few players.
class EraCovers {
  static final _png = <String, String?>{};

  static String _name(String path) => path.split(RegExp(r'[\\/]')).last;

  static String _n(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// The era of [folder] ("…/Leaks/Bizzle Era"), when it is one.
  static CollectionEra? eraOf(String folder) => EraOrganizer.eraOfFolder(folder.split('/').last);

  /// The cover picture for [era], looked for in "Covers" beside the era
  /// folders [eraFolder] is in.
  static File? sourceFor(CollectionEra era, String eraFolder) {
    final parent = eraFolder.substring(0, eraFolder.lastIndexOf('/'));
    final names = {_n(era.name), _n(era.key), for (final u in era.unreleased) _n(u)}..removeWhere((x) => x.length < 3);
    try {
      final dir = Directory(parent).listSync().whereType<Directory>().where((d) => _n(_name(d.path)) == 'covers').firstOrNull;
      if (dir == null) return null;
      final pics = [
        for (final f in dir.listSync().whereType<File>())
          if (RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false).hasMatch(f.path)) f
      ]..sort((a, b) => a.path.compareTo(b.path));
      for (final f in pics) {
        final base = _n(_name(f.path).replaceFirst(RegExp(r'\.[^.]+$'), ''));
        if (names.any(base.startsWith)) return f;
      }
    } catch (_) {}
    return null;
  }

  /// A PNG of [era]'s cover, ready to put in files; null if there is none.
  static Future<String?> pngFor(CollectionEra era, String eraFolder) async {
    if (_png.containsKey(era.key)) return _png[era.key];
    String? out;
    final src = sourceFor(era, eraFolder);
    if (src != null) {
      try {
        final codec = await ui.instantiateImageCodec(await src.readAsBytes(), targetWidth: 800);
        final img = (await codec.getNextFrame()).image;
        final data = await img.toByteData(format: ui.ImageByteFormat.png);
        if (data != null) {
          final dir = Directory('${(await getTemporaryDirectory()).path}/era_covers');
          await dir.create(recursive: true);
          final f = File('${dir.path}/${era.key}.png');
          await f.writeAsBytes(data.buffer.asUint8List());
          out = f.path;
        }
      } catch (_) {}
    }
    _png[era.key] = out;
    return out;
  }
}

/// After you move [song] into an era folder yourself: that era's cover
/// and album ("Bizzle Era"), like the organizer does. Returns the song.
Future<Song> applyEraLook(WidgetRef ref, Song song) async {
  if (!AppFeatures.isOn(Feature.eraCovers)) return song;
  final folder = song.filePath.substring(0, song.filePath.lastIndexOf('/'));
  final era = EraCovers.eraOf(folder);
  if (era == null) return song;
  final album = folder.split('/').last;
  final cover = await EraCovers.pngFor(era, folder);
  if (cover == null && album == song.album) return song;
  final updated = song.copyWith(album: album);
  await saveSongEdits(ref, song, updated, newArtSource: cover);
  return updated;
}
