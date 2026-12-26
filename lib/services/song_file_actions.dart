import 'song_store.dart';
import 'app_features.dart';
import 'trash_service.dart';
import 'task_queue.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../core/theme/app_colors.dart';
import '../data/models/song.dart';
import '../features/lyrics/lyrics_background.dart' show refreshCoverArtIn;
import '../providers/media_provider.dart';
import 'lyrics_service.dart';
import 'native_bridge.dart';
import 'song_info_backup.dart';


/// The app's providers: these actions keep working after their screen closes.
ProviderContainer get _app => appContainer!;

/// "All files access": needed to change, rename or delete music files.
Future<bool> ensureMusicFileAccess() async {
  final l = LyricsService.instance;
  if (await l.hasFileWriteAccess()) return true;
  await l.requestFileWriteAccess();
  return l.hasFileWriteAccess();
}

/// Saves edited song info: the app database, the playing queue and the
/// file's own tags. [newArtSource] is a picture to use as the new cover.
/// Returns where it was saved, for the confirmation message.
Future<String> saveSongEdits(WidgetRef ref, Song song, Song updated, {String? newArtSource}) async {
  // Keep the song's original info the first time it is changed.
  await SongInfoBackup.saveIfMissing(song);
  String? savedArtPath;
  if (newArtSource != null) {
    final appDir = await getApplicationDocumentsDirectory();
    final artDir = Directory('${appDir.path}/cover_art');
    if (!await artDir.exists()) await artDir.create(recursive: true);
    var ext = newArtSource.split('.').last.toLowerCase();
    if (ext.length > 4 || ext.contains('/')) ext = 'jpg';
    // New name each time: an overwritten file with the same path keeps
    // showing the old picture from the caches.
    final dest = File('${artDir.path}/song_${song.id}_${DateTime.now().millisecondsSinceEpoch}.$ext');
    await File(newArtSource).copy(dest.path);
    savedArtPath = dest.path;
    // Remove this song's previous custom covers.
    await for (final f in artDir.list()) {
      final n = f.uri.pathSegments.last;
      if (f is File && f.path != dest.path && (n.startsWith('song_${song.id}_') || n.startsWith('song_${song.id}.'))) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
  }
  final saved = updated.copyWith(albumArtPath: savedArtPath ?? updated.albumArtPath);

  // 1. App database: only edited columns, marked so a rescan never reverts
  //    them (keeps favorite/plays).
  await _app.read(mediaRepositoryProvider).saveEditedInfo(saved);
  _app.read(audioServiceProvider).updateCurrentSongInfo(saved);
  if (savedArtPath != null) refreshCoverArtIn(_app, saved, oldArtPath: song.albumArtPath);
  scheduleRefresh();

  // 2. The file's own tags, so the edit survives reinstalls and shows in
  //    other apps. Only fields that actually changed are sent.
  String? changed(String now, String before) => now == before ? null : now;
  try {
    if (!await ensureMusicFileAccess()) return 'in the app only (no permission to edit music files)';
    await NativeBridge.writeTags(
      song.filePath,
      id: song.id,
      title: changed(saved.title, song.title),
      artist: changed(saved.artist, song.artist),
      album: changed(saved.album, song.album),
      genre: changed(saved.genre, song.genre),
      year: changed(saved.year > 0 ? '${saved.year}' : '', song.year > 0 ? '${song.year}' : ''),
      version: changed(saved.version, song.version),
      artPath: savedArtPath,
    );
    return 'in the song file';
  } catch (e) {
    return 'in the app only (${e is PlatformException ? e.message : e})';
  }
}

bool get _trashOn => AppFeatures.isOn(Feature.trash);

/// To the Trash (30 days) when it's on, otherwise deleted for good.
Future<void> _deleteFile(Song song) async {
  if (_trashOn) {
    await TrashService.instance.moveToTrash(song);
  } else {
    await NativeBridge.deleteSong(song.id, song.filePath);
  }
}

/// Asks for confirmation, then deletes the song file from the phone.
/// Returns true when it was deleted.
Future<bool> confirmAndDeleteSong(BuildContext context, WidgetRef ref, Song song) async {
  final name = song.filePath.split('/').last;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.card,
      icon: Icon(_trashOn ? Icons.delete_outline_rounded : Icons.delete_forever_rounded,
          color: AppColors.error, size: 32),
      title: const Text('Delete this song?'),
      content: Text(_trashOn
          ? '"${song.title}" will be moved to the Trash for 30 days.\n\n$name\n\n'
              'You can restore it from Library > Trash, with its playlists and info.'
          : '"${song.title}" will be permanently deleted from your phone.\n\n$name\n\n'
              'It is also removed from your playlists. This can\'t be undone.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (!await ensureMusicFileAccess()) {
    messenger?.showSnackBar(const SnackBar(content: Text('LocalWave needs "All files access" to delete songs')));
    return false;
  }
  try {
    await _deleteFile(song);
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text("Couldn't delete: ${e is PlatformException ? e.message : e}")));
    return false;
  }
  await _app.read(audioServiceProvider).removeSongEverywhere(song.id);
  await _app.read(mediaRepositoryProvider).deleteSong(song.id);
  scheduleRefresh();
  messenger?.showSnackBar(SnackBar(content: Text(_trashOn ? 'Moved "${song.title}" to the Trash' : 'Deleted "${song.title}"')));
  return true;
}

