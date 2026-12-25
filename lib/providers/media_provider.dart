import '../features/stems/stems.dart';
import '../features/instrumental/instrumental.dart';
import '../features/vault/vault.dart';
import '../services/backup_service.dart';
import '../services/native_bridge.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../shared_widgets/album_art_placeholder.dart' show CustomCovers;
import '../data/models/song.dart';
import '../data/repositories/media_repository.dart';
import '../data/repositories/favorites_repository.dart';
import '../data/repositories/playlist_repository.dart';
import '../data/models/lyrics_data.dart';
import '../services/lyrics_service.dart';
import '../services/audio_handler.dart';
import '../services/audio_player_service.dart';
import '../services/lyrics_sync_service.dart';
import '../services/sleep_timer_service.dart';
import '../services/dynamic_color_service.dart';

// ─── Audio Service ────────────────────────────────────────────

/// Holds the audio service instance. Starts as a stub; upgraded after init.
class AudioServiceReady extends StateNotifier<AudioPlayerService> {
  AudioServiceReady() : super(AudioPlayerService.createStub());

  void setReady(AudioPlayerService svc) => state = svc;
}

final audioServiceReadyProvider =
    StateNotifierProvider<AudioServiceReady, AudioPlayerService>(
  (ref) => AudioServiceReady(),
);

final audioServiceProvider = Provider<AudioPlayerService>((ref) {
  return ref.watch(audioServiceReadyProvider);
});

// ─── Repositories ─────────────────────────────────────────────

final mediaRepositoryProvider = Provider<MediaRepository>((ref) => MediaRepository());
final favoritesRepositoryProvider = Provider<FavoritesRepository>((ref) => FavoritesRepository());
final playlistRepositoryProvider = Provider<PlaylistRepository>((ref) => PlaylistRepository());

// ─── Services ─────────────────────────────────────────────────

final lyricsSyncServiceProvider = Provider<LyricsSyncService>((ref) => LyricsSyncService());
final sleepTimerServiceProvider = Provider<SleepTimerService>((ref) => SleepTimerService());
final dynamicColorServiceProvider = Provider<DynamicColorService>((ref) => DynamicColorService());

// ─── Derived Player State (from real audio service) ──────────

final currentSongProvider = StreamProvider<Song?>((ref) {
  final audioService = ref.watch(audioServiceProvider);
  return audioService.currentSongStream;
});

final isPlayingProvider = StreamProvider<bool>((ref) {
  final audioService = ref.watch(audioServiceProvider);
  return audioService.playingStream;
});

final playerPositionProvider = StreamProvider<Duration>((ref) {
  final audioService = ref.watch(audioServiceProvider);
  return audioService.positionStream;
});

final playerDurationProvider = StreamProvider<Duration>((ref) {
  final audioService = ref.watch(audioServiceProvider);
  return audioService.durationStream;
});

final queueProvider = Provider<List<Song>>((ref) {
  final audioService = ref.watch(audioServiceProvider);
  return audioService.queue;
});

final queueIndexProvider = Provider<int>((ref) {
  final audioService = ref.watch(audioServiceProvider);
  return audioService.currentIndex;
});

final shuffleEnabledProvider = StreamProvider<bool>((ref) {
  final audioService = ref.watch(audioServiceProvider);
  return audioService.shuffleStream;
});

final repeatModeProvider = StreamProvider<TrackRepeatMode>((ref) {
  final audioService = ref.watch(audioServiceProvider);
  return audioService.repeatStream;
});

// ─── Song Lists ───────────────────────────────────────────────

final allSongsProvider = FutureProvider<List<Song>>((ref) async {
  final repo = ref.watch(mediaRepositoryProvider);
  void vaultChanged() => ref.invalidateSelf();
  Vault.store.changes.addListener(vaultChanged);
  ref.onDispose(() => Vault.store.changes.removeListener(vaultChanged));
  // Vault songs can be kept out of the main library (and so out of shuffle).
  // Stems sit in their own folders: they play from the song, not as songs.
  final songs = await Vault.filter(await repo.getAllSongs());
  Stems.setFiles(await repo.stemPaths());
  await Instrumentals.store.load();
  final pairs = Instrumentals.links(songs);
  LocalWaveAudioHandler.exactSeek
    ..clear()
    ..addAll(pairs.keys)
    ..addAll(pairs.values);
  CustomCovers.setAll(songs); // covers set in the app show everywhere
  SameTitle.update(songs);
  return songs;
});

/// Songs that exist as several files with the same title, artist and
/// version (e.g. an MP3 and its converted M4A): lists show their format,
/// so you can tell the copy from the original.
class SameTitle {
  static Set<String> _keys = {};
  static String _key(Song s) => '${s.title.trim().toLowerCase()}|${s.artist.trim().toLowerCase()}|${s.version}';
  static void update(List<Song> songs) {
    final seen = <String>{}, dup = <String>{};
    for (final s in songs) {
      if (!seen.add(_key(s))) dup.add(_key(s));
    }
    _keys = dup;
  }

  /// "MP3", "M4A"… when this song shares its title with another file.
  static String? formatOf(Song s) {
    if (!_keys.contains(_key(s))) return null;
    final dot = s.filePath.lastIndexOf('.');
    return dot < 0 ? null : s.filePath.substring(dot + 1).toUpperCase();
  }
}

final recentlyAddedProvider = FutureProvider<List<Song>>((ref) async {
  final repo = ref.watch(mediaRepositoryProvider);
  return repo.getRecentlyAdded(limit: 20);
});

final mostPlayedProvider = FutureProvider<List<Song>>((ref) async {
  final sub = MediaRepository.historyChanges.listen((_) => ref.invalidateSelf());
  ref.onDispose(sub.cancel);
  final repo = ref.watch(mediaRepositoryProvider);
  return repo.getMostPlayed(limit: 20);
});

