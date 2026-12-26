import 'services/ads.dart';
import 'services/premium_store.dart';
import 'features/instrumental/instrumental.dart';
import 'features/era/era_mode.dart';
import 'features/versions/versions.dart';
import 'features/lyrics_find/lyrics_find.dart';
import 'features/transitions/pair_transitions.dart';
import 'features/anniversary/release_days.dart';
import 'features/car/car_mode.dart';
import 'features/night/night_mode.dart';
import 'features/moments/moments.dart';
import 'features/capsules/memory_capsules.dart';
import 'services/song_store.dart';
import 'services/backup_service.dart';
import 'services/tracklist_service.dart';
import 'features/lyrics/lyric_scenes.dart' show loadCalmLyricEffects;
import 'shared_widgets/alphabet_song_list.dart' show loadAlphabetStyle;
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
import 'services/trash_service.dart';
import 'services/loudness_service.dart';
import 'services/custom_artist_photos.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'services/song_info_backup.dart';
import 'services/auto_rescan.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:audio_service/audio_service.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app.dart';
import 'core/constants.dart';
import 'providers/media_provider.dart';
import 'services/audio_handler.dart';
import 'services/audio_player_service.dart';
import 'services/lock_screen_lyrics.dart';
import 'services/lock_screen_player_controller.dart';
import 'services/network_access.dart';
import 'services/vinyl_bubble_controller.dart';
import 'services/widget_controller.dart';

/// Global audio service instance — starts as stub, upgraded after init.
late AudioPlayerService audioService;

/// Set when the background audio service failed to start (shown in Settings).
String? audioInitError;

/// Global provider container so we can update audio service after init.
late final ProviderContainer _container;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarBrightness: Brightness.dark,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF121212),
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  unawaited(SongInfoBackup.load());
  unawaited(CustomArtistPhotos.load());
  unawaited(TrashService.instance.purgeOld()); // over 30 days in the Trash
  await LoudnessService.instance.load();
  unawaited(loadAlphabetStyle());
  SongStore.onChanged = BackupService.schedule;
  unawaited(loadCalmLyricEffects());
  unawaited(EraMode.load());
  unawaited(EraFonts.load());
  // FFmpeg keeps every past run's logs in memory: keep only a few.
  unawaited(FFmpegKitConfig.setSessionHistorySize(3));
  AutoRescan.instance.start();

  // Start with a stub so the UI can render immediately.
  audioService = AudioPlayerService.createStub();

  _container = ProviderContainer();
  appContainer = _container;

  runApp(
    UncontrolledProviderScope(
      container: _container,
      child: const LocalWaveApp(),
    ),
  );

  // Initialize audio service AFTER the first frame renders.
  _initAudioService();
  // Premium: what this Google account owns.
  // Then ads (consent form first where needed), none with Premium.
  unawaited(PremiumStore.init().then((_) => Ads.init()));
}

Future<void> _initAudioService() async {
  try {
    // Request notification permission on Android 13+
    if (Platform.isAndroid) {
      await Permission.notification.request();
      // Without this, Android's App Standby can cut LocalWave's internet
      // (lyrics / artist photos fail with "Network is unreachable").
      await NetworkAccess.askOnce();
    }

    final audioHandler = await AudioService.init<LocalWaveAudioHandler>(
      builder: () => LocalWaveAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.localwave.audio',
        androidNotificationChannelName: 'LocalWave Music',
        androidNotificationChannelDescription: 'Playback controls and lyrics',
        // Keep the notification (and lock-screen player) visible while paused.
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
        androidNotificationIcon: 'drawable/notification_icon',
        androidShowNotificationBadge: false,
        fastForwardInterval: Duration(seconds: 10),
        rewindInterval: Duration(seconds: 10),
      ),
    ).timeout(const Duration(seconds: 15));

    try {
      final prefs = await SharedPreferences.getInstance();
      audioHandler.crossfadeSeconds = prefs.getInt(AppConstants.keyCrossfadeDuration) ?? 6;
      final style = prefs.getString('transition_style');
      audioHandler.transitionStyle = TransitionStyle.values
          .firstWhere((s) => s.name == style, orElse: () => TransitionStyle.crossfade);
      audioHandler.transitionSounds = prefs.getBool('transition_sounds') ?? false;
    } catch (_) {}

    await audioHandler.restoreModes(); // shuffle / repeat as you left them
    await audioHandler.restoreEqualizer();
    audioService = AudioPlayerService(audioHandler);
    _container.read(audioServiceReadyProvider.notifier).setReady(audioService);

    // Current lyric line in the notification + lock screen.
    LockScreenLyrics(audioHandler).start();
    // Mix / set files: skip and show per tracklist entry.
    TracklistService.instance.start(audioHandler);
    // Memory capsules come back a year later.
    Capsules.start();
    // Your moments: the parts you seek back to.
    Moments.start(audioHandler);
    // Night mode (turned on last night? off again at 7:00).
    unawaited(NightMode.start(audioHandler));
    CarMode.start();
    unawaited(PairTransitions.start());
    unawaited(LyricsIndex.start());
    unawaited(Versions.store.load());
    unawaited(Instrumentals.store.load()); // lyrics search index, built in the background
    unawaited(ReleaseDays.start()); // fills in release dates in the background
    // Full-screen player over the lock screen.
    LockScreenPlayerController.init(audioHandler);
    // Floating vinyl bubble over other apps.
    VinylBubbleController.init(audioHandler);
    // Home-screen widgets.
    WidgetController.init(audioHandler);
  } catch (e, st) {
    // Without this, playback still works but there is NO notification /
    // lock-screen player. Usually means MainActivity is not an
    // AudioServiceActivity or the manifest is missing the AudioService entry.
    debugPrint('AudioService init failed: $e\n$st');
    audioInitError = e.toString();
  }
}