/// Characters Android file names can't contain.
final _badChars = RegExp(r'[\\/:*?"<>|\x00-\x1F]');

String fileBaseName(String path) {
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

String fileExtension(String path) {
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(dot) : '';
}

/// Renames the song's file (the extension is kept). Returns the updated song,
/// or throws a readable message.
Future<Song> renameSongFile(WidgetRef ref, Song song, String newBase) async {
  final base = newBase.replaceAll(_badChars, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (base.isEmpty || base == '.' || base == '..') throw 'Enter a file name';
  if (base == fileBaseName(song.filePath)) return song;
  if (!await ensureMusicFileAccess()) throw 'LocalWave needs "All files access" to rename files';
  final ({String path, String? id}) r;
  try {
    r = await NativeBridge.renameSong(song.id, song.filePath, '$base${fileExtension(song.filePath)}');
  } on PlatformException catch (e) {
    throw e.message ?? 'Rename failed';
  }
  return _afterFileChange(ref, song, r.path, r.id);
}

Future<Song> _afterFileChange(WidgetRef ref, Song song, String newPath, String? id) async {
  final newId = id ?? song.id;
  await _app.read(mediaRepositoryProvider).renameSongFile(song.id, newPath, newId: newId);
  await SongInfoBackup.rename(song.id, newId);
  await SongStore.renamePath(song.filePath, newPath);
  final updated = song.copyWith(id: newId, filePath: newPath);
  final audio = _app.read(audioServiceProvider);
  if (newId == song.id) {
    audio.updateCurrentSongInfo(updated);
  } else {
    audio.replaceSong(song.id, updated);
  }
  scheduleRefresh();
  return updated;
}

/// Moves the song's file into [folder]. Returns the updated song, or throws
/// a readable message.
Future<Song> moveSongFile(WidgetRef ref, Song song, String folder) async {
  if (!await ensureMusicFileAccess()) throw 'LocalWave needs "All files access" to move files';
  final ({String path, String? id}) r;
  try {
    r = await NativeBridge.moveSong(song.id, song.filePath, folder);
  } on PlatformException catch (e) {
    throw e.message ?? 'Move failed';
  }
  return _afterFileChange(ref, song, r.path, r.id);
}

/// Puts back the info the song had before LocalWave first changed it
/// (title, artist, album, genre, year, version and cover), in the app and
/// in the file. Returns where it was saved.
Future<String> restoreOriginalInfo(WidgetRef ref, Song song) async {
  final original = SongInfoBackup.original(song);
  if (original == null) return 'nowhere (no original info saved)';
  final cover = SongInfoBackup.originalCover(song.id);
  String? artCopy;
  if (cover != null) {
    final appDir = await getApplicationDocumentsDirectory();
    final artDir = Directory('${appDir.path}/cover_art');
    if (!await artDir.exists()) await artDir.create(recursive: true);
    artCopy = '${artDir.path}/song_${song.id}_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await File(cover).copy(artCopy);
    await for (final f in artDir.list()) {
      final n = f.uri.pathSegments.last;
      if (f is File && f.path != artCopy && n.startsWith('song_${song.id}_')) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
  }
  final saved = original.copyWith(albumArtPath: artCopy, clearAlbumArt: artCopy == null);
  await _app.read(mediaRepositoryProvider).saveEditedInfo(saved);
  _app.read(audioServiceProvider).updateCurrentSongInfo(saved);
  refreshCoverArtIn(_app, saved, oldArtPath: song.albumArtPath);
  scheduleRefresh();

  String tag(String v) => v.trim().toLowerCase() == '<unknown>' ? '' : v;
  var where = 'in the song file';
  try {
    if (!await ensureMusicFileAccess()) {
      where = 'in the app only (no permission to edit music files)';
    } else {
      await NativeBridge.writeTags(
        song.filePath,
        id: song.id,
        title: tag(saved.title),
        artist: tag(saved.artist),
        album: tag(saved.album),
        genre: saved.genre,
        year: saved.year > 0 ? '${saved.year}' : '',
        version: saved.version,
        artPath: artCopy,
        removeArt: artCopy == null,
      );
    }
  } catch (e) {
    where = 'in the app only (${e is PlatformException ? e.message : e})';
  }
  await SongInfoBackup.remove(song.id);
  return where;
}

/// Gives every song of an album the same cover (in the app and in each
/// file). [onProgress] gets the number of songs done. Returns how many files
/// got the cover written into them.
Future<int> setAlbumCover(WidgetRef ref, List<Song> songs, String imagePath,
    {void Function(int done)? onProgress}) async {
  var inFiles = 0;
  for (var i = 0; i < songs.length; i++) {
    final where = await saveSongEdits(ref, songs[i], songs[i], newArtSource: imagePath);
    if (where == 'in the song file') inFiles++;
    onProgress?.call(i + 1);
  }
  return inFiles;
}

/// Deletes several songs after one confirmation. Returns how many were deleted.
Future<int> confirmAndDeleteSongs(BuildContext context, WidgetRef ref, List<Song> songs) async {
  if (songs.isEmpty) return 0;
  if (songs.length == 1) return await confirmAndDeleteSong(context, ref, songs.single) ? 1 : 0;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.card,
      icon: const Icon(Icons.delete_forever_rounded, color: AppColors.error, size: 32),
      title: Text('Delete ${songs.length} songs?'),
      content: Text(
        '${songs.take(5).map((s) => '• ${s.title}').join('\n')}'
        '${songs.length > 5 ? '\n…and ${songs.length - 5} more' : ''}\n\n'
        '${_trashOn ? 'They will be moved to the Trash for 30 days (Library > Trash), and can be restored '
            'with their playlists and info.' : 'These files will be permanently deleted from your phone and '
            'removed from your playlists. This can\'t be undone.'}',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text('Delete ${songs.length}'),
        ),
      ],
    ),
  );
  if (ok != true) return 0;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (!await ensureMusicFileAccess()) {
    messenger?.showSnackBar(const SnackBar(content: Text('LocalWave needs "All files access" to delete songs')));
    return 0;
  }
    // One Android dialog to allow changing all of them.
  if (!await NativeBridge.requestWrite([for (final x in songs) x.id])) return 0;
  TaskQueue.instance.run<Song>(
    'Deleting songs',
    songs,
    (song) async {
      try {
        await _deleteFile(song);
      } on PlatformException catch (e) {
        throw e.message ?? 'delete failed';
      } on FileSystemException catch (e) {
        throw e.message;
      }
      await _app.read(audioServiceProvider).removeSongEverywhere(song.id);
      await _app.read(mediaRepositoryProvider).deleteSong(song.id);
      await SongInfoBackup.remove(song.id);
      scheduleRefresh();
    },
    summary: (t) => t.failed == 0 && !t.cancelled
        ? (_trashOn ? 'Moved ${t.done} songs to the Trash' : 'Deleted ${t.done} songs')
        : 'Deleted ${t.done - t.failed} of ${t.total} songs${t.firstError == null ? '' : ' (${t.firstError})'}',
  );
  return songs.length;
}
