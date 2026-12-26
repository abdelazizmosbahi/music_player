import 'premium.dart';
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
  swipePlayer('Swipe the cover for next / previous', 'Swipe left for the next song, right for the previous one',
      Icons.swipe_rounded, 'Player'),
  versions('Version time machine', 'Link demo / leak / final files of one song and switch between them at the same moment',
      Icons.history_rounded, 'Player'),
  versionDiff('Spot the difference', 'Compare the lyrics of two linked versions, marked on the seek bar',
      Icons.difference_rounded, 'Player'),
  bpVersions('Bieberpedia song versions', 'Pick which version on the page is your file; lyrics and story follow it',
      Icons.layers_rounded, 'Player'),
  familyTree('Song family tree', 'A map of a song\'s demos, leaks, final and remixes; tap one to play',
      Icons.account_tree_rounded, 'Player'),
  eraMode('Era mode', 'Each decade gets its own colors, font and moving background (Calm effects keeps it still)',
      Icons.palette_rounded, 'Player'),
  songParts('Song parts and singer styles', 'Chorus, verse, bridge… and who sings each line, each with its own look',
      Icons.queue_music_rounded, 'Player'),
  instrumentals('Instrumental switch', 'Links instrumentals to their songs; switch between them while playing, in step',
      Icons.piano_rounded, 'Player'),
  linerNotes('Liner notes live', 'Bieberpedia fact cards at the line they are about',
      Icons.sticky_note_2_outlined, 'Player'),
  collection('Collection tracker', 'Per era: which songs and versions you have and which are missing (Bieberpedia)',
      Icons.fact_check_rounded, 'Library'),
  quickCollection('Collection & tracker button', 'A small button on every page that opens the collection or the tracker',
      Icons.bookmarks_rounded, 'Library'),
  trackerBadge('Verified badge', 'A tick next to songs linked to a tracker song (found surely or picked by you)',
      Icons.verified_rounded, 'Library'),
  missingLeaks('Missing leaks on era albums', 'On an era album ("Bizzle Era"…): the leaked songs of that era you don\'t have yet, faded',
      Icons.playlist_remove_rounded, 'Library'),
  eraCovers('Era covers when organizing', 'A song moved into an era folder gets that era\'s cover (BIEBS/Leaks/Covers) and album',
      Icons.photo_album_rounded, 'Library'),
  geniusAbout('Song stories from Genius', 'For other artists: the Genius description of the song over the cover, like Bieberpedia',
      Icons.auto_stories_rounded, 'Player'),
  stems('Stems', 'Songs with a stems folder (STEMS/<song>): a ring of parts to mute or hear alone',
      Icons.donut_large_rounded, 'Player'),
  eraOrganizer('Organize by era', 'Leaks to their Bieberpedia era folder, instrumentals and demos next to their song, tracker names, album folder names; lock files to keep them put',
      Icons.drive_file_move_rounded, 'Library'),
  concerts('Build your own concert', 'Setlists with your versions, intro, interludes and encore, played as one show',
      Icons.stadium_rounded, 'Home'),
  lyricsFind('Find by lyrics', 'Type or say a line: searches all saved lyrics and plays from that line (button in Search)',
      Icons.format_quote_rounded, 'Home'),
  pairTransitions('Your own transitions', 'For a pair of songs: where the first leaves, where the second comes in, and the style',
      Icons.merge_type_rounded, 'Player'),
  releaseDays('Release-day anniversaries', '"Released 10 years ago today" on Home, from the dates you type in',
      Icons.cake_rounded, 'Home'),
  vault('Vault', 'A shelf for unreleased songs with version, source note and date; can hide them and lock with a PIN',
      Icons.lock_rounded, 'Library'),
  oneSecond('One-second challenge', 'Guess the song (and version) from a 1, 2 or 5 second clip; button on Home',
      Icons.quiz_rounded, 'Home'),
  carMode('Car mode', 'Huge buttons, swipe anywhere to skip, screen on; can open when the car\'s Bluetooth connects',
      Icons.directions_car_rounded, 'Player'),
  nightMode('Night mode', 'Softer peaks, dim screen, black player, slow fade-out with the sleep timer; off at 7:00',
      Icons.bedtime_rounded, 'Player'),
  moments('Your moments', 'The parts you go back to glow on the seek bar; long-press it to mark one. "Play my moments" in the song menu',
      Icons.auto_awesome_rounded, 'Player'),
  playerShare('Share button', 'Share the song file from the player', Icons.share_rounded, 'Player'),
  playerQueue('Queue button', 'Open the queue from the player', Icons.queue_music_rounded, 'Player'),
  playerEq('Equalizer button', 'Open the equalizer from the player', Icons.equalizer_rounded, 'Player'),
  fixSongInfo('Offer to fix song info',
      'For downloads with no artist/album or a video-style title, ask to fill in the official info '
          'and cover from the internet (only when you accept)',
      Icons.auto_fix_high_rounded, 'Player'),
  // Song menu (⋮ in the player)
  menuAddToQueue('Add to queue', null, Icons.playlist_add_rounded, 'Song menu'),
  menuPlayNext('Play next', null, Icons.playlist_play_rounded, 'Song menu'),
  sleepTimerMenu('Sleep timer', null, Icons.timer_rounded, 'Song menu'),
  editSongInfo('Edit song info', 'Edit title, artist, cover, lyrics, file name', Icons.edit_rounded, 'Song menu'),
  fixInfoMenu('Fix info from internet', null, Icons.travel_explore_rounded, 'Song menu'),
  songInfo('Song info & file location', null, Icons.info_outline_rounded, 'Song menu'),
  restoreInfo('Restore original info', 'Shown only for songs whose info LocalWave changed',
      Icons.restore_rounded, 'Song menu'),
  moveSong('Move to folder', 'Move the song file to another folder', Icons.drive_file_move_rounded, 'Song menu'),
  convert('Convert into…', 'Make a copy in MP3, M4A, FLAC, WAV or ALAC (the original is never changed)', Icons.change_circle_outlined, 'Song menu'),
  memoryCapsules('Memory capsule', 'Pin a note or photo to a song; it comes back when you play it a year later',
      Icons.hourglass_bottom_rounded, 'Song menu'),
  ringtoneMaker('Make ringtone', 'Ringtone cutter', Icons.content_cut_rounded, 'Song menu'),
  deleteSong('Delete song', 'Always asks first', Icons.delete_outline_rounded, 'Song menu'),
  // Home
  downloads('Downloads', 'Download icon on Home (free music search & download)', Icons.download_rounded, 'Home'),
  homeRecent('"Recently played"', null, Icons.history_rounded, 'Home'),
  homeQuickAccess('"Quick access"', null, Icons.grid_view_rounded, 'Home'),
  homeAllSongs('"All songs"', null, Icons.library_music_rounded, 'Home'),
  // Library
  tabAlbums('Albums tab', null, Icons.album_rounded, 'Library'),
  tabArtists('Artists tab', null, Icons.person_rounded, 'Library'),
  tabPlaylists('Playlists tab', null, Icons.queue_music_rounded, 'Library'),
  tabFolders('Folders tab', null, Icons.folder_rounded, 'Library'),
  tabGenres('Genres tab', null, Icons.category_rounded, 'Library'),
  artistPhotos('Artist photos', 'Download official artist photos from the internet', Icons.face_rounded, 'Library'),
  artistFilters('Artist filters', 'All · Solo · With features · Featured on', Icons.filter_list_rounded, 'Library'),
  multiSelect('Multi-select', 'Select several songs/albums/folders to play, queue or add to a playlist',
      Icons.checklist_rounded, 'Library'),
  folderTapSelects('Tap selects folders while selecting',
      'While selecting in Folders, tapping a folder selects it (open it with the arrow). '
          'Off: tapping opens the folder, long-press selects it',
      Icons.touch_app_rounded, 'Library'),
  alphabetBar('A–Z scroll bar', 'Letters on the side of long lists', Icons.sort_by_alpha_rounded, 'Library'),
  backToTop('Back-to-top button', null, Icons.vertical_align_top_rounded, 'Library'),
  pullToRefresh('Pull down to rescan', 'Pull a list down to look for new music', Icons.refresh_rounded, 'Library'),
  trash('Trash', 'Deleted songs wait 30 days in the Trash (Library > Trash) before they are gone',
      Icons.delete_sweep_rounded, 'Library'),
  healthCheck('Check my music files', 'Find duplicates, low quality, distorted or cut-off songs (Settings > Library)',
      Icons.health_and_safety_rounded, 'Library');

  final String title;
  final String? subtitle;
  final IconData icon;
  final String group;
  const Feature(this.title, this.subtitle, this.icon, this.group);

  String get _key => 'feature_$name';
}

