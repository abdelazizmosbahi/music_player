import 'dart:async';
import 'package:sqflite/sqflite.dart';
import '../datasources/database_helper.dart';
import '../datasources/local_media_scanner.dart';
import '../models/song.dart';
import '../models/album.dart';
import '../models/artist.dart';
import '../../services/excluded_folders.dart';

class MediaRepository {
  final DatabaseHelper _db = DatabaseHelper.instance;
  final LocalMediaScanner _scanner = LocalMediaScanner();

  /// Number of songs added/changed/removed by the last library scan.
  static int lastScanChanges = 0;

  /// Fires whenever play history changes (so "Recently played" can refresh).
  static final StreamController<void> _historyChanges = StreamController<void>.broadcast();
  static Stream<void> get historyChanges => _historyChanges.stream;

  /// Scans device storage and syncs the songs table IN PLACE.
  ///
  /// Never clears the table: songs/playback_history/playlist_songs are linked
  /// with ON DELETE CASCADE, so clearing wiped play history, playlist contents
  /// and favorites on every launch. Existing rows keep favorites, play counts
  /// and user-edited info; only songs gone from the device are removed.
  Future<List<Song>> refreshMediaLibrary() async {
    final deviceSongs = await _scanner.scanAllSongs();
    if (deviceSongs.isEmpty) return deviceSongs; // permission/scan problem: keep DB

    final db = await _db.database;
    final existingRows = await db.query('songs',
        columns: ['id', 'userEdited', 'filePath', 'durationMs', 'title', 'artist', 'album', 'genre']);
    final byId = {for (final r in existingRows) r['id'] as String: r};
    final existingIds = existingRows.map((r) => r['id'] as String).toSet();
    final editedIds = existingRows
        .where((r) => (r['userEdited'] as int? ?? 0) == 1)
        .map((r) => r['id'] as String)
        .toSet();
    final deviceIds = deviceSongs.map((s) => s.id).toSet();

    final batch = db.batch();
    var changes = 0;
    for (final s in deviceSongs) {
      if (existingIds.contains(s.id)) {
        // Skip unchanged songs: rewriting every row on each launch was slow.
        final old = byId[s.id]!;
        final edited = editedIds.contains(s.id);
        final same = old['filePath'] == s.filePath &&
            old['durationMs'] == s.duration.inMilliseconds &&
            (edited ||
                (old['title'] == s.title &&
                    old['artist'] == s.artist &&
                    old['album'] == s.album &&
                    (s.genre.isEmpty || old['genre'] == s.genre)));
        if (same) continue;
        changes++;
        // Keep favorites/plays. Take fresh tags from the file unless the user
        // edited this song in the app (then their version wins).
        batch.update(
          'songs',
          {
            'filePath': s.filePath,
            'durationMs': s.duration.inMilliseconds,
            if (!editedIds.contains(s.id)) ...{
              'title': s.title,
              'artist': s.artist,
              'album': s.album,
              if (s.genre.isNotEmpty) 'genre': s.genre,
            },
          },
          where: 'id = ?',
          whereArgs: [s.id],
        );
      } else {
        batch.insert('songs', s.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
        changes++;
      }
    }
    for (final id in existingIds.difference(deviceIds)) {
      batch.delete('songs', where: 'id = ?', whereArgs: [id]);
      changes++;
    }
    if (changes > 0) await batch.commit(noResult: true);
    lastScanChanges = changes;

    return deviceSongs;
  }

  /// Returns all cached songs from the database.
  Future<List<Song>> getAllSongs() async {
    final f = await ExcludedFolders.sqlFilter();
    final db = await _db.database;
    final maps = await db.query('songs', where: f?.$1, whereArgs: f?.$2, orderBy: 'title ASC');
    return maps.map(Song.fromMap).toList();
  }

  /// Returns songs sorted by date added (most recent first).
  Future<List<Song>> getRecentlyAdded({int limit = 20}) async {
    final f = await ExcludedFolders.sqlFilter();
    final db = await _db.database;
    final maps = await db.query('songs', where: f?.$1, whereArgs: f?.$2, orderBy: 'dateAdded DESC', limit: limit);
    return maps.map(Song.fromMap).toList();
  }

  /// Returns songs sorted by play count (most played first).
  Future<List<Song>> getMostPlayed({int limit = 20}) async {
    final f = await ExcludedFolders.sqlFilter();
    final db = await _db.database;
    final maps = await db.query('songs', where: f?.$1, whereArgs: f?.$2, orderBy: 'playCount DESC', limit: limit);
    return maps.map(Song.fromMap).toList();
  }

  /// Searches songs by title, artist, or album.
  Future<List<Song>> searchSongs(String query) async {
    if (query.isEmpty) return [];

    final db = await _db.database;
    final results = await db.rawQuery('''
      SELECT * FROM songs
      WHERE (title LIKE ? OR artist LIKE ? OR album LIKE ?) AND LOWER(filePath) NOT LIKE '%/stems/%'
      ORDER BY title ASC
    ''', ['%$query%', '%$query%', '%$query%']);

    return results.map(Song.fromMap).toList();
  }

  /// Returns a song by its ID.
  Future<Song?> getSongById(String id) async {
    final map = await _db.queryById('songs', id);
    return map != null ? Song.fromMap(map) : null;
  }

  /// Returns a song by its file path.
  Future<Song?> getSongByPath(String path) async {
    final maps = await _db.query(
      'songs',
      where: 'filePath = ?',
      whereArgs: [path],
      limit: 1,
    );
    return maps.isNotEmpty ? Song.fromMap(maps.first) : null;
  }

  /// Updates a song's metadata in the database.
  Future<void> updateSong(Song song) async {
    await _db.update('songs', song.toMap(), song.id);
  }

  /// Saves user-edited info. Only the edited columns change (favorite and
  /// play count are kept), and the song is marked so rescans never revert it.
  Future<void> saveEditedInfo(Song song) async {
    await _db.update('songs', {
      'title': song.title,
      'artist': song.artist,
      'album': song.album,
      'genre': song.genre,
      'year': song.year,
      'albumArtPath': song.albumArtPath,
      'version': song.version,
      'userEdited': 1,
    }, song.id);
  }

  /// Forgets a deleted song (its playlist entries and history go with it).
  Future<void> deleteSong(String id) async {
    final db = await _db.database;
    await db.delete('playlist_songs', where: 'songId = ?', whereArgs: [id]);
    await db.delete('playback_history', where: 'songId = ?', whereArgs: [id]);
    await db.delete('songs', where: 'id = ?', whereArgs: [id]);
  }

  /// After a file rename: new path, and moves everything to the new media id
  /// if Android gave the file a new one.
  Future<void> renameSongFile(String id, String newPath, {String? newId}) async {
    final db = await _db.database;
    if (newId == null || newId == id) {
      await db.update('songs', {'filePath': newPath}, where: 'id = ?', whereArgs: [id]);
      return;
    }
    await db.transaction((t) async {
      final rows = await t.query('songs', where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) return;
      await t.delete('songs', where: 'id = ?', whereArgs: [newId]); // scanner may have added it
      await t.insert('songs', {...rows.first, 'id': newId, 'filePath': newPath});
      await t.update('playlist_songs', {'songId': newId}, where: 'songId = ?', whereArgs: [id]);
      await t.update('playback_history', {'songId': newId}, where: 'songId = ?', whereArgs: [id]);
      await t.delete('songs', where: 'id = ?', whereArgs: [id]);
    });
  }

  /// Increments the play count for a song.
  Future<void> incrementPlayCount(String songId) async {
    final db = await _db.database;
    await db.rawUpdate(
      'UPDATE songs SET playCount = playCount + 1 WHERE id = ?',
      [songId],
    );
  }

  /// Toggles the favorite status of a song.
  Future<bool> toggleFavorite(String songId) async {
    final db = await _db.database;
    final result = await db.rawQuery(
      'SELECT isFavorite FROM songs WHERE id = ?',
      [songId],
    );

    if (result.isEmpty) return false;

    final current = (result.first['isFavorite'] as int) == 1;
    final newValue = current ? 0 : 1;

    await db.rawUpdate(
      'UPDATE songs SET isFavorite = ? WHERE id = ?',
      [newValue, songId],
    );

    return !current;
  }

  /// Returns all favorite songs.
  Future<List<Song>> getFavoriteSongs() async {
    final maps = await _db.query(
      'songs',
      where: 'isFavorite = ?',
      whereArgs: [1],
      orderBy: 'title ASC',
    );
    return maps.map(Song.fromMap).toList();
  }

  /// Files in stems folders (left out of the library).
  Future<List<String>> stemPaths() async {
    final db = await _db.database;
    final rows = await db.rawQuery("SELECT filePath FROM songs WHERE LOWER(filePath) LIKE '%/stems/%'");
    return [for (final r in rows) r['filePath'] as String];
  }

  /// Returns all albums (grouped from songs).
  Future<List<Album>> getAllAlbums() async {
    final songs = await getAllSongs();
    return Album.fromSongs(songs);
  }

  /// Returns all artists (grouped from songs).
  Future<List<Artist>> getAllArtists() async {
    final songs = await getAllSongs();
    return Artist.fromSongs(songs);
  }

  /// Records a playback in history.
  Future<void> recordPlayback(String songId) async {
    await _db.insert('playback_history', {
      'songId': songId,
      'playedAt': DateTime.now().toIso8601String(),
      'playCount': 1,
    });
    await incrementPlayCount(songId);
    _historyChanges.add(null);
  }

  /// Returns recently played songs (unique, most recent first).
  Future<List<Song>> getRecentlyPlayed({int limit = 20}) async {
    final db = await _db.database;
    final f = await ExcludedFolders.sqlFilter('s.filePath');
    final results = await db.rawQuery('''
      SELECT s.* FROM songs s
      INNER JOIN playback_history ph ON s.id = ph.songId
      ${f == null ? '' : 'WHERE ${f.$1}'}
      GROUP BY s.id
      ORDER BY MAX(ph.playedAt) DESC
      LIMIT ?
    ''', [...?f?.$2, limit]);

    return results.map(Song.fromMap).toList();
  }

  /// Returns the total song count.
  Future<int> getSongCount() async {
    return _db.count('songs');
  }

  /// Returns true if the media library has been scanned.
  Future<bool> hasMedia() async {
    final count = await getSongCount();
    return count > 0;
  }
}
