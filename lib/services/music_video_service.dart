import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/models/song.dart';
import 'lyrics_service.dart';
import 'web_lyrics_sources.dart';

void _log(String m) => debugPrint('[MusicVideo] $m');

/// Finds a song's official music video (YouTube id, via Genius) and stores
/// the user's per-song choice of playing it along with the song.
class MusicVideoService {
  MusicVideoService._();
  static final MusicVideoService instance = MusicVideoService._();

  final Map<String, String?> _memory = {};
  final Map<String, Future<String?>> _inflight = {};

  static String _idKey(String songId) => 'mv_id_$songId'; // '' = looked up, none
  static String _onKey(String songId) => 'mv_on_$songId';

  Future<String?> videoIdFor(Song song) {
    if (_memory.containsKey(song.id)) return Future.value(_memory[song.id]);
    return _inflight[song.id] ??= _lookup(song).then((id) {
      _memory[song.id] = id;
      return id;
    }).whenComplete(() {
      _inflight.remove(song.id); // block body: never return the Future here
    });
  }

  Future<String?> _lookup(Song song) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_idKey(song.id));
    if (saved != null) return saved.isEmpty ? null : saved;

    final title = LyricsService.cleanTitle(song.title, song.filePath);
    final artist = LyricsService.cleanArtist(song.artist);
    final hit = await GeniusSource.bestHit(title, artist);
    if (hit == null) {
      // Could also be offline; only remember "none" when Genius answered.
      _log('no Genius match for "$title"');
      return null;
    }
    final id = await GeniusSource.officialVideoId(hit);
    _log('"$title" -> ${id ?? 'no video'}');
    await prefs.setString(_idKey(song.id), id ?? '');
    return id;
  }

  /// null = not decided yet (show the question).
  Future<bool?> playWithSong(String songId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_onKey(songId));
  }

  Future<void> setPlayWithSong(String songId, bool on) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_onKey(songId), on);
  }
}

/// Official video id for a song (null if none found).
final musicVideoIdProvider = FutureProvider.family<String?, Song>((ref, song) {
  return MusicVideoService.instance.videoIdFor(song);
});

/// The user's choice for this song: true = play the video with the song.
class MusicVideoChoice extends StateNotifier<bool?> {
  MusicVideoChoice(this.songId) : super(null) {
    MusicVideoService.instance.playWithSong(songId).then((v) {
      if (mounted) state = v;
    });
  }
  final String songId;

  Future<void> set(bool on) async {
    state = on;
    await MusicVideoService.instance.setPlayWithSong(songId, on);
  }
}

final musicVideoChoiceProvider =
    StateNotifierProvider.family<MusicVideoChoice, bool?, String>((ref, songId) => MusicVideoChoice(songId));
