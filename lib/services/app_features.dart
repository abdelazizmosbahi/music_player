import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Parts of LocalWave you can switch on or off (Settings → Features).
/// Turning one off only hides it / stops it working; nothing is deleted.
enum Feature {
  // Player
  lyrics('Lyrics', 'Lyric line under the cover, Lyrics button, lyrics in the notification and lock screen',
      Icons.lyrics_rounded, 'Player'),
  musicVideos('Music videos (YouTube)', 'Offer to play the official video in place of the cover',
      Icons.smart_display_rounded, 'Player'),
  songStories('Song stories', 'Facts about the song shown over the cover', Icons.auto_stories_rounded, 'Player'),
  upNextCard('"Up next" card', 'Shows the next song near the end of the current one', Icons.skip_next_rounded, 'Player'),
  fixSongInfo('Offer to fix song info',
      'For downloads with no artist/album or a video-style title, ask to fill in the official info '
          'and cover from the internet (only when you accept)',
      Icons.auto_fix_high_rounded, 'Player'),
  // Song menu
  ringtoneMaker('Make ringtone', 'Ringtone cutter in the song menu', Icons.content_cut_rounded, 'Song menu'),
  deleteSong('Delete song', 'Delete option in the song menu (always asks first)',
      Icons.delete_outline_rounded, 'Song menu'),
  // Library & home
  artistPhotos('Artist photos', 'Download official artist photos from the internet', Icons.person_rounded,
      'Library & home'),
  homeRecent('"Recently played" on Home', null, Icons.history_rounded, 'Library & home'),
  homeQuickAccess('"Quick access" on Home', null, Icons.grid_view_rounded, 'Library & home'),
  folderTapSelects('Tap selects folders while selecting',
      'While selecting in Folders, tapping a folder selects it (open it with the arrow). '
          'Off: tapping opens the folder, long-press selects it',
      Icons.touch_app_rounded, 'Library & home');

  final String title;
  final String? subtitle;
  final IconData icon;
  final String group;
  const Feature(this.title, this.subtitle, this.icon, this.group);

  String get _key => 'feature_$name';
}

class AppFeatures extends StateNotifier<Map<Feature, bool>> {
  AppFeatures._() : super({for (final f in Feature.values) f: true}) {
    _load();
  }

  /// App-wide instance, so services can check features too.
  static final instance = AppFeatures._();

  static bool isOn(Feature f) => instance.state[f] ?? true;

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    state = {
      for (final f in Feature.values)
        f: p.getBool(f._key) ?? (f == Feature.fixSongInfo ? p.getBool('offer_fix_song_info') : null) ?? true,
    };
  }

  Future<void> set(Feature f, bool on) async {
    state = {...state, f: on};
    await (await SharedPreferences.getInstance()).setBool(f._key, on);
  }
}

final appFeaturesProvider = StateNotifierProvider<AppFeatures, Map<Feature, bool>>((ref) => AppFeatures.instance);

/// Watch one feature (rebuilds when it is switched).
final featureProvider = Provider.family<bool, Feature>((ref, f) => ref.watch(appFeaturesProvider)[f] ?? true);
