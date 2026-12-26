import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Artist photos picked by the user (for artists the internet doesn't know).
/// Kept in Documents/LocalWave/artist_photos so they survive a reinstall;
/// inside the app's own folder if LocalWave can't write there.
/// A picked photo always wins over the downloaded one.
class CustomArtistPhotos {
  CustomArtistPhotos._();
  static const _shared = '/storage/emulated/0/Documents/LocalWave Player/artist_photos';

  /// Bumped on every change (and after loading) so avatars redraw.
  static final changes = ValueNotifier<int>(0);
  static final Map<String, String> _map = {};
  static Future<void>? _loading;

  static String _key(String name) =>
      name.trim().toLowerCase().replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');

  static Future<List<Directory>> _dirs() async {
    final app = await getApplicationDocumentsDirectory();
    return [Directory(_shared), Directory('${app.path}/artist_photos')];
  }

  /// Reads the photos folder(s) once.
  static Future<void> load() => _loading ??= () async {
        for (final d in await _dirs()) {
          try {
            if (!await d.exists()) continue;
            await for (final f in d.list()) {
              if (f is! File) continue;
              final n = f.uri.pathSegments.last;
              final i = n.lastIndexOf('__');
              if (i <= 0) continue;
              final k = n.substring(0, i);
              // Newest file wins (names end with a timestamp).
              final old = _map[k];
              if (old == null || old.split('/').last.compareTo(n) < 0) _map[k] = f.path;
            }
          } catch (_) {}
        }
        changes.value++;
      }();

  /// The user's photo for [name], or null.
  static String? of(String name) => _map[_key(name)];

  /// Uses the picture at [source] as the photo of [name].
  static Future<void> set(String name, String source) async {
    await load();
    final k = _key(name);
    final file = '${k}__${DateTime.now().millisecondsSinceEpoch}.jpg';
    String? saved;
    for (final d in await _dirs()) {
      try {
        await d.create(recursive: true);
        saved = (await File(source).copy('${d.path}/$file')).path;
        break;
      } catch (_) {}
    }
    if (saved == null) throw 'Could not save the photo';
    await _deleteOld(k, keep: saved);
    _map[k] = saved;
    changes.value++;
  }

  /// Goes back to the downloaded photo (or the letter).
  static Future<void> remove(String name) async {
    await load();
    final k = _key(name);
    await _deleteOld(k);
    _map.remove(k);
    changes.value++;
  }

  static Future<void> _deleteOld(String k, {String? keep}) async {
    for (final d in await _dirs()) {
      try {
        if (!await d.exists()) continue;
        await for (final f in d.list()) {
          if (f is File && f.path != keep && f.uri.pathSegments.last.startsWith('${k}__')) await f.delete();
        }
      } catch (_) {}
    }
  }
}
