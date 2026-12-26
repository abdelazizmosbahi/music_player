import '../../services/ads.dart';
import '../../services/premium.dart';
import '../premium/premium_screen.dart';
import '../lyrics/lyric_scenes.dart' show calmLyricEffects, setCalmLyricEffects;
import '../../shared_widgets/alphabet_song_list.dart' show alphabetDial, setAlphabetDial;
import '../health/health_check_screen.dart';
import '../../services/loudness_service.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/constants.dart';
import '../../providers/media_provider.dart';
import '../../services/lyrics_service.dart';
import '../player_theme/player_theme.dart';
import '../now_playing/player_styles.dart';
import '../../services/audio_handler.dart' show TransitionStyle;
import '../../services/lyrics_settings.dart';
import '../../main.dart' show audioInitError;
import '../equalizer/equalizer_sheet.dart';
import '../../services/excluded_folders.dart';
import '../../services/app_features.dart';
import 'excluded_folders_screen.dart';

enum SettingsSection {
  playback('Playback & sound', 'Crossfade, transitions, equalizer, background play', Icons.graphic_eq_rounded, Color(0xFF1ED760)),
  lyrics('Lyrics', 'Finding, saving, syncing and showing lyrics', Icons.lyrics_rounded, Color(0xFF509BF5)),
  player('Lock screen & floating player', 'Lock-screen player, side bar, notification lyrics', Icons.screen_lock_portrait_rounded, Color(0xFF9C27B0)),
  appearance('Appearance', 'Accent color, player theme and style', Icons.palette_rounded, Color(0xFFFF9800)),
  features('Features', 'Turn any part of the app on or off: player, Home, Library', Icons.tune_rounded, Color(0xFF00BCD4)),
  songMenu('Song menu', 'Choose which options the ⋮ menu of a song shows', Icons.more_vert_rounded, Color(0xFF7C4DFF)),
  library('Library & storage', 'Rescan, data saver, file access, cache', Icons.library_music_rounded, Color(0xFFE91E63)),
  about('About', 'Version, legal, licenses, privacy', Icons.info_rounded, Color(0xFF8D8D8D));

  final String label;
  final String description;
  final IconData icon;
  final Color color;
  const SettingsSection(this.label, this.description, this.icon, this.color);
}

