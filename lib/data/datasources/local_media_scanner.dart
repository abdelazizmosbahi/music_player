import 'dart:io';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../core/constants.dart';
import '../models/song.dart';

class LocalMediaScanner {
  final OnAudioQuery _audioQuery = OnAudioQuery();

  /// Requests the necessary storage permissions.
  Future<bool> requestPermission() async {
    if (Platform.isIOS) return true; // own Documents folder: no permission needed
    // Android 13+ uses READ_MEDIA_AUDIO, older versions use READ_EXTERNAL_STORAGE
    final status = await Permission.audio.request();
    if (status.isGranted) return true;

    // Fallback for older Android versions
    final storageStatus = await Permission.storage.request();
    return storageStatus.isGranted;
  }

  /// Checks if permission is already granted.
  Future<bool> hasPermission() async {
    if (Platform.isIOS) return true;
    final audioStatus = await Permission.audio.status;
    if (audioStatus.isGranted) return true;

    final storageStatus = await Permission.storage.status;
    return storageStatus.isGranted;
  }

  /// Scans the device for all audio files and returns them as Song objects.
  Future<List<Song>> scanAllSongs() async {
    if (Platform.isIOS) return _scanIosDocuments();
    if (!await hasPermission()) {
      final granted = await requestPermission();
      if (!granted) return [];
    }

    try {
      final List<SongModel> songs = await _audioQuery.querySongs(
        sortType: SongSortType.DATE_ADDED,
        orderType: OrderType.DESC_OR_GREATER,
        uriType: UriType.EXTERNAL,
      );

      return songs
          .where((audio) => _isSupportedFormat(audio.data))
          .where(_isRealMusic)
          .map<Song>(_mapToSong)
          .toList();
    } catch (e) {
      return [];
    }
  }

  /// Scans for songs by a specific artist.
  Future<List<Song>> scanSongsByArtist(String artistName) async {
    final allSongs = await scanAllSongs();
    return allSongs.where((s) => s.artist == artistName).toList();
  }

  /// Scans for songs in a specific album.
  Future<List<Song>> scanSongsByAlbum(String albumName) async {
    final allSongs = await scanAllSongs();
    return allSongs.where((s) => s.album == albumName).toList();
  }

  /// Gets album art for a specific song.
  Future<String?> getAlbumArt(int songId) async {
    try {
      final art = await _audioQuery.queryArtwork(
        songId,
        ArtworkType.AUDIO,
      );
      // on_audio_query returns artwork as bytes, we don't extract path here
      // Album art will be handled via the queryArtwork widget or cached bytes
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Maps an AudioModel from on_audio_query to our Song model.
  Song _mapToSong(SongModel audio) {
    return Song(
      id: audio.id.toString(),
      title: audio.title.isNotEmpty ? audio.title : 'Unknown',
      artist: audio.artist ?? 'Unknown Artist',
      album: audio.album ?? 'Unknown Album',
      genre: (audio.genre ?? '').trim(),
      filePath: audio.data,
      duration: Duration(milliseconds: audio.duration ?? 0),
      dateAdded: DateTime.fromMillisecondsSinceEpoch(
        (audio.dateAdded ?? 0) * 1000,
      ),
    );
  }

  /// iOS doesn't let apps read the phone's music library files, so on iPhone
  /// LocalWave plays songs copied into its own folder (Files app → On My
  /// iPhone → LocalWave, or Finder/iTunes file sharing from a computer).
  Future<List<Song>> _scanIosDocuments() async {
    final docs = await getApplicationDocumentsDirectory();
    final songs = <Song>[];
    final skip = ['/lyrics/', '/cover_art/', '/bieberpedia', '/autosync'];
    try {
      await for (final e in docs.list(recursive: true, followLinks: false)) {
        if (e is! File) continue;
        final path = e.path;
        if (!_isSupportedFormat(path) || skip.any(path.contains)) continue;
        final stat = await e.stat();
        final name = path.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
        // "Artist - Title" filenames are common; otherwise the name is the title.
        final parts = name.split(' - ');
        final hasArtist = parts.length >= 2;
        final folder = e.parent.path.split('/').last;
        songs.add(Song(
          id: path.hashCode.abs().toString(),
          title: hasArtist ? parts.sublist(1).join(' - ').trim() : name,
          artist: hasArtist ? parts.first.trim() : 'Unknown Artist',
          album: folder == docs.path.split('/').last ? 'Unknown Album' : folder,
          filePath: path,
          duration: Duration.zero, // filled in when the song plays
          dateAdded: stat.modified,
        ));
      }
    } catch (_) {}
    return songs;
  }

  /// Excludes notification sounds, ringtones, alarms and tiny clips.
  bool _isRealMusic(SongModel audio) {
    if (audio.isNotification == true || audio.isRingtone == true || audio.isAlarm == true) {
      return false;
    }
    final path = audio.data.toLowerCase();
    const systemFolders = ['/notifications/', '/ringtones/', '/alarms/', '/ui/', '/audio/ui/'];
    if (systemFolders.any(path.contains)) return false;
    return (audio.duration ?? 0) >= 20000; // shorter than 20s: not a song
  }

  /// Checks if a file path has a supported audio extension.
  bool _isSupportedFormat(String path) {
    final lower = path.toLowerCase();
    return AppConstants.supportedExtensions.any(lower.endsWith);
  }
}