final recentlyPlayedProvider = FutureProvider<List<Song>>((ref) async {
  final sub = MediaRepository.historyChanges.listen((_) => ref.invalidateSelf());
  ref.onDispose(sub.cancel);
  final repo = ref.watch(mediaRepositoryProvider);
  return repo.getRecentlyPlayed(limit: 20);
});

final favoriteSongsProvider = FutureProvider<List<Song>>((ref) async {
  final repo = ref.watch(favoritesRepositoryProvider);
  return repo.getFavoriteSongs();
});

final allAlbumsProvider = FutureProvider((ref) async {
  final repo = ref.watch(mediaRepositoryProvider);
  return repo.getAllAlbums();
});

final allArtistsProvider = FutureProvider((ref) async {
  final repo = ref.watch(mediaRepositoryProvider);
  return repo.getAllArtists();
});

// ─── Playlists ────────────────────────────────────────────────

final playlistsProvider = FutureProvider((ref) async {
  final repo = ref.watch(playlistRepositoryProvider);
  return repo.getAllPlaylists();
});

// ─── Search ───────────────────────────────────────────────────

final searchQueryProvider = StateProvider<String>((ref) => '');

final searchResultsProvider = FutureProvider<List<Song>>((ref) async {
  final query = ref.watch(searchQueryProvider);
  if (query.isEmpty) return [];
  final repo = ref.watch(mediaRepositoryProvider);
  return repo.searchSongs(query);
});

// ─── Lyrics ───────────────────────────────────────────────────

/// Lyrics for the currently playing song (embedded tag → .lrc → app storage → online).
/// Re-runs automatically when the lyrics for that song are saved/edited.
final currentSongLyricsProvider = StreamProvider<LyricsData>((ref) async* {
  final currentSong = ref.watch(currentSongProvider).valueOrNull;
  if (currentSong == null) {
    yield LyricsData.empty;
    return;
  }
  final service = LyricsService.instance;
  final cached = service.cached(currentSong.id);
  if (cached != null) {
    yield cached;
  } else {
    // Wait until the user settles on a song (fast next/previous taps) before
    // searching online, so we don't flood the lyrics server.
    var disposed = false;
    ref.onDispose(() => disposed = true);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (disposed) return;
    yield await service.getLyrics(currentSong);
  }
  await for (final id in service.changes) {
    if (id == currentSong.id) {
      yield await service.getLyrics(currentSong);
    }
  }
});
// ─── Media Scanner State ──────────────────────────────────────

final isScanningProvider = StateProvider<bool>((ref) => false);

final hasMediaProvider = FutureProvider<bool>((ref) async {
  final repo = ref.watch(mediaRepositoryProvider);
  return repo.hasMedia();
});

final refreshMediaProvider = FutureProvider<List<Song>>((ref) async {
  final repo = ref.watch(mediaRepositoryProvider);
  return repo.refreshMediaLibrary();
});

/// Rescans the phone for music (pull-to-refresh) and reloads every list.
Future<void> rescanLibrary(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  await NativeBridge.syncFolders(); // files Android hasn't indexed yet
  await ref.read(mediaRepositoryProvider).refreshMediaLibrary();
  refreshAllData(ref);
  final n = MediaRepository.lastScanChanges;
  messenger?.showSnackBar(SnackBar(
    content: Text(n == 0 ? 'Library is up to date' : 'Library updated · $n change${n == 1 ? '' : 's'}'),
    duration: const Duration(seconds: 2),
  ));
}

/// The app's provider container (set in main), for background work such as
/// downloads that must refresh the library after their screen is closed.
ProviderContainer? appContainer;

/// Rescans the phone and refreshes every list (no BuildContext needed).
Future<void> rescanInBackground({bool onlyIfChanged = false}) async {
  final c = appContainer;
  if (c == null) return;
  await c.read(mediaRepositoryProvider).refreshMediaLibrary();
  if (onlyIfChanged && MediaRepository.lastScanChanges == 0) return;
  for (final p in _dataProviders) {
    c.invalidate(p);
  }
}

final List<ProviderOrFamily> _dataProviders = [
  allSongsProvider,
  recentlyAddedProvider,
  mostPlayedProvider,
  recentlyPlayedProvider,
  favoriteSongsProvider,
  allAlbumsProvider,
  allArtistsProvider,
  playlistsProvider,
  hasMediaProvider,
  searchResultsProvider,
];

Timer? _refreshTimer;

/// Refreshes every list soon, at most once per 1.5 s however often it is
/// called (a 40-song album edit reloads the lists a few times, not 40).
/// Needs no screen, so it works from background tasks.
void scheduleRefresh() {
  if (_refreshTimer?.isActive ?? false) return;
  _refreshTimer = Timer(const Duration(milliseconds: 1500), refreshNow);
}

/// Refreshes every list right away.
void refreshNow() {
  final c = appContainer;
  if (c == null) return;
  for (final p in _dataProviders) {
    c.invalidate(p);
  }
  BackupService.schedule();
}

/// Force-refresh all data by invalidating all providers.
void refreshAllData(WidgetRef ref) {
  ref.invalidate(allSongsProvider);
  ref.invalidate(recentlyAddedProvider);
  ref.invalidate(mostPlayedProvider);
  ref.invalidate(recentlyPlayedProvider);
  ref.invalidate(favoriteSongsProvider);
  ref.invalidate(allAlbumsProvider);
  ref.invalidate(allArtistsProvider);
  ref.invalidate(playlistsProvider);
  ref.invalidate(hasMediaProvider);
  ref.invalidate(searchResultsProvider);
  BackupService.schedule();
}
