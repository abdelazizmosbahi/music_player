import 'dart:convert';
import 'dart:io';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:path_provider/path_provider.dart';
import '../data/models/song.dart';

/// The info a song had before LocalWave first changed it (Fix info or Edit
/// song info), so it can be put back exactly: title, artist, album, genre,
/// year, version and cover.
class SongInfoBackup {
  SongInfoBackup._();

  static Map<String, Map<String, dynamic>> _all = {};
  static bool _loaded = false;

  static Future<Directory> _dir() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/info_backups');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  static Future<File> _file() async => File('${(await _dir()).path}/backups.json');

  /// Reads the backups again (after a restore).
  static Future<void> reload() async {
    _loaded = false;
    _all = {};
    await load();
  }

  static Future<void> load() async {
    if (_loaded) return;
    try {
      final f = await _file();
      if (await f.exists()) {
        _all = (jsonDecode(await f.readAsString()) as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, Map<String, dynamic>.from(v as Map)));
      }
    } catch (_) {}
    _loaded = true;
  }

  static Future<void> _save() async {
    try {
      await (await _file()).writeAsString(jsonEncode(_all));
    } catch (_) {}
  }

  /// True if the song was changed by LocalWave and its original info is saved.
  static bool has(String id) => _all.containsKey(id);

  /// The original info (cover not included).
  static Song? original(Song current) {
    final b = _all[current.id];
    if (b == null) return null;
    return current.copyWith(
      title: b['title'] as String? ?? current.title,
      artist: b['artist'] as String? ?? current.artist,
      album: b['album'] as String? ?? current.album,
      genre: b['genre'] as String? ?? '',
      year: b['year'] as int? ?? 0,
      version: b['version'] as String? ?? '',
    );
  }

  /// The saved original cover file, or null if the song had none.
  static String? originalCover(String id) {
    final p = _all[id]?['cover'] as String?;
    return (p != null && p.isNotEmpty && File(p).existsSync()) ? p : null;
  }

  /// Saves [song]'s current info as the original, unless one is already
  /// saved (the very first version is the one kept).
  static Future<void> saveIfMissing(Song song) async {
    await load();
    if (song.id.isEmpty || _all.containsKey(song.id)) return;
    String cover = '';
    try {
      final dest = File('${(await _dir()).path}/cover_${song.id}.jpg');
      final custom = song.albumArtPath;
      if (custom != null && custom.isNotEmpty && !custom.startsWith('content:') && await File(custom).exists()) {
        await File(custom).copy(dest.path);
        cover = dest.path;
      } else {
        final id = int.tryParse(song.id);
        final bytes = id == null
            ? null
            : await OnAudioQuery().queryArtwork(id, ArtworkType.AUDIO, size: 1200, quality: 100);
        if (bytes != null && bytes.isNotEmpty) {
          await dest.writeAsBytes(bytes);
          cover = dest.path;
        }
      }
    } catch (_) {}
    _all[song.id] = {
      'title': song.title,
      'artist': song.artist,
      'album': song.album,
      'genre': song.genre,
      'year': song.year,
      'version': song.version,
      'cover': cover,
      'savedAt': DateTime.now().toIso8601String(),
    };
    await _save();
  }

  /// Forgets the backup (after restoring, or when the song is deleted).
  static Future<void> remove(String id) async {
    await load();
    final b = _all.remove(id);
    final c = b?['cover'] as String?;
    if (c != null && c.isNotEmpty) {
      try {
        await File(c).delete();
      } catch (_) {}
    }
    await _save();
  }

  /// Keeps the backup when the song gets a new media id (file renamed/moved).
  static Future<void> rename(String oldId, String newId) async {
    await load();
    if (oldId == newId || !_all.containsKey(oldId)) return;
    _all[newId] = _all.remove(oldId)!;
    await _save();
  }
}
