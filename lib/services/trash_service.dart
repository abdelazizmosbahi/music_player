import 'package:sqflite/sqflite.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../data/datasources/database_helper.dart';
import '../data/models/song.dart';
import '../providers/media_provider.dart';
import 'native_bridge.dart';

/// A deleted song waiting in the Trash.
class TrashItem {
  final String id;
  final String originalPath;
  final String trashPath;
  final DateTime deletedAt;
  final Map<String, dynamic> song; // Song.toMap() + userEdited
  final List<Map<String, dynamic>> playlists; // {id, name, position}

  TrashItem(this.id, this.originalPath, this.trashPath, this.deletedAt, this.song, this.playlists);

  String get title => song['title'] as String? ?? originalPath.split('/').last;
  String get artist => song['artist'] as String? ?? '';
  int get daysLeft => (TrashService.keepDays - DateTime.now().difference(deletedAt).inHours / 24).ceil().clamp(0, 30);

  Map<String, dynamic> toJson() => {
        'id': id,
        'originalPath': originalPath,
        'trashPath': trashPath,
        'deletedAt': deletedAt.toIso8601String(),
        'song': song,
        'playlists': playlists,
      };

  static TrashItem fromJson(Map<String, dynamic> j) => TrashItem(
        j['id'] as String,
        j['originalPath'] as String,
        j['trashPath'] as String,
        DateTime.tryParse(j['deletedAt'] as String? ?? '') ?? DateTime.now(),
        Map<String, dynamic>.from(j['song'] as Map? ?? {}),
        [for (final p in j['playlists'] as List? ?? const []) Map<String, dynamic>.from(p as Map)],
      );
}

/// LocalWave's own Trash: deleted songs go to a hidden `.LocalWaveTrash`
/// folder (Music/ on the phone, the card's root on an SD card) for 30 days.
/// `trash.json` in that folder keeps the list, so it survives a reinstall.
class TrashService extends ChangeNotifier {
  TrashService._();
  static final instance = TrashService._();
  static const keepDays = 30;
  static const folderName = '.LocalWaveTrash';
  static const _internal = '/storage/emulated/0';

  final List<TrashItem> items = [];
  bool _loaded = false;

  /// Trash folder for a file: same storage, so moving is instant.
  static String folderFor(String path) {
    if (path.startsWith('$_internal/')) return '$_internal/Music/$folderName';
    final m = RegExp(r'^(/storage/[^/]+)/').firstMatch(path);
    return '${m?[1] ?? '$_internal/Music'}/$folderName';
  }

  static bool isTrashPath(String path) => path.contains('/$folderName/');

  Iterable<String> _folders() sync* {
    yield '$_internal/Music/$folderName';
    try {
      for (final d in Directory('/storage').listSync()) {
        if (d is Directory && !d.path.endsWith('/emulated') && !d.path.endsWith('/self')) {
          yield '${d.path}/$folderName';
        }
      }
    } catch (_) {}
  }

  Future<void> load() async {
    items.clear();
    for (final dir in _folders()) {
      final f = File('$dir/trash.json');
      if (!f.existsSync()) continue;
      try {
        for (final j in jsonDecode(await f.readAsString()) as List) {
          final it = TrashItem.fromJson(Map<String, dynamic>.from(j as Map));
          if (File(it.trashPath).existsSync()) items.add(it);
        }
      } catch (_) {}
    }
    items.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    _loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    final byDir = <String, List<TrashItem>>{};
    for (final it in items) {
      (byDir[File(it.trashPath).parent.path] ??= []).add(it);
    }
    for (final dir in _folders()) {
      final list = byDir[dir] ?? const [];
      final f = File('$dir/trash.json');
      if (list.isEmpty && !f.existsSync()) continue;
      try {
        await Directory(dir).create(recursive: true);
        await f.writeAsString(jsonEncode([for (final it in list) it.toJson()]));
      } catch (_) {}
    }
    notifyListeners();
  }

  /// On start: removes what has been in the Trash for over 30 days.
  Future<void> purgeOld() async {
    await load();
    final old = items.where((i) => DateTime.now().difference(i.deletedAt).inDays >= keepDays).toList();
    if (old.isNotEmpty) await deleteForever(old);
  }