/// Settings: a list of modules; each opens its own page.
class SettingsScreen extends ConsumerStatefulWidget {
  final SettingsSection? section;
  const SettingsScreen({super.key, this.section});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late double _crossfadeDuration =
      ref.read(audioServiceProvider).crossfadeSeconds.toDouble();
  bool _gaplessPlayback = true;

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(section?.label ?? 'Settings'),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: switch (section) {
          null => _menu(),
          SettingsSection.playback => _playbackItems(),
          SettingsSection.lyrics => _lyricsItems(),
          SettingsSection.player => _playerItems(),
          SettingsSection.appearance => _appearanceItems(),
          SettingsSection.features => _featureItems(),
          SettingsSection.songMenu => _songMenuItems(),
          SettingsSection.library => _libraryItems(),
          SettingsSection.about => _aboutItems(),
        },
      ),
    );
  }

  List<Widget> _menu() => [
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Material(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(14),
            child: ValueListenableBuilder<bool>(
              valueListenable: Premium.active,
              builder: (context, has, _) => ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                leading: premiumCrown,
                title: Text(has ? 'Premium' : 'Get Premium', style: AppTextStyles.bodyLarge),
                subtitle: Text(has ? 'Everything unlocked, no ads' : 'Stems, versions, era mode and more · no ads',
                    style: AppTextStyles.bodySmallSecondary),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => openPremium(context),
              ),
            ),
          ),
        ),
        // Where the law asks for it (EU, UK…): change your ad consent.
        FutureBuilder<bool>(
          future: Ads.privacyOptionsNeeded(),
          builder: (context, snap) => snap.data == true
              ? ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: Text('Ad privacy choices', style: AppTextStyles.bodyLarge),
                  onTap: Ads.showPrivacyOptions,
                )
              : const SizedBox.shrink(),
        ),
        // One switch: Simple (library, player, lyrics, playlists) or Full.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Material(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(14),
            child: SwitchListTile(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              secondary: const Icon(Icons.spa_rounded, color: AppColors.accent),
              title: Text('Simple mode', style: AppTextStyles.bodyLarge),
              subtitle: Text(
                ref.watch(appFeaturesProvider.notifier).simple
                    ? 'Library, player, lyrics and playlists only. Turn off for everything'
                    : 'Show only library, player, lyrics and playlists. Nothing is deleted',
                style: AppTextStyles.bodySmallSecondary,
              ),
              value: ref.watch(appFeaturesProvider.select((_) => AppFeatures.instance.simple)),
              onChanged: (v) => AppFeatures.instance.setSimple(v),
            ),
          ),
        ),
        for (final sec in SettingsSection.values)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Material(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(14),
              child: ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                leading: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: sec.color.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(sec.icon, color: sec.color),
                ),
                title: Text(sec.label, style: AppTextStyles.bodyLarge),
                subtitle: Text(sec.description, style: AppTextStyles.bodySmallSecondary),
                trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => SettingsScreen(section: sec),
                )),
              ),
            ),
          ),
      ];

  List<Widget> _playbackItems() => [
          _buildSliderTile(
            title: 'Crossfade',
            subtitle: _crossfadeDuration < 1
                ? 'Off'
                : '${_crossfadeDuration.toInt()} seconds of overlap between songs',
            value: _crossfadeDuration,
            min: 0,
            max: 12,
            divisions: 12,
            onChanged: (value) {
              setState(() => _crossfadeDuration = value);
              ref.read(audioServiceProvider).crossfadeSeconds = value.round();
            },
            onChangeEnd: (value) async {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setInt(AppConstants.keyCrossfadeDuration, value.round());
            },
          ),
          _buildTransitionPicker(),
          _buildLevelPicker(),
          _buildSwitchTile(
            title: 'Gapless Playback',
            subtitle: 'Seamless transitions between songs',
            value: _gaplessPlayback,
            onChanged: (value) {
              setState(() => _gaplessPlayback = value);
            },
          ),

          if (audioInitError != null)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.error.withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Background playback service failed to start, so there is no '
                'notification / lock-screen player:\n$audioInitError',
                style: AppTextStyles.bodySmall.copyWith(color: AppColors.error),
              ),
            ),

          // Not in LocalWave Player: Google Play restricts the battery-optimization request.
          if (false)
          FutureBuilder<bool>(
            future: Permission.ignoreBatteryOptimizations.isGranted,
            builder: (context, snap) {
              if (snap.data ?? true) return const SizedBox.shrink();
              return _buildActionTile(
                title: 'Keep playing in the background',
                subtitle: 'Stop battery saver from closing LocalWave while music plays',
                icon: Icons.battery_charging_full_rounded,
                onTap: () async {
                  await Permission.ignoreBatteryOptimizations.request();
                  if (mounted) setState(() {});
                },
              );
            },
          ),

          _buildActionTile(
            title: 'Equalizer',
            subtitle: 'Bands, presets and your phone\'s sound effects (Dolby Atmos / DTS)',
            icon: Icons.equalizer_rounded,
            onTap: () => showEqualizerSheet(context),
          ),
        ];

  List<Widget> _appearanceItems() => [
          _buildAccentColorPicker(),
          _buildPlayerThemePicker(),
          _buildActionTile(
            title: 'Player style',
            subtitle: '${ref.watch(playerStyleProvider).label} · vinyl, spectrum, bars, pulseâ€¦',
            icon: ref.watch(playerStyleProvider).icon,
            onTap: () => showPlayerStylePicker(context, ref),
          ),

        ];

  List<Widget> _featureItems() {
    final on = ref.watch(appFeaturesProvider);
    final n = ref.read(appFeaturesProvider.notifier);
    final out = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
        child: Text(
          'Switch off what you don\'t use. Nothing is deleted: turn it back on any time.',
          style: AppTextStyles.bodySmallSecondary,
        ),
      ),
    ];
    String? group;
    for (final f in Feature.values) {
      if (f.group == 'Song menu') continue; // has its own section
      if (removedFeatures.contains(f)) continue; // not in this edition
      if (f.group != group) {
        group = f.group;
        out.add(Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
          child: Text(group.toUpperCase(),
              style: AppTextStyles.bodySmallSecondary.copyWith(
                  color: AppColors.accent, fontWeight: FontWeight.w700, letterSpacing: 1)),
        ));
      }
      if (Premium.locked(f)) {
        out.add(_lockedTile(f));
        continue;
      }
      out.add(SwitchListTile(
        secondary: Icon(f.icon, color: (on[f] ?? true) ? AppColors.accent : AppColors.textTertiary),
        title: Text(f.title, style: AppTextStyles.bodyLarge),
        subtitle: f.subtitle == null ? null : Text(f.subtitle!, style: AppTextStyles.bodySmallSecondary),
        value: on[f] ?? true,
        activeThumbColor: AppColors.accent,
        onChanged: AppFeatures.hiddenBySimple(f) ? null : (v) => n.set(f, v),
      ));
    }
    out.add(Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 4),
      child: Text('MORE SWITCHES',
          style: AppTextStyles.bodySmallSecondary
              .copyWith(color: AppColors.accent, fontWeight: FontWeight.w700, letterSpacing: 1)),
    ));
    for (final sec in [
      SettingsSection.songMenu,
      SettingsSection.playback,
      SettingsSection.lyrics,
      SettingsSection.player,
      SettingsSection.library,
    ]) {
      out.add(ListTile(
        leading: Icon(sec.icon, color: sec.color),
        title: Text(sec.label, style: AppTextStyles.bodyLarge),
        subtitle: Text(sec.description, style: AppTextStyles.bodySmallSecondary),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SettingsScreen(section: sec))),
      ));
    }
    out.add(const SizedBox(height: 40));
    return out;
  }

  List<Widget> _songMenuItems() {
    final on = ref.watch(appFeaturesProvider);
    final n = ref.read(appFeaturesProvider.notifier);
    final items = [for (final f in Feature.values) if (f.group == 'Song menu' && !removedFeatures.contains(f)) f];
    final allOn = items.every((f) => on[f] ?? true);
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
        child: Text(
          'Options shown when you tap ⋮ on the playing song. Switched-off options are only hidden: '
          'turn them back on any time.',
          style: AppTextStyles.bodySmallSecondary,
        ),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: () {
            for (final f in items) {
              n.set(f, !allOn);
            }
          },
          child: Text(allOn ? 'Hide all' : 'Show all'),
        ),
      ),
      for (final f in items)
        if (Premium.locked(f)) _lockedTile(f) else SwitchListTile(
          secondary: Icon(f.icon, color: (on[f] ?? true) ? AppColors.accent : AppColors.textTertiary),
          title: Text(f.title, style: AppTextStyles.bodyLarge),
          subtitle: f.subtitle == null ? null : Text(f.subtitle!, style: AppTextStyles.bodySmallSecondary),
          value: on[f] ?? true,
          activeThumbColor: AppColors.accent,
          onChanged: AppFeatures.hiddenBySimple(f) ? null : (v) => n.set(f, v),
        ),
      const SizedBox(height: 40),
    ];
  }

  /// A Premium feature you don't have: the crown; tap for Premium.
  Widget _lockedTile(Feature f) => ListTile(
        leading: Icon(f.icon, color: AppColors.textTertiary),
        title: Text(f.title, style: AppTextStyles.bodyLarge),
        subtitle: f.subtitle == null ? null : Text(f.subtitle!, style: AppTextStyles.bodySmallSecondary),
        trailing: premiumCrown,
        onTap: () => openPremium(context),
      );

  List<Widget> _libraryItems() => [
          ValueListenableBuilder<bool>(
            valueListenable: alphabetDial,
            builder: (context, dial, _) => _buildSwitchTile(
              title: 'A–Z bar as a dial',
              subtitle: dial
                  ? 'Hold the letters bar: letters turn on a dial like an old phone'
                  : 'Straight letters bar',
              value: dial,
              onChanged: setAlphabetDial,
            ),
          ),
          if (ref.watch(featureProvider(Feature.healthCheck)))
            _buildActionTile(
              title: 'Check my music files',
              subtitle: 'Duplicates, low quality, distortion, silences, cut-off endings',
              icon: Icons.health_and_safety_rounded,
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => const HealthCheckScreen())),
            ),
          _buildActionTile(
            title: 'Rescan Music',
            subtitle: 'Scan device for new music files',
            icon: Icons.refresh_rounded,
            onTap: () async {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Scanning for music...')),
              );
              final repo = ref.read(mediaRepositoryProvider);
              await repo.refreshMediaLibrary();
              ref.invalidate(allSongsProvider);
              ref.invalidate(recentlyPlayedProvider);
              ref.invalidate(allAlbumsProvider);
              ref.invalidate(allArtistsProvider);
              if (mounted) {
                ScaffoldMessenger.of(context).hideCurrentSnackBar();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Music library updated')),
                );
              }
            },
          ),
          FutureBuilder<List<String>>(
            future: ExcludedFolders.load(),
            builder: (context, snap) {
              final n = snap.data?.length ?? 0;
              return _buildActionTile(
                title: 'Excluded folders',
                subtitle: n == 0 ? 'Hide folders from your library (e.g. WhatsApp audio)' : '$n folder${n == 1 ? '' : 's'} hidden · tap to edit',
                icon: Icons.folder_off_rounded,
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ExcludedFoldersScreen()));
                  if (mounted) setState(() {});
                },
              );
            },
          ),
          _buildActionTile(
            title: 'Clear Cache',
            subtitle: 'Free up storage space',
            icon: Icons.cleaning_services_rounded,
            onTap: () {
              _showClearCacheDialog();
            },
          ),

          ...(() {
            final s = ref.watch(lyricsSettingsProvider);
            final n = ref.read(lyricsSettingsProvider.notifier);
            return <Widget>[
      _buildSwitchTile(
        title: 'Data saver',
        subtitle: 'Only use the internet for songs you open (lyrics, videos, artist photos). '
            'In the background LocalWave only uses what is already saved on your phone.',
        value: s.dataSaver,
        onChanged: (v) => n.update(s.copyWith(dataSaver: v)),
      ),
      // Android 11+ asks per file: no "All files access" switch in LocalWave Player.
      if (false)
      FutureBuilder<bool>(
        future: LyricsService.instance.hasFileWriteAccess(),
        builder: (context, snap) {
          final granted = snap.data ?? false;
          return _buildActionTile(
            title: granted ? 'Music file access: allowed' : 'Allow editing music files',
            subtitle: granted
                ? 'Lyrics are written into your songs\' metadata'
                : 'Required to save lyrics inside the song files ("All files access")',
            icon: granted ? Icons.check_circle_rounded : Icons.lock_open_rounded,
            onTap: () async {
              await LyricsService.instance.requestFileWriteAccess();
              if (mounted) setState(() {});
            },
          );
        },
      ),
            ];
          })(),
        ];

  List<Widget> _aboutItems() => [
          _buildInfoTile(
            title: 'Version',
            value: AppConstants.appVersion,
          ),
          _buildInfoTile(
            title: 'Developed by',
            value: 'ASIZ',
          ),
          _buildActionTile(
            title: 'Copyright & legal notice',
            subtitle: 'Â© ASIZ. All rights reserved.',
            icon: Icons.gavel_rounded,
            onTap: _showLegalNotice,
          ),
          _buildActionTile(
            title: 'Open Source Licenses',
            subtitle: 'View licenses for packages used',
            icon: Icons.code_rounded,
            onTap: () => showLicensePage(
              context: context,
              applicationName: AppConstants.appName,
              applicationVersion: AppConstants.appVersion,
              applicationLegalese: AppConstants.legalNotice,
            ),
          ),
          _buildActionTile(
            title: 'Privacy Policy',
            subtitle: 'We only access local files on your device',
            icon: Icons.shield_rounded,
            onTap: () => showDialog<void>(
              context: context,
              builder: (d) => AlertDialog(
                backgroundColor: AppColors.card,
                title: const Text('Privacy'),
                content: const Text(
                    'LocalWave plays the music files on your phone. Nothing is uploaded and there is no account. '
                    'It only goes online to look up lyrics, artist photos and music videos for your songs.'),
                actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))],
              ),
            ),
          ),
        ];

  List<Widget> _lyricsItems() {
    final s = ref.watch(lyricsSettingsProvider);
    final n = ref.read(lyricsSettingsProvider.notifier);
    return [
      _buildSwitchTile(
        title: 'Find lyrics automatically',
        subtitle: 'Search lrclib.net when a song has no lyrics (needs internet)',
        value: s.autoFetch,
        onChanged: (v) => n.update(s.copyWith(autoFetch: v)),
      ),
      _buildSwitchTile(
        title: 'Save found lyrics into song file',
        subtitle: 'Kept in the music file, so they survive reinstalling the app',
        value: s.autoSaveToFile,
        onChanged: (v) => n.update(s.copyWith(autoSaveToFile: v)),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Lyrics screen skip buttons', style: AppTextStyles.bodyLarge),
            Text('How far the âª / â© buttons jump', style: AppTextStyles.bodySmallSecondary),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final sec in const [5, 10, 15, 30])
                  ChoiceChip(
                    label: Text('${sec}s'),
                    selected: s.seekSeconds == sec,
                    onSelected: (_) => n.update(s.copyWith(seekSeconds: sec)),
                  ),
              ],
            ),
          ],
        ),
      ),
      _buildSwitchTile(
        title: 'Animated lyrics',
        subtitle: 'Each verse and chorus gets a scene that follows what it is about (love, '
            'heartbreak, party, night…), in the cover\'s colors. Hold the lyrics to pick a scene. '
            'Off: the classic scrolling lyrics.',
        value: s.animatedLyrics,
        onChanged: (v) => n.update(s.copyWith(animatedLyrics: v)),
      ),
      if (s.animatedLyrics)
        ValueListenableBuilder<bool>(
          valueListenable: calmLyricEffects,
          builder: (context, calm, _) => _buildSwitchTile(
            title: 'Calm effects',
            subtitle: 'No camera movement or beat pulse, slower fades',
            value: calm,
            onChanged: setCalmLyricEffects,
          ),
        ),
      _buildSwitchTile(
        title: 'Auto-sync lyrics',
        subtitle: 'Times plain lyrics by listening to the song on your phone, so they match '
            'your exact version. Downloads a ~140 MB engine once; takes a minute or two per song.',
        value: s.autoSync,
        onChanged: (v) => n.update(s.copyWith(autoSync: v)),
      ),
      _buildSwitchTile(
        title: 'Keep screen on in lyrics',
        subtitle: 'Screen won\'t turn off while the lyrics screen is open',
        value: s.keepScreenOn,
        onChanged: (v) => n.update(s.copyWith(keepScreenOn: v)),
      ),
    ];
  }

  List<Widget> _playerItems() {
    final s = ref.watch(lyricsSettingsProvider);
    final n = ref.read(lyricsSettingsProvider.notifier);
    return [
      _buildSwitchTile(
        title: 'Lyrics in notification & lock screen',
        subtitle: 'Shows the current line in place of the artist name',
        value: s.notificationLyrics,
        onChanged: (v) => n.update(s.copyWith(notificationLyrics: v)),
      ),
      if (Platform.isAndroid)
      _buildSwitchTile(
        title: 'Floating player (side bar)',
        subtitle: 'A slim bar on the side of the screen while music plays. Tap: it expands into a '
            'spinning record with the song and artist; tap again to collapse. Long-press opens '
            'LocalWave. Drag to move, drop on âœ• to hide.',
        value: s.floatingBubble,
        onChanged: (v) async {
          await n.update(s.copyWith(floatingBubble: v));
          if (v && !await Permission.systemAlertWindow.isGranted) {
            await Permission.systemAlertWindow.request();
            if (mounted) setState(() {});
          }
        },
      ),
      if (Platform.isAndroid)
      _buildSwitchTile(
        title: 'Full-screen player on lock screen',
        subtitle: 'When you lock the phone while music plays, show the song and synced lyrics full screen',
        value: s.lockScreenPlayer,
        onChanged: (v) async {
          await n.update(s.copyWith(lockScreenPlayer: v));
          if (v && !await Permission.systemAlertWindow.isGranted) {
            await Permission.systemAlertWindow.request();
            if (mounted) setState(() {});
          }
        },
      ),
      if (Platform.isAndroid && (s.lockScreenPlayer || s.floatingBubble))
        FutureBuilder<bool>(
          future: Permission.systemAlertWindow.isGranted,
          builder: (context, snap) {
            final granted = snap.data ?? true;
            if (granted) return const SizedBox.shrink();
            return _buildActionTile(
              title: 'Allow "Display over other apps"',
              subtitle: 'Needed for the vinyl bubble and for the lock-screen player to appear over other apps',
              icon: Icons.layers_rounded,
              onTap: () async {
                await Permission.systemAlertWindow.request();
                if (mounted) setState(() {});
              },
            );
          },
        ),
    ];
  }

  Widget _buildPlayerThemePicker() {
    final current = ref.watch(playerThemeProvider);
    Widget swatch(PlayerTheme t) {
      final Decoration d = switch (t) {
        PlayerTheme.coverColor => const BoxDecoration(
            gradient: LinearGradient(colors: [Color(0xFF8E3B5C), Color(0xFF2B1220)])),
        PlayerTheme.blurredCover => const BoxDecoration(
            gradient: RadialGradient(colors: [Color(0xFF6A7BA2), Color(0xFF1B1F2B)])),
        PlayerTheme.gradient => const BoxDecoration(
            gradient: LinearGradient(colors: [Color(0xFF2E7D6B), Color(0xFF3A1F5D)])),
        PlayerTheme.dark => const BoxDecoration(color: AppColors.background),
        PlayerTheme.amoled => const BoxDecoration(color: Colors.black),
      };
      return Container(
        width: 44,
        height: 64,
        decoration: (d as BoxDecoration).copyWith(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: t == current ? AppColors.accent : AppColors.border,
            width: t == current ? 2 : 1,
          ),
        ),
        child: const Icon(Icons.music_note_rounded, color: Colors.white54, size: 18),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Player theme', style: AppTextStyles.bodyLarge),
          const SizedBox(height: 2),
          Text('Background of Now Playing, lyrics and the lock-screen player',
              style: AppTextStyles.bodySmallSecondary),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final t in PlayerTheme.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: GestureDetector(
                      onTap: () => ref.read(playerThemeProvider.notifier).set(t),
                      child: Column(
                        children: [
                          swatch(t),
                          const SizedBox(height: 6),
                          SizedBox(
                            width: 64,
                            child: Text(
                              t.label,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              style: AppTextStyles.labelSmall.copyWith(
                                color: t == current ? AppColors.accent : AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(current.description, style: AppTextStyles.bodySmallSecondary),
        ],
      ),
    );
  }

  void _showLegalNotice() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Copyright & legal notice'),
        content: SingleChildScrollView(
          child: Text(AppConstants.legalNotice, style: AppTextStyles.bodyMedium),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  /// Same volume for every song: Off / Match songs / Match per album, and
  /// the target level.
  Widget _buildLevelPicker() {
    final l = LoudnessService.instance;
    return ListTile(
      leading: const Icon(Icons.equalizer_rounded, color: AppColors.accent),
      title: Text('Same volume for every song', style: AppTextStyles.bodyLarge),
      subtitle: Text(
        '${l.mode.label}${l.mode == LevelMode.off ? '' : ' · ${l.target.round()} LUFS'} · ${l.measured} songs measured',
        style: AppTextStyles.bodySmallSecondary,
      ),
      onTap: () async {
        await showModalBottomSheet<void>(
          context: context,
          backgroundColor: AppColors.card,
          builder: (c) => StatefulBuilder(
            builder: (c, set) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final m in LevelMode.values)
                  RadioListTile<LevelMode>(
                    value: m,
                    groupValue: l.mode,
                    title: Text(m.label),
                    subtitle: Text(m.description),
                    onChanged: (v) async {
                      await l.setMode(v!);
                      set(() {});
                    },
                  ),
                SwitchListTile(
                  value: l.target <= -18,
                  title: const Text('Quieter target (-18 LUFS)'),
                  subtitle: const Text('Very quiet songs can reach it without distortion'),
                  onChanged: (v) async {
                    await l.setMode(l.mode, newTarget: v ? -18 : -14);
                    set(() {});
                  },
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text('Applies from the next song. The files are never changed.',
                      style: TextStyle(color: AppColors.textTertiary, fontSize: 12)),
                ),
              ]),
            ),
          ),
        );
        if (mounted) setState(() {});
      },
    );
  }

  Widget _buildTransitionPicker() {
    final audio = ref.read(audioServiceProvider);
    final current = audio.transitionStyle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Transition between songs', style: AppTextStyles.bodyLarge),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in TransitionStyle.values)
                ChoiceChip(
                  label: Text(s.label),
                  selected: s == current,
                  onSelected: (_) async {
                    setState(() => audio.transitionStyle = s);
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString('transition_style', s.name);
                  },
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(current.description, style: AppTextStyles.bodySmallSecondary),
          if (current == TransitionStyle.crossfade || current == TransitionStyle.djMix)
            Text('Uses the Crossfade length above (DJ mix: at least 8 s).',
                style: AppTextStyles.bodySmallSecondary),
          if (current == TransitionStyle.riser || current == TransitionStyle.chop ||
              current == TransitionStyle.surprise)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: audio.transitionSounds,
              title: Text('Transition sounds', style: AppTextStyles.bodyMedium),
              subtitle: Text('Quiet whoosh and hit between songs', style: AppTextStyles.bodySmallSecondary),
              onChanged: (v) async {
                setState(() => audio.transitionSounds = v);
                final prefs = await SharedPreferences.getInstance();
                await prefs.setBool('transition_sounds', v);
              },
            ),
        ],
      ),
    );
  }


  Widget _buildSwitchTile({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      title: Text(title, style: AppTextStyles.bodyLarge),
      subtitle: subtitle != null
          ? Text(subtitle, style: AppTextStyles.bodySmallSecondary)
          : null,
      value: value,
      onChanged: onChanged,
      activeColor: AppColors.accent,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    );
  }

  Widget _buildSliderTile({
    required String title,
    String? subtitle,
    required double value,
    required double min,
    required double max,
    int? divisions,
    required ValueChanged<double> onChanged,
    ValueChanged<double>? onChangeEnd,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(title, style: AppTextStyles.bodyLarge),
            subtitle: subtitle != null
                ? Text(subtitle, style: AppTextStyles.bodySmallSecondary)
                : null,
          ),
          Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ],
      ),
    );
  }

  Widget _buildActionTile({
    required String title,
    String? subtitle,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      leading: Icon(icon, color: AppColors.textSecondary, size: 22),
      title: Text(title, style: AppTextStyles.bodyLarge),
      subtitle: subtitle != null
          ? Text(subtitle, style: AppTextStyles.bodySmallSecondary)
          : null,
      trailing: const Icon(
        Icons.chevron_right_rounded,
        color: AppColors.textTertiary,
        size: 20,
      ),
      onTap: onTap,
    );
  }

  Widget _buildInfoTile({
    required String title,
    required String value,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      title: Text(title, style: AppTextStyles.bodyLarge),
      trailing: Text(value, style: AppTextStyles.bodyMediumSecondary),
    );
  }

  Widget _buildAccentColorPicker() {
    final colors = [
      ('Green', AppColors.accent),
      ('Purple', const Color(0xFF7C3AED)),
      ('Blue', const Color(0xFF2FA8FF)),
      ('Coral', const Color(0xFFFF6B6B)),
      ('Orange', const Color(0xFFFF9800)),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        children: colors.map((entry) {
          final (name, color) = entry;
          return GestureDetector(
            onTap: () {
              // TODO: Update accent color globally
            },
            child: Column(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withOpacity(0.3),
                      width: 2,
                    ),
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(height: 4),
                Text(name, style: AppTextStyles.labelSmall),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  void _showClearCacheDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear Cache'),
        content: const Text(
          'This will clear cached album art and temporary files. Your music and playlists will not be affected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Cache cleared')),
              );
            },
            child: const Text(
              'Clear',
              style: TextStyle(color: AppColors.accent),
            ),
          ),
        ],
      ),
    );
  }
}
