import 'song_store.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import '../data/datasources/database_helper.dart';
import 'song_info_backup.dart';

/// Keeps a copy of everything LocalWave knows about your songs outside the
/// app (Documents/LocalWave), so an uninstall loses nothing: edited info,
/// covers set in the app, favorites, play counts, playlists and the saved
/// original info. Songs are matched by path, then by file name + length.
class BackupService {
  BackupService._();
  // The debug build keeps its own backup, so testing never touches yours.
  static const _dir = '/storage/emulated/0/Documents/LocalWave Player${kDebugMode ? '/debug' : ''}';
  static const _file = '$_dir/backup.json';
  static Timer? _timer;
  static bool _busy = false;

  /// Saves a backup a few seconds from now (calls in between are merged).
  static void schedule() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 5), save);
  }

  static String _name(String path) => path.split('/').last.toLowerCase();

  static Future<void> save() async {
    if (_busy) return schedule();
    // After a reinstall the library is empty until the restore question is
    // answered: saving before that would overwrite the real backup.
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('backup_restore_offered') ?? false)) return;
    _busy = true;
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query('songs',
          where: 'userEdited = 1 OR isFavorite = 1 OR playCount > 0 OR albumArtPath IS NOT NULL');
      final covers = Directory('$_dir/covers');
      await covers.create(recursive: true);
      final songs = <Map<String, dynamic>>[];
      for (final r in rows) {
        String? cover;
        final art = r['albumArtPath'] as String?;
        if (art != null && File(art).existsSync()) {
          cover = '${covers.path}/${art.split('/').last}';
          if (!File(cover).existsSync()) await File(art).copy(cover);
        }
        songs.add({...r, 'cover': cover});
      }
      final paths = {for (final r in await db.query('songs', columns: ['id', 'filePath'])) r['id']: r['filePath']};
      final playlists = <Map<String, dynamic>>[];
      for (final p in await db.query('playlists')) {
        final ids = await db.query('playlist_songs',
            columns: ['songId'], where: 'playlistId = ?', whereArgs: [p['id']], orderBy: 'position');
        playlists.add({
          'name': p['name'],
          'description': p['description'],
          'songs': [for (final i in ids) if (paths[i['songId']] != null) paths[i['songId']]],
        });
      }
      // Original-info backups (and their cover files).
      final info = Directory('${(await getApplicationDocumentsDirectory()).path}/info_backups');
      final infoCopy = Directory('$_dir/info_backups');
      if (await info.exists()) {
        await infoCopy.create(recursive: true);
        await for (final f in info.list()) {
          if (f is File) await f.copy('${infoCopy.path}/${f.uri.pathSegments.last}');
        }
      }
      // Capsules, moments, vault, transitions… (see SongStore).
      await SongStore.backupTo(Directory('$_dir/store'));
      final data = {
        'version': 1,
        'savedAt': DateTime.now().toIso8601String(),
        'songs': songs,
        'playlists': playlists,
        'idPaths': paths,
      };
      final tmp = File('$_file.tmp');
      await tmp.writeAsString(jsonEncode(data));
      await tmp.rename(_file); // never leave a half-written backup
    } catch (e) {
      debugPrint('[Backup] $e');
    } finally {
      _busy = false;
    }
  }

  /// After a fresh install (nothing liked, edited or in a playlist yet) and
  /// with a backup on the phone: offers to restore it, once.
  /// Call from a screen; returns when answered (or nothing to ask).
  static Future<bool> offerRestoreIfNeeded(BuildContext ctx) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('backup_restore_offered') ?? false) return true;
    final f = File(_file);
    if (!await f.exists()) {
      await prefs.setBool('backup_restore_offered', true);
      return true;
    }
    final db = await DatabaseHelper.instance.database;
    final used = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT (SELECT COUNT(*) FROM playlists) + (SELECT COUNT(*) FROM songs WHERE isFavorite = 1 OR userEdited = 1)')) ??
        0;
    if (used > 0) {
      await prefs.setBool('backup_restore_offered', true);
      return true;
    }
    await prefs.setBool('backup_restore_offered', true);
    final data = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    final when = DateTime.tryParse('${data['savedAt']}');
    if (!ctx.mounted) return true;
    final ok = await showDialog<bool>(
      context: ctx,
      builder: (d) => AlertDialog(
        title: const Text('Restore your LocalWave data?'),
        content: Text('A backup${when == null ? '' : ' from ${when.day}/${when.month}/${when.year}'} was found: '
            '${(data['songs'] as List).length} songs with edits, likes or plays and '
            '${(data['playlists'] as List).length} playlists.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Restore')),
        ],
      ),
    );
    if (ok == true) {
      final n = await restore(data);
      if (ctx.mounted) {
        ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(SnackBar(content: Text('Restored $n songs and your playlists')));
      }
    }
    return true;
  }

  /// Puts the backup back. Returns how many songs were matched.
  static Future<int> restore(Map<String, dynamic> data) async {
    final db = await DatabaseHelper.instance.database;
    final now = await db.query('songs', columns: ['id', 'filePath', 'durationMs']);
    final byPath = {for (final r in now) r['filePath'] as String: r['id'] as String};
    final byName = <String, List<Map<String, Object?>>>{};
    for (final r in now) {
      byName.putIfAbsent(_name(r['filePath'] as String), () => []).add(r);
    }
    String? match(String path, int dur) {
      final id = byPath[path];
      if (id != null) return id;
      for (final r in byName[_name(path)] ?? const []) {
        if (((r['durationMs'] as int) - dur).abs() < 2000) return r['id'] as String;
      }
      return null;
    }

    final appDocs = (await getApplicationDocumentsDirectory()).path;
    final artDir = Directory('$appDocs/cover_art');
    await artDir.create(recursive: true);
    final oldToNew = <String, String>{};
    var matched = 0;
    final batch = db.batch();
    for (final s in (data['songs'] as List).cast<Map<String, dynamic>>()) {
      final id = match(s['filePath'] as String, s['durationMs'] as int? ?? 0);
      if (id == null) continue;
      oldToNew['${s['id']}'] = id;
      matched++;
      String? art;
      final cover = s['cover'] as String?;
      if (cover != null && File(cover).existsSync()) {
        art = '${artDir.path}/${cover.split('/').last}';
        if (!File(art).existsSync()) await File(cover).copy(art);
      }
      final edited = (s['userEdited'] as int? ?? 0) == 1;
      batch.update(
        'songs',
        {
          'isFavorite': s['isFavorite'] ?? 0,
          'playCount': s['playCount'] ?? 0,
          if (art != null) 'albumArtPath': art,
          if (edited) ...{
            'userEdited': 1,
            for (final k in ['title', 'artist', 'album', 'genre', 'year', 'version']) k: s[k],
          },
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    await batch.commit(noResult: true);

    // Playlists, in their order (an existing playlist with the same name is kept).
    final names = {for (final p in await db.query('playlists', columns: ['name'])) p['name']};
    for (final p in (data['playlists'] as List).cast<Map<String, dynamic>>()) {
      if (names.contains(p['name'])) continue;
      final pid = 'restored_${DateTime.now().microsecondsSinceEpoch}';
      final t = DateTime.now().toIso8601String();
      await db.insert('playlists', {'id': pid, 'name': p['name'], 'description': p['description'], 'createdAt': t, 'updatedAt': t});
      var pos = 0;
      final b = db.batch();
      final seen = <String>{};
      for (final path in (p['songs'] as List).cast<String>()) {
        final id = byPath[path] ?? match(path, -999999);
        if (id == null || !seen.add(id)) continue;
        b.insert('playlist_songs', {'playlistId': pid, 'songId': id, 'position': pos++});
      }
      await b.commit(noResult: true);
    }

    await SongStore.restoreFrom(Directory('$_dir/store'));

    // Original-info backups: copy back, with song ids of this install.
    final infoCopy = Directory('$_dir/info_backups');
    if (await infoCopy.exists()) {
      final info = Directory('$appDocs/info_backups');
      await info.create(recursive: true);
      final idPaths = Map<String, dynamic>.from(data['idPaths'] as Map? ?? {});
      await for (final f in infoCopy.list()) {
        if (f is! File) continue;
        final n = f.uri.pathSegments.last;
        if (n != 'backups.json') {
          await f.copy('${info.path}/$n');
          continue;
        }
        final all = Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
        final out = <String, dynamic>{};
        for (final e in all.entries) {
          final path = idPaths[e.key] as String?;
          final id = oldToNew[e.key] ?? (path != null ? byPath[path] : null) ?? e.key;
          out[id] = e.value;
        }
        await File('${info.path}/backups.json').writeAsString(jsonEncode(out));
      }
      await SongInfoBackup.reload();
    }
    return matched;
  }
}