/// Simple mode keeps the library, player, lyrics and playlists; these are
/// hidden while it's on (your Full-mode switches are kept, never changed).
const _hiddenInSimple = {
  Feature.musicVideos, Feature.songStories, Feature.upNextCard, Feature.fixSongInfo,
  Feature.playerShare, Feature.playerEq, Feature.fixInfoMenu, Feature.restoreInfo,
  Feature.moveSong, Feature.ringtoneMaker, Feature.downloads, Feature.tabFolders,
  Feature.tabGenres, Feature.artistPhotos, Feature.artistFilters, Feature.folderTapSelects,
  Feature.healthCheck, Feature.memoryCapsules, Feature.moments, Feature.nightMode, Feature.carMode, Feature.oneSecond, Feature.vault, Feature.releaseDays, Feature.pairTransitions, Feature.lyricsFind, Feature.versions, Feature.versionDiff, Feature.bpVersions, Feature.familyTree, Feature.eraMode, Feature.concerts, Feature.collection, Feature.linerNotes, Feature.songParts, Feature.instrumentals, Feature.eraOrganizer, Feature.stems, Feature.geniusAbout, Feature.quickCollection, Feature.trackerBadge, Feature.missingLeaks, Feature.eraCovers,
};

/// Not in this edition: the Bieber collection tools (collection, tracker,
/// organize by era and what hangs on them). Always off, not listed.
const removedFeatures = {
  Feature.collection, Feature.quickCollection, Feature.trackerBadge, Feature.missingLeaks,
  Feature.eraOrganizer, Feature.eraCovers,
  // Artist-specific (Bieberpedia) and Genius text.
  Feature.bpVersions, Feature.linerNotes, Feature.songStories, Feature.geniusAbout,
  // Found through Genius, and plays YouTube muted under your file (against its terms).
  Feature.musicVideos,
  // Downloading songs: a review risk on Google Play.
  Feature.downloads,
};

