import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LyricsSettings {
  /// Search LRCLIB automatically when a song has no lyrics.
  final bool autoFetch;

  /// Write auto-found lyrics straight into the song file's tags.
  final bool autoSaveToFile;

  /// Show the current lyric line in the media notification / lock screen player.
  final bool notificationLyrics;

  /// Show a full-screen player (song + synced lyrics) on top of the lock screen.
  final bool lockScreenPlayer;

  /// Keep the display awake while the lyrics screen is open.
  final bool keepScreenOn;

  /// Time unsynced lyrics automatically by listening to the song on-device.
  final bool autoSync;

  /// Spinning vinyl bubble floating over other apps while music plays.
  final bool floatingBubble;

  /// Only use the internet for songs the user opens (not in the background).
  final bool dataSaver;

  /// Lyrics screen shows animated lyrics (moving lines + emojis) instead of the list.
  final bool animatedLyrics;

  /// Seconds jumped by the -/+ buttons on the lyrics screen.
  final int seekSeconds;

  const LyricsSettings({
    this.autoFetch = true,
    this.autoSaveToFile = true,
    this.notificationLyrics = true,
    this.lockScreenPlayer = true,
    this.keepScreenOn = false,
    this.autoSync = true,
    this.floatingBubble = true,
    this.dataSaver = true,
    this.animatedLyrics = false,
    this.seekSeconds = 10,
  });

  LyricsSettings copyWith({
    bool? autoFetch,
    bool? autoSaveToFile,
    bool? notificationLyrics,
    bool? lockScreenPlayer,
    bool? keepScreenOn,
    bool? autoSync,
    bool? floatingBubble,
    bool? dataSaver,
    bool? animatedLyrics,
    int? seekSeconds,
  }) =>
      LyricsSettings(
        autoFetch: autoFetch ?? this.autoFetch,
        autoSaveToFile: autoSaveToFile ?? this.autoSaveToFile,
        notificationLyrics: notificationLyrics ?? this.notificationLyrics,
        lockScreenPlayer: lockScreenPlayer ?? this.lockScreenPlayer,
        keepScreenOn: keepScreenOn ?? this.keepScreenOn,
        autoSync: autoSync ?? this.autoSync,
        floatingBubble: floatingBubble ?? this.floatingBubble,
        dataSaver: dataSaver ?? this.dataSaver,
        animatedLyrics: animatedLyrics ?? this.animatedLyrics,
        seekSeconds: seekSeconds ?? this.seekSeconds,
      );
}

/// App-wide singleton so non-widget services can read settings too.
class LyricsSettingsNotifier extends StateNotifier<LyricsSettings> {
  LyricsSettingsNotifier._() : super(const LyricsSettings()) {
    _load();
  }

  static final LyricsSettingsNotifier instance = LyricsSettingsNotifier._();

  LyricsSettings get current => state;

  static const _kAutoFetch = 'lyrics_auto_fetch';
  static const _kAutoSave = 'lyrics_auto_save_file';
  static const _kNotif = 'lyrics_notification';
  static const _kOverLock = 'lock_screen_player';
  static const _kKeepOn = 'lyrics_keep_screen_on';
  static const _kAutoSync = 'lyrics_auto_sync';
  static const _kBubble = 'floating_bubble';
  static const _kDataSaver = 'data_saver';
  static const _kAnimated = 'animated_lyrics';
  static const _kSeek = 'lyrics_seek_seconds';

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      state = LyricsSettings(
        autoFetch: p.getBool(_kAutoFetch) ?? true,
        autoSaveToFile: p.getBool(_kAutoSave) ?? true,
        notificationLyrics: p.getBool(_kNotif) ?? true,
        lockScreenPlayer: p.getBool(_kOverLock) ?? true,
        keepScreenOn: p.getBool(_kKeepOn) ?? false,
        autoSync: p.getBool(_kAutoSync) ?? true,
        floatingBubble: p.getBool(_kBubble) ?? true,
        dataSaver: p.getBool(_kDataSaver) ?? true,
        animatedLyrics: p.getBool(_kAnimated) ?? false,
        seekSeconds: p.getInt(_kSeek) ?? 10,
      );
    } catch (_) {}
  }

  Future<void> update(LyricsSettings s) async {
    state = s;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kAutoFetch, s.autoFetch);
    await p.setBool(_kAutoSave, s.autoSaveToFile);
    await p.setBool(_kNotif, s.notificationLyrics);
    await p.setBool(_kOverLock, s.lockScreenPlayer);
    await p.setBool(_kKeepOn, s.keepScreenOn);
    await p.setBool(_kAutoSync, s.autoSync);
    await p.setBool(_kBubble, s.floatingBubble);
    await p.setBool(_kDataSaver, s.dataSaver);
    await p.setBool(_kAnimated, s.animatedLyrics);
    await p.setInt(_kSeek, s.seekSeconds);
  }
}

final lyricsSettingsProvider =
    StateNotifierProvider<LyricsSettingsNotifier, LyricsSettings>(
  (ref) => LyricsSettingsNotifier.instance,
);