  /// Moves [s] to the Trash, saving its info, favorite, play count and
  /// playlist places. The caller removes it from the library afterwards.
  Future<void> moveToTrash(Song s) async {
    if (!_loaded) await load();
    final dir = Directory(folderFor(s.filePath));
    await dir.create(recursive: true);
    final nomedia = File('${dir.path}/.nomedia');
    if (!nomedia.existsSync()) await nomedia.create();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final target = File('${dir.path}/${stamp}_${s.filePath.split('/').last}');

    final db = await DatabaseHelper.instance.database;
    final row = (await db.query('songs', where: 'id = ?', whereArgs: [s.id])).firstOrNull;
    final pls = await db.rawQuery(
        'SELECT p.id, p.name, ps.position FROM playlist_songs ps JOIN playlists p ON p.id = ps.playlistId '
        'WHERE ps.songId = ?',
        [s.id]);

    final src = File(s.filePath);
    try {
      await src.rename(target.path);
    } on FileSystemException {
      await src.copy(target.path);
      await src.delete();
    }
    await NativeBridge.scanFile(s.filePath); // the old path is gone → leaves Android's index

    items.insert(
      0,
      TrashItem('$stamp', s.filePath, target.path, DateTime.now(),
          {...s.toMap(), if (row != null) ...row}, [for (final p in pls) Map<String, dynamic>.from(p)]),
    );
    await _save();
  }

  /// Puts songs back where they were (never overwriting: "Song (2).mp3"),
  /// with their info, favorite, play count and playlist places.
  Future<int> restore(List<TrashItem> list) async {
    final restored = <(TrashItem, String)>[];
    for (final it in list) {
      try {
        var target = File(it.originalPath);
        final name = target.uri.pathSegments.last;
        final dot = name.lastIndexOf('.');
        final base = dot > 0 ? name.substring(0, dot) : name;
        final ext = dot > 0 ? name.substring(dot) : '';
        var n = 2;
        while (target.existsSync()) {
          target = File('${target.parent.path}/$base ($n)$ext');
          n++;
        }
        await target.parent.create(recursive: true);
        try {
          await File(it.trashPath).rename(target.path);
        } on FileSystemException {
          await File(it.trashPath).copy(target.path);
          await File(it.trashPath).delete();
        }
        await NativeBridge.scanFile(target.path);
        restored.add((it, target.path));
        items.remove(it);
      } catch (_) {}
    }
    await _save();
    if (restored.isEmpty) return 0;

    // Android gives the file a new id: wait for it, then put the info back.
    await Future<void>.delayed(const Duration(seconds: 2));
    await rescanInBackground();
    final db = await DatabaseHelper.instance.database;
    for (final (it, path) in restored) {
      final row = (await db.query('songs', where: 'filePath = ?', whereArgs: [path])).firstOrNull;
      if (row == null) continue;
      final id = row['id'] as String;
      final s = it.song;
      await db.update(
        'songs',
        {
          'isFavorite': s['isFavorite'] ?? 0,
          'playCount': s['playCount'] ?? 0,
          if ((s['userEdited'] as int? ?? 0) == 1) ...{
            for (final k in ['title', 'artist', 'album', 'genre', 'year', 'version', 'albumArtPath'])
              if (s[k] != null) k: s[k],
            'userEdited': 1,
          },
          if (s['lufs'] != null) 'lufs': s['lufs'],
          if (s['truePeak'] != null) 'truePeak': s['truePeak'],
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      for (final p in it.playlists) {
        var pid = (await db.query('playlists', where: 'id = ?', whereArgs: [p['id']])).firstOrNull?['id'];
        pid ??= (await db.query('playlists', where: 'name = ?', whereArgs: [p['name']])).firstOrNull?['id'];
        if (pid == null) continue;
        final pos = p['position'] as int? ?? 0;
        await db.rawUpdate(
            'UPDATE playlist_songs SET position = position + 1 WHERE playlistId = ? AND position >= ?', [pid, pos]);
        await db.insert('playlist_songs', {'playlistId': pid, 'songId': id, 'position': pos},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
    refreshNow();
    return restored.length;
  }

  Future<void> deleteForever(List<TrashItem> list) async {
    for (final it in list) {
      try {
        final f = File(it.trashPath);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
      items.remove(it);
    }
    await _save();
  }
}
