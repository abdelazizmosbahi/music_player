import 'dart:async';
import 'package:just_audio/just_audio.dart';
import '../data/models/song.dart';
import '../data/repositories/media_repository.dart';
import 'audio_handler.dart';

class AudioPlayerService {
  final LocalWaveAudioHandler _audioHandler;
  final MediaRepository _mediaRepository = MediaRepository();
  final bool _isStub;

  AudioPlayerService(this._audioHandler) : _isStub = false {
    _trackPlays();
  }

  /// Records a play once a song has been playing for 5 seconds, however it
  /// started (tap, next/previous, auto-advance, notification, lock screen).
  void _trackPlays() {
    Timer? pending;
    _audioHandler.mediaItem
        .map((item) => item?.extras?['id'] as String?)
        .distinct()
        .listen((id) {
      pending?.cancel();
      if (id == null || id.isEmpty) return;
      pending = Timer(const Duration(seconds: 5), () {
        if (_audioHandler.currentSong?.id == id) {
          _mediaRepository.recordPlayback(id);
        }
      });
    });
  }

  /// Creates a stub service that does nothing — used when audio init fails.
  AudioPlayerService.createStub()
      : _audioHandler = LocalWaveAudioHandler.stub(),
        _isStub = true;

  bool get isStub => _isStub;
  LocalWaveAudioHandler get handler => _audioHandler;
  AudioPlayer get player => _audioHandler.player;

  // ─── Streams ────────────────────────────────────────────────

  // Handler streams follow the active player (it swaps during crossfades).
  Stream<Duration> get positionStream => _audioHandler.positionStream;
  Stream<Duration> get durationStream => _audioHandler.durationStream.map((d) => d ?? Duration.zero);
  Stream<PlayerState> get playerStateStream => _audioHandler.playerStateStream;
  Stream<bool> get playingStream => _audioHandler.playingStream;
  Stream<ProcessingState> get processingStateStream => _audioHandler.processingStateStream;

  /// Stream of the current Song object, derived from audio_service's mediaItem.
  /// The artist field may temporarily hold a lyric line (for the lock screen),
  /// so the real artist is read from extras, and lyric-only updates are
  /// filtered out with distinct() to avoid rebuilding the UI every line.
  Stream<Song?> get currentSongStream => _audioHandler.mediaItem.map((item) {
        if (item == null) return null;
        final id = item.extras?['id'] as String? ?? '';
        final filePath = item.extras?['filePath'] as String? ?? '';
        final albumArtPath = item.extras?['albumArtPath'] as String?;
        return Song(
          id: id,
          // Real title / album: on a tracklist the item shows the entry.
          title: item.extras?['title'] as String? ?? item.title,
          artist: item.extras?['artist'] as String? ?? item.artist ?? 'Unknown',
          version: item.extras?['version'] as String? ?? '',
          album: item.extras?['album'] as String? ?? item.album ?? 'Unknown',
          duration: item.duration ?? Duration.zero,
          filePath: filePath,
          albumArtPath: albumArtPath,
          genre: item.extras?['genre'] as String? ?? '',
          year: item.extras?['year'] as int? ?? 0,
          playCount: item.extras?['playCount'] as int? ?? 0,
          isFavorite: item.extras?['isFavorite'] as bool? ?? false,
          dateAdded: item.extras?['dateAdded'] is int
              ? DateTime.fromMillisecondsSinceEpoch(item.extras!['dateAdded'] as int)
              : DateTime.now(),
        );
      }).distinct((a, b) =>
          a?.id == b?.id &&
          a?.genre == b?.genre &&
          a?.year == b?.year &&
          a?.filePath == b?.filePath &&
          a?.title == b?.title &&
          a?.artist == b?.artist &&
          a?.album == b?.album &&
          a?.albumArtPath == b?.albumArtPath &&
          a?.duration == b?.duration &&
          a?.version == b?.version);

  Duration get position => player.position;
  Duration get duration => player.duration ?? Duration.zero;
  bool get isPlaying => player.playing;

  // ─── Current State ──────────────────────────────────────────

  Song? get currentSong => _audioHandler.currentSong;
  Song? get upNext => _audioHandler.upNext;
  Song? get previousSong => _audioHandler.previousSong;
  List<int> get upcomingIndices => _audioHandler.upcomingIndices;
  void moveUpcoming(int from, int to) => _audioHandler.moveUpcoming(from, to);

  /// Emits whenever the queue's contents or order change.
  Stream<void> get queueChanges => _audioHandler.queue.map((_) {});