class AppFeatures extends StateNotifier<Map<Feature, bool>> {
  AppFeatures._() : super({for (final f in Feature.values) f: !removedFeatures.contains(f) && !premiumFeatures.contains(f)}) {
    Premium.active.addListener(_publish); // buying Premium turns its features on
    Premium.load();
    _load();
  }

  static const _kSimple = 'simple_mode';

  /// The switches as you set them (Full mode).
  Map<Feature, bool> _mine = {for (final f in Feature.values) f: true};
  bool _simple = false;
  bool get simple => _simple;

  static bool hiddenBySimple(Feature f) => instance._simple && _hiddenInSimple.contains(f);

  void _publish() => state = {
        for (final f in Feature.values)
          f: !removedFeatures.contains(f) &&
              !Premium.locked(f) &&
              (_mine[f] ?? true) &&
              !(_simple && _hiddenInSimple.contains(f)),
      };

  /// Simple ↔ Full. Nothing is deleted and your own switches stay as they were.
  Future<void> setSimple(bool on) async {
    _simple = on;
    _publish();
    await (await SharedPreferences.getInstance()).setBool(_kSimple, on);
  }

  /// App-wide instance, so services can check features too.
  static final instance = AppFeatures._();

  static bool isOn(Feature f) => !removedFeatures.contains(f) && (instance.state[f] ?? true);

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    _mine = {
      for (final f in Feature.values)
        f: p.getBool(f._key) ?? (f == Feature.fixSongInfo ? p.getBool('offer_fix_song_info') : null) ?? true,
    };
    _simple = p.getBool(_kSimple) ?? false;
    _publish();
  }

  Future<void> set(Feature f, bool on) async {
    _mine = {..._mine, f: on};
    _publish();
    await (await SharedPreferences.getInstance()).setBool(f._key, on);
  }
}

final appFeaturesProvider = StateNotifierProvider<AppFeatures, Map<Feature, bool>>((ref) => AppFeatures.instance);

/// Watch one feature (rebuilds when it is switched).
final featureProvider = Provider.family<bool, Feature>((ref, f) => !removedFeatures.contains(f) && (ref.watch(appFeaturesProvider)[f] ?? true));