  int get crossfadeSeconds => _audioHandler.crossfadeSeconds;
  set crossfadeSeconds(int s) => _audioHandler.crossfadeSeconds = s;
  TransitionStyle get transitionStyle => _audioHandler.transitionStyle;
  set transitionStyle(TransitionStyle s) => _audioHandler.transitionStyle = s;
  bool get transitionSounds => _audioHandler.transitionSounds;
  set transitionSounds(bool v) => _audioHandler.transitionSounds = v;
  List<Song> get queue => _audioHandler.songQueue;
  int get currentIndex => _audioHandler.currentIndex;
  TrackRepeatMode get repeatMode => _audioHandler.repeatMode;
  bool get shuffleEnabled => _audioHandler.shuffleEnabled;

  /// Reactive streams for shuffle/repeat that notify on change.
  Stream<bool> get shuffleStream => _audioHandler.shuffleStream;
  Stream<TrackRepeatMode> get repeatStream => _audioHandler.repeatStream;

  // ─── Playback Controls ─────────────────────────────────────

  Future<void> play() => _audioHandler.play();
  Future<void> pause() => _audioHandler.pause();
  Future<void> togglePlayPause() async {
    if (isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> stop() => _audioHandler.stop();
  Future<void> seek(Duration position) => _audioHandler.seek(position);
  Future<void> skipToNext() => _audioHandler.skipToNext();
  Future<void> skipToPrevious({bool force = false}) => _audioHandler.skipToPrevious(force: force);

  /// Seeks forward or backward by [duration] (default 10 seconds).
  void seekRelative(Duration offset) {
    final newPosition = player.position + offset;
    final clamped = Duration(
      milliseconds: newPosition.inMilliseconds.clamp(0, duration.inMilliseconds),
    );
    seek(clamped);
  }

  // ─── Queue Management ──────────────────────────────────────

  /// Plays a song from a list of songs.
  Future<void> playSong(Song song, {List<Song>? fromList}) async {
    await _audioHandler.playSong(song, fromList: fromList);
  }

  /// Plays all songs starting from the given index.
  Future<void> playAll(List<Song> songs, {int startIndex = 0}) async {
    await _audioHandler.setQueue(songs, startIndex: startIndex);
  }

  /// Plays a list of songs in order.
  Future<void> playPlaylist(List<Song> songs) async {
    await _audioHandler.setQueue(songs, startIndex: 0);
  }

  Future<void> addPlayNext(Song song) =>
      _audioHandler.customAction('addPlayNext', {'song': song});

  Future<void> addToQueue(Song song) =>
      _audioHandler.customAction('addToQueue', {'song': song});

  Future<void> removeFromQueue(int index) =>
      _audioHandler.removeFromQueue(index);

  Future<void> reorderQueue(int oldIndex, int newIndex) =>
      _audioHandler.reorderQueue(oldIndex, newIndex);

  Future<void> clearQueue() => _audioHandler.clearQueue();

  /// Updates song metadata in the handler's in-memory queue.
  /// After a file move/rename that gave the song a new id.
  void replaceSong(String oldId, Song song) =>
      _audioHandler.customAction('replaceSong', {'oldId': oldId, 'song': song});

  /// Takes a deleted song out of the queue (skipping it if it is playing).
  Future<void> removeSongEverywhere(String id) =>
      _audioHandler.customAction('removeSong', {'id': id});

  void updateCurrentSongInfo(Song updated) {
    _audioHandler.customAction('updateSongInfo', {'song': updated});
  }

  // ─── Shuffle & Repeat ───────────────────────────────────────

  void toggleShuffle() {
    final newMode = !shuffleEnabled;
    _audioHandler.customAction('setShuffleMode', {'enabled': newMode});
  }

  void cycleRepeat() {
    _audioHandler.customAction('cycleRepeatMode', null);
  }

  // ─── Helpers ────────────────────────────────────────────────

  /// Returns the progress as a value between 0.0 and 1.0.
  double get progress {
    if (duration.inMilliseconds == 0) return 0.0;
    return (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  }

  /// Sets the volume (0.0 to 1.0).
  Future<void> setVolume(double volume) async {
    await player.setVolume(volume.clamp(0.0, 1.0));
  }

  /// Sets the playback speed (0.5 to 2.0).
  Future<void> setSpeed(double speed) async {
    await player.setSpeed(speed.clamp(0.5, 2.0));
  }

  /// Disposes the player service.
  Future<void> dispose() async {
    await _audioHandler.dispose();
  }
}
