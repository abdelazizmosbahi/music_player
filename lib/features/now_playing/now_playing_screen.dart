import '../stems/stems.dart';
import '../../services/web_lyrics_sources.dart';
import '../collection/era_organizer.dart';
import '../instrumental/instrumental.dart';
import '../lyrics/part_blocks.dart';
import '../liner_notes/liner_notes.dart';
import '../era/era_mode.dart';
import '../versions/versions.dart';
import '../transitions/pair_transitions.dart';
import '../anniversary/release_days.dart';
import '../vault/vault.dart';
import '../car/car_mode.dart';
import '../night/night_mode.dart';
import '../moments/moments.dart';
import '../capsules/memory_capsules.dart';
import 'tracklist_bar.dart';
import '../../services/convert_service.dart';
import 'swipe_cover.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import '../../services/playback_log.dart';
import '../../shared_widgets/marquee_text.dart';
import '../../services/app_features.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:file_picker/file_picker.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/duration_formatter.dart';
import '../../shared_widgets/album_art_display.dart';
import '../../data/models/lyric_line.dart';
import '../../data/models/lyrics_data.dart';
import '../../services/lyrics_service.dart';
import '../lyrics/lyrics_editor_screen.dart';
import '../../providers/media_provider.dart';
import '../../services/audio_handler.dart';
import '../../services/lyrics_sync_service.dart';
import '../../data/models/song.dart';
import '../lyrics/lyrics_screen.dart';
import '../queue/queue_screen.dart';
import '../player_theme/player_theme.dart';
import '../../services/music_video_service.dart';
import 'music_video.dart';
import '../lyrics/lyric_text.dart';
import 'player_styles.dart';
import '../../shared_widgets/version_badge.dart';
import 'song_story_overlay.dart';
import 'up_next_card.dart';
import '../sleep_timer/sleep_timer_screen.dart';
import '../ringtone/ringtone_cutter_screen.dart';
import '../equalizer/equalizer_sheet.dart';
import '../../shared_widgets/song_details_sheet.dart';
import '../../shared_widgets/song_file_section.dart';
import '../../services/song_file_actions.dart';
import '../../services/song_info_backup.dart';
import 'fix_song_info_sheet.dart';
import '../../data/models/artist_credits.dart';

// ─── Album Art + Lyrics Line (self-contained, no parent rebuild) ───

class _AlbumArtWithLyrics extends ConsumerStatefulWidget {
  final Song song;
  final double artSize;
  const _AlbumArtWithLyrics({required this.song, required this.artSize});

  @override
  ConsumerState<_AlbumArtWithLyrics> createState() => _AlbumArtWithLyricsState();
}

class _AlbumArtWithLyricsState extends ConsumerState<_AlbumArtWithLyrics> {
  final LyricsSyncService _lyricsSync = LyricsSyncService();

  @override
  void dispose() {
    _lyricsSync.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lyricsOn = ref.watch(featureProvider(Feature.lyrics));
    final videosOn = ref.watch(featureProvider(Feature.musicVideos));
    final lyricsAsync = lyricsOn ? ref.watch(currentSongLyricsProvider) : const AsyncValue<LyricsData>.data(LyricsData.empty);
    final videoId = videosOn ? ref.watch(musicVideoIdProvider(widget.song)).valueOrNull : null;
    final showVideo = videoId != null && (ref.watch(musicVideoChoiceProvider(widget.song.id)) ?? false);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Expanded(
          child: Center(
            child: showVideo
                // Official YouTube player in place of the cover (nothing on top).
                ? MusicVideoPlayer(
                    key: ValueKey('mv_${widget.song.id}'),
                    song: widget.song,
                    videoId: videoId,
                    width: MediaQuery.of(context).size.width - 32,
                  )
                : () {
                    final cover = FittedBox(
                    // Shrinks the cover if the chip + lyric line leave less room.
                    fit: BoxFit.scaleDown,
                    child: KeyedSubtree(
              key: ValueKey('art_${widget.song.id}'),
              child: Stack(
                children: [
                  Hero(
                    tag: 'album_art_${widget.song.id}',
                    child: PlayerArtwork(song: widget.song, size: widget.artSize),
                  ),
                  if (ref.watch(playerStyleProvider) == PlayerStyle.cover &&
                      ref.watch(featureProvider(Feature.songStories)))
                    Positioned.fill(
                      child: SongStoryOverlay(song: widget.song),
                    ),
                  if (ref.watch(featureProvider(Feature.upNextCard)))
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      child: UpNextCard(song: widget.song),
                    ),
                  if (ref.watch(featureProvider(Feature.linerNotes)))
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      child: LinerNoteCard(song: widget.song),
                    ),
                ],
              ),
            ),
                    );
                    return ref.watch(featureProvider(Feature.swipePlayer))
                        ? SwipeCover(song: widget.song, size: widget.artSize, current: cover)
                        : cover;
                  }(),
          ),
        ),
        // Fixed-height slots: the cover keeps the same size whether or not
        // a song has a video or lyrics (it's sized by the screen only).
        SizedBox(
          height: videosOn ? 36 : 4,
          child: videosOn ? Center(child: MusicVideoChip(song: widget.song)) : null,
        ),
        SizedBox(
          height: _CurrentLyricLine.slotHeight,
          child: !lyricsOn
              ? null
              : lyricsAsync.when(
                  data: (data) => data.isEmpty
                      ? const SizedBox.shrink()
                      : _CurrentLyricLine(
                          lyrics: data.synced ? data.lines : const [],
                          lyricsSync: _lyricsSync,
                        ),
                  loading: () => const SizedBox.shrink(),
                  error: (_, __) => const SizedBox.shrink(),
                ),
        ),
      ],
    );
  }
}

// ─── Current Lyric Line (listens to position internally) ──────────

class _CurrentLyricLine extends ConsumerStatefulWidget {
  static const double slotHeight = 72;
  final List<LyricLine> lyrics;
  final LyricsSyncService lyricsSync;
  const _CurrentLyricLine({
    required this.lyrics,
    required this.lyricsSync,
  });

  @override
  ConsumerState<_CurrentLyricLine> createState() => _CurrentLyricLineState();
}

class _CurrentLyricLineState extends ConsumerState<_CurrentLyricLine> {
  @override
  void initState() {
    super.initState();
    widget.lyricsSync.setLyrics(widget.lyrics);
  }

  @override
  void didUpdateWidget(covariant _CurrentLyricLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lyrics != widget.lyrics) {
      widget.lyricsSync.setLyrics(widget.lyrics);
    }
  }

  @override
  Widget build(BuildContext context) {
    final positionAsync = ref.watch(playerPositionProvider);
    final position = positionAsync.valueOrNull ?? Duration.zero;
    widget.lyricsSync.updatePosition(position);
    final idx = widget.lyricsSync.currentLineIndex;

    final text = (idx >= 0 && idx < widget.lyrics.length)
        ? widget.lyrics[idx].text
        : '';

    return GestureDetector(
      onTap: () {
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => const LyricsScreen(),
        ));
      },
      child: Container(
        height: _CurrentLyricLine.slotHeight,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        alignment: Alignment.center,
        // Long lines wrap to two, then get smaller instead of growing the
        // slot (also with large system font sizes).
        child: LayoutBuilder(builder: (context, box) => FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(width: box.maxWidth, child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: DefaultTextStyle(
            key: ValueKey(text),
            style: text.isNotEmpty
                ? eraLyricStyle(ref.watch(currentSongProvider).valueOrNull, AppTextStyles.headingSmall).copyWith(
                    color: AppColors.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  )
                : AppTextStyles.bodyMedium.copyWith(
                    color: AppColors.textTertiary.withValues(alpha: 0.6),
                    fontStyle: FontStyle.italic,
                  ),
            child: LyricText(
              text.isNotEmpty ? text : 'Tap for lyrics',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              align: TextAlign.center,
            ),
          ),
        )))),
      ),
    );
  }
}

// ─── Main Now Playing Screen ─────────────────────────────────────

class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key});

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  bool _isDragging = false;
  double _dragValue = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerFix(ref.read(currentSongProvider).valueOrNull));
  }

  /// Raw downloads (no artist/album, video-style title): offer to fix them.
  void _offerFix(Song? song) {
    if (song == null || !mounted) return;
    // Switching to another version of the same song: not a new download.
    final swap = ref.read(audioServiceProvider).handler.lastSwap;
    if (swap != null && DateTime.now().difference(swap).inSeconds < 4) return;
    Future.delayed(const Duration(milliseconds: 900), () {
      final now = ref.read(currentSongProvider).valueOrNull;
      // Only if it's still the song on screen and nothing else is open on top.
      if (!mounted || now?.id != song.id || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      maybeOfferSongFix(context, ref, now!);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(currentSongProvider, (prev, next) {
      final s = next.valueOrNull;
      if (s != null && s.id != prev?.valueOrNull?.id) _offerFix(s);
    });
    final currentSong = ref.watch(currentSongProvider).valueOrNull;
    final isPlayingAsync = ref.watch(isPlayingProvider);
    final isPlaying = isPlayingAsync.valueOrNull ?? false;
    final positionAsync = ref.watch(playerPositionProvider);
    final durationAsync = ref.watch(playerDurationProvider);
    final audioService = ref.read(audioServiceProvider);

    final song = currentSong ?? Song(
      id: '0', title: 'No Song Selected', artist: 'Unknown Artist',
      album: '', filePath: '', duration: const Duration(minutes: 3, seconds: 30),
      dateAdded: DateTime.now(),
    );

    final position = positionAsync.valueOrNull ?? Duration.zero;
    final duration = durationAsync.valueOrNull ?? song.duration;

    final sliderPosition = _isDragging
        ? Duration(milliseconds: (_dragValue * duration.inMilliseconds).toInt())
        : position;

    final progress = duration.inMilliseconds > 0
        ? (sliderPosition.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    final double artSize = MediaQuery.of(context).size.width * 0.78;

    return Scaffold(
      backgroundColor: Colors.black,
      // Night mode: pure black instead of the cover colors.
      body: ValueListenableBuilder<bool>(
        valueListenable: NightMode.on,
        builder: (_, night, child) =>
            night ? ColoredBox(color: Colors.black, child: child) : PlayerBackground(song: currentSong, child: child!),
        child: SafeArea(
          child: Column(
            children: [
              _buildTopBar(context, song),
              const SizedBox(height: 8),
              // Album art + live lyrics line — self-contained, won't flash
              Expanded(
                flex: 5,
                child: _AlbumArtWithLyrics(song: song, artSize: artSize),
              ),
              Expanded(flex: 2, child: _buildSongInfo(song)),
              VersionSwitcher(song: song),
              _buildProgressBar(sliderPosition, duration, progress, audioService),
              Expanded(flex: 2, child: _buildControls(isPlaying, audioService)),
              _buildBottomActions(),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, Song song) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
          ),
          Flexible(
            child: Column(
              children: [
                Text('PLAYING FROM', style: AppTextStyles.labelSmall.copyWith(
                  color: AppColors.textTertiary, letterSpacing: 1.2,
                )),
                const SizedBox(height: 2),
                Text(
                  song.album.isNotEmpty ? song.album : 'Local Library',
                  style: AppTextStyles.labelLarge,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: [
            // Debug builds: note a playback glitch with what was going on.
            if (kDebugMode)
              IconButton(
                tooltip: 'Mark glitch',
                onPressed: () async {
                  final pos = ref.read(audioServiceProvider).handler.playbackState.value.updatePosition;
                  final f = await PlaybackLog.markGlitch(song.title, pos);
                  if (mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(f == null ? 'Could not save' : 'Glitch saved in $f')));
                  }
                },
                icon: const Icon(Icons.bug_report_outlined, size: 22),
              ),
            IconButton(
              onPressed: () => _showMoreOptions(song),
              icon: const Icon(Icons.more_vert_rounded, size: 24),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _buildSongInfo(Song song) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Long titles slide slowly instead of being cut with '…'.
                Row(
                  children: [
                    Flexible(
                      child: ListenableBuilder(
                        listenable: Listenable.merge([EraMode.overrides, EraFonts.picked]),
                        builder: (_, __) {
                          final era = EraMode.of(song);
                          return MarqueeText(era?.text(song.title) ?? song.title,
                              key: ValueKey('t_${song.id}_${era?.key}_${era == null ? '' : EraFonts.of(era)}'),
                              style: era?.style(AppTextStyles.nowPlayingTitle) ?? AppTextStyles.nowPlayingTitle);
                        },
                      ),
                    ),
                    if (song.version.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      VersionBadge(song.version, fontSize: 11),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Builder(builder: (_) {
                  final c = ArtistCredits.of(song);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MarqueeText(c.main, key: ValueKey('a_${song.id}'), style: AppTextStyles.nowPlayingArtist),
                      if (c.hasFeatures)
                        MarqueeText(
                          'feat. ${c.featured.join(', ')}',
                          key: ValueKey('f_${song.id}'),
                          style: AppTextStyles.nowPlayingArtist.copyWith(
                            color: AppColors.accent.withValues(alpha: 0.9),
                            fontStyle: FontStyle.italic,
                            fontSize: (AppTextStyles.nowPlayingArtist.fontSize ?? 16) * 0.85,
                          ),
                        ),
                    ],
                  );
                }),
                InstrumentalSwitch(song: song),
                StemsButton(song: song),
              ],
            ),
          ),
          _FavoriteButton(songId: song.id),
        ],
      ),
    ).animate().fadeIn(delay: 200.ms, duration: 350.ms).slideY(begin: 0.05, end: 0);
  }

  Widget _buildProgressBar(Duration position, Duration duration, double progress, audioService) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 0),
      // Mix / set files: one colored block per tracklist entry.
      child: TracklistBar(
        songId: ref.watch(currentSongProvider).valueOrNull?.id,
        position: position,
        duration: duration,
        onSeek: (d) => audioService.seek(d),
        fallback: Column(
        children: [
          DiffMarks(song: ref.watch(currentSongProvider).valueOrNull, duration: duration),
          if (ref.watch(featureProvider(Feature.songParts)))
            PartBlocks(song: ref.watch(currentSongProvider).valueOrNull, duration: duration),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: AppColors.textPrimary,
              inactiveTrackColor: AppColors.textTertiary.withOpacity(0.2),
              thumbColor: AppColors.textPrimary,
              overlayColor: AppColors.accent.withOpacity(0.15),
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: GestureDetector(
              // Long-press: mark this moment (Your moments).
              onLongPress: () {
                final s = ref.read(currentSongProvider).valueOrNull;
                if (s != null) markMomentNow(context, s, position);
              },
              child: Stack(alignment: Alignment.center, children: [
                Positioned.fill(
                  child: MomentsGlow(song: ref.watch(currentSongProvider).valueOrNull, duration: duration),
                ),
                Slider(
              value: progress.clamp(0.0, 1.0),
              onChanged: (value) {
                setState(() { _isDragging = true; _dragValue = value; });
              },
              onChangeStart: (_) => setState(() => _isDragging = true),
              onChangeEnd: (value) {
                setState(() => _isDragging = false);
                final pos = Duration(milliseconds: (value * duration.inMilliseconds).toInt());
                audioService.seek(pos);
              },
            ),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(DurationFormatter.format(position), style: AppTextStyles.bodySmallSecondary),
                Text(DurationFormatter.format(duration), style: AppTextStyles.bodySmallSecondary),
              ],
            ),
          ),
        ],
      ),
      ),
    ).animate().fadeIn(delay: 300.ms, duration: 300.ms);
  }

  Widget _buildControls(bool isPlaying, audioService) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _ControlButton(
            icon: Icons.shuffle_rounded,
            isActive: ref.watch(shuffleEnabledProvider).valueOrNull ?? false,
            size: 22,
            onTap: () => audioService.toggleShuffle(),
          ),
          _ControlButton(
            icon: Icons.skip_previous_rounded,
            size: 32,
            onTap: () => audioService.skipToPrevious(),
          ),
          _MainPlayButton(
            isPlaying: isPlaying,
            onTap: () => audioService.togglePlayPause(),
          ),
          _ControlButton(
            icon: Icons.skip_next_rounded,
            size: 32,
            onTap: () => audioService.skipToNext(),
          ),
          _ControlButton(
            icon: _repeatIcon(ref.watch(repeatModeProvider).valueOrNull ?? TrackRepeatMode.off),
            isActive: (ref.watch(repeatModeProvider).valueOrNull ?? TrackRepeatMode.off) != TrackRepeatMode.off,
            size: 22,
            onTap: () => audioService.cycleRepeat(),
          ),
        ],
      ),
    ).animate().fadeIn(delay: 400.ms, duration: 300.ms);
  }

  IconData _repeatIcon(TrackRepeatMode mode) {
    switch (mode) {
      case TrackRepeatMode.one: return Icons.repeat_one_rounded;
      case TrackRepeatMode.all: return Icons.repeat_rounded;
      case TrackRepeatMode.off: return Icons.repeat_rounded;
    }
  }

  Widget _buildBottomActions() {
    final song = ref.watch(currentSongProvider).valueOrNull;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (ref.watch(featureProvider(Feature.lyrics)))
            _BottomAction(icon: Icons.lyrics_rounded, label: 'Lyrics', onTap: () {
              Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const LyricsScreen()));
            }),
          if (ref.watch(featureProvider(Feature.playerShare)))
            _BottomAction(icon: Icons.share_rounded, label: 'Share', onTap: () {
              if (song != null) _shareSong(song);
            }),
          if (ref.watch(featureProvider(Feature.playerQueue)))
            _BottomAction(icon: Icons.queue_music_rounded, label: 'Queue', onTap: () {
              Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const QueueScreen()));
            }),
          if (ref.watch(featureProvider(Feature.playerEq)))
            _BottomAction(icon: Icons.equalizer_rounded, label: 'EQ', onTap: () {
              _showEqualizer();
            }),
        ],
      ),
    ).animate().fadeIn(delay: 500.ms, duration: 300.ms);
  }

  /// Shares the audio file itself through Android's share sheet.
  Future<void> _shareSong(Song song) async {
    final ok = await const MethodChannel('localwave/native')
        .invokeMethod<bool>('shareSong', {'id': song.id, 'path': song.filePath, 'title': song.title})
        .catchError((_) => false);
    if (ok != true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't share this file")));
    }
  }


  void _showEqualizer() => showEqualizerSheet(context);

  /// The library's copy of a song (has every detail: genre, year, plays…).
  Song _full(Song song) =>
      (ref.read(allSongsProvider).valueOrNull ?? const <Song>[]).where((s) => s.id == song.id).firstOrNull ?? song;

  void _showMoreOptions(Song playing) {
    final song = _full(playing);
    final audioService = ref.read(audioServiceProvider);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (_) => Container(
        decoration: const BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40, height: 4,
                margin: const EdgeInsets.only(top: 12, bottom: 8),
                decoration: BoxDecoration(
                  color: AppColors.textTertiary, borderRadius: BorderRadius.circular(2),
                ),
              ),
              if (AppFeatures.isOn(Feature.menuAddToQueue))
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('Add to Queue'),
                onTap: () {
                  audioService.addToQueue(song);
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Added "${song.title}" to queue')),
                  );
                },
              ),
              if (AppFeatures.isOn(Feature.menuPlayNext))
              ListTile(
                leading: const Icon(Icons.playlist_play_rounded),
                title: const Text('Play Next'),
                onTap: () {
                  audioService.addPlayNext(song);
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('"${song.title}" will play next')),
                  );
                },
              ),
              if (AppFeatures.isOn(Feature.sleepTimerMenu))
              ListTile(
                leading: const Icon(Icons.timer_rounded),
                title: const Text('Sleep Timer'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
                    builder: (_) => const SleepTimerScreen(),
                  ));
                },
              ),
              const Divider(height: 1),
              if (AppFeatures.isOn(Feature.editSongInfo))
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Edit Song Info'),
                onTap: () {
                  Navigator.pop(context);
                  _showEditSongInfo(song);
                },
              ),
              if (AppFeatures.isOn(Feature.fixInfoMenu))
              ListTile(
                leading: const Icon(Icons.auto_fix_high_rounded),
                title: const Text('Fix info from internet'),
                subtitle: const Text('Official title, artist, album, year, genre, cover'),
                onTap: () {
                  Navigator.pop(context);
                  showFixSongInfo(context, ref, song);
                },
              ),
              if (AppFeatures.isOn(Feature.songInfo))
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('Song info & file location'),
                onTap: () {
                  Navigator.pop(context);
                  // Fresh copy from the library (play count, date added…).
                  final full = (ref.read(allSongsProvider).valueOrNull ?? const <Song>[])
                      .where((s) => s.id == song.id)
                      .firstOrNull;
                  showSongDetails(context, full ?? song);
                },
              ),
              if (AppFeatures.isOn(Feature.restoreInfo) && SongInfoBackup.has(song.id))
              ListTile(
                leading: const Icon(Icons.restore_rounded),
                title: const Text('Restore original info'),
                subtitle: const Text('Undo Fix info / edits: title, artist, album, year, genre, cover'),
                onTap: () async {
                  Navigator.pop(context);
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (d) => AlertDialog(
                      backgroundColor: AppColors.card,
                      title: const Text('Restore original info?'),
                      content: Text('"${song.title}" goes back to the info it had before LocalWave changed it.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
                        TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Restore')),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  final where = await restoreOriginalInfo(ref, _full(song));
                  if (!mounted) return;
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text('Original info restored $where')));
                },
              ),
              if (AppFeatures.isOn(Feature.eraOrganizer) && BieberpediaSource.isBieberSong(song))
              Builder(builder: (_) {
                final locked = EraOrganizer.isLocked(song);
                return ListTile(
                  leading: Icon(locked ? Icons.lock_rounded : Icons.lock_open_rounded),
                  title: Text(locked ? 'Unlock file' : 'Lock file'),
                  subtitle: Text(locked ? 'Organize by era never moves it' : 'Keep it where it is when organizing by era'),
                  onTap: () async {
                    Navigator.pop(context);
                    await EraOrganizer.setLocked(song, !locked);
                    if (!mounted) return;
                    ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(
                        content: Text(locked ? '"${song.title}" can be organized again' : '"${song.title}" is locked: it stays where it is')));
                  },
                );
              }),
              if (AppFeatures.isOn(Feature.moveSong))
              ListTile(
                leading: const Icon(Icons.drive_file_move_rounded),
                title: const Text('Move to folder'),
                onTap: () {
                  Navigator.pop(context);
                  moveSongToFolder(this.context, ref, song);
                },
              ),
              if (AppFeatures.isOn(Feature.convert))
              ListTile(
                leading: const Icon(Icons.change_circle_outlined),
                title: const Text('Convert into…'),
                onTap: () {
                  Navigator.pop(context);
                  showConvertSheet(this.context, [song]);
                },
              ),
              if (AppFeatures.isOn(Feature.eraMode))
              ListTile(
                leading: const Icon(Icons.palette_rounded),
                title: const Text('Era look'),
                subtitle: Text(EraMode.of(song)?.name ?? 'None for this album'),
                onTap: () {
                  Navigator.pop(context);
                  showEraPicker(this.context, song);
                },
              ),
              if (AppFeatures.isOn(Feature.linerNotes))
              ListTile(
                leading: const Icon(Icons.sticky_note_2_outlined),
                title: const Text('Liner notes'),
                subtitle: const Text('Bieberpedia facts at their line; pin the others'),
                onTap: () {
                  Navigator.pop(context);
                  showLinerNotesSheet(this.context, ref, song);
                },
              ),
              if (AppFeatures.isOn(Feature.instrumentals))
              Builder(builder: (_) {
                final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
                final isIns = Instrumentals.isInstrumental(song);
                final other = isIns ? Instrumentals.vocalOf(song, all) : Instrumentals.instrumentalOf(song, all);
                return ListTile(
                  leading: const Icon(Icons.piano_rounded),
                  title: Text(isIns ? 'Song of this instrumental' : 'Instrumental'),
                  subtitle: Text(other == null
                      ? (isIns ? 'Link the song it belongs to' : 'Link its instrumental, then switch while playing')
                      : 'Linked: ${other.title} · tap to change'),
                  onTap: () {
                    Navigator.pop(context);
                    pickInstrumentalLink(this.context, song, all);
                  },
                );
              }),
              if (AppFeatures.isOn(Feature.versions))
              ListTile(
                leading: const Icon(Icons.history_rounded),
                title: const Text('Versions'),
                subtitle: const Text('Link demo, leak, final… and switch at the same moment'),
                onTap: () {
                  Navigator.pop(context);
                  showVersionsSheet(this.context, ref, song);
                },
              ),
              if (AppFeatures.isOn(Feature.pairTransitions))
              ListTile(
                leading: const Icon(Icons.merge_type_rounded),
                title: const Text('Transition into next song'),
                subtitle: const Text('Set where this leaves and the next comes in'),
                onTap: () {
                  Navigator.pop(context);
                  showPairTransitionSheet(this.context, ref);
                },
              ),
              if (AppFeatures.isOn(Feature.releaseDays))
              ListTile(
                leading: const Icon(Icons.cake_outlined),
                title: const Text('Release date'),
                subtitle: Text(() {
                  final d = ReleaseDays.dateOf(song);
                  if (d == null) return 'Not known yet — tap to enter it';
                  return '${d.day}/${d.month}/${d.year}${ReleaseDays.isManual(song) ? ' (entered by you)' : ''}';
                }()),
                onTap: () {
                  Navigator.pop(context);
                  editReleaseDate(this.context, song);
                },
              ),
              if (AppFeatures.isOn(Feature.vault))
              ListTile(
                leading: const Icon(Icons.lock_outline_rounded),
                title: Text(Vault.contains(song) ? 'In your Vault' : 'Add to Vault'),
                onTap: () {
                  Navigator.pop(context);
                  showVaultSheet(this.context, song);
                },
              ),
              if (AppFeatures.isOn(Feature.carMode))
              ListTile(
                leading: const Icon(Icons.directions_car_rounded),
                title: const Text('Car mode'),
                subtitle: const Text('Huge buttons, swipe anywhere to skip'),
                onTap: () {
                  Navigator.pop(context);
                  CarMode.open(this.context);
                },
              ),
              if (AppFeatures.isOn(Feature.nightMode)) const NightModeTile(),
              if (AppFeatures.isOn(Feature.moments))
              ListTile(
                leading: const Icon(Icons.auto_awesome_rounded),
                title: const Text('Your moments'),
                onTap: () {
                  Navigator.pop(context);
                  showMomentsSheet(this.context, song);
                },
              ),
              if (AppFeatures.isOn(Feature.memoryCapsules))
              ListTile(
                leading: const Icon(Icons.hourglass_bottom_rounded),
                title: const Text('Memory capsule'),
                onTap: () {
                  Navigator.pop(context);
                  showCapsulesSheet(this.context, song);
                },
              ),
              if (AppFeatures.isOn(Feature.ringtoneMaker))
              ListTile(
                leading: const Icon(Icons.content_cut_rounded),
                title: const Text('Make ringtone'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => RingtoneCutterScreen(song: song)));
                },
              ),
              if (AppFeatures.isOn(Feature.deleteSong))
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: AppColors.error),
                title: const Text('Delete song', style: TextStyle(color: AppColors.error)),
                onTap: () {
                  Navigator.pop(context);
                  confirmAndDeleteSong(this.context, ref, song);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
          ),
        ),
      ),
    );
  }

  void _showEditSongInfo(Song song) {
    final titleController = TextEditingController(text: song.title);
    final artistController = TextEditingController(text: song.artist);
    final albumController = TextEditingController(text: song.album);
    final genreController = TextEditingController(text: song.genre);
    final versionController = TextEditingController(text: song.version);
    final yearController = TextEditingController(
      text: song.year > 0 ? song.year.toString() : '',
    );
    String? pickedArtPath;
    var current = song; // the file path changes when the file is renamed

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (context, setSheetState) {
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
            child: Container(
              height: MediaQuery.of(context).size.height * 0.85,
              decoration: const BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: SafeArea(
                child: Column(
                  children: [
                    Container(
                      width: 40, height: 4,
                      margin: const EdgeInsets.only(top: 12, bottom: 8),
                      decoration: BoxDecoration(
                        color: AppColors.textTertiary, borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('Edit Song Info', style: AppTextStyles.headingMedium),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: SongFileSection(
                        song: current,
                        onRenamed: (u) => setSheetState(() => current = u),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Cover Art
                            Center(
                              child: GestureDetector(
                                onTap: () async {
                                  final result = await FilePicker.platform.pickFiles(
                                    type: FileType.image,
                                    // 0 = no compressed copy saved into Pictures (gallery)
                                    compressionQuality: 0,
                                  );
                                  if (result != null && result.files.single.path != null) {
                                    setSheetState(() => pickedArtPath = result.files.single.path);
                                  }
                                },
                                child: Container(
                                  width: 120, height: 120,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    color: AppColors.surface,
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: pickedArtPath != null
                                      ? Image.file(File(pickedArtPath!), fit: BoxFit.cover)
                                      : Stack(
                                          alignment: Alignment.center,
                                          children: [
                                            AlbumArtDisplay(
                                              songId: int.tryParse(song.id),
                                              title: song.title,
                                              size: 120,
                                              borderRadius: 12,
                                            ),
                                            Container(
                                              color: Colors.black45,
                                              child: const Icon(
                                                Icons.camera_alt_rounded,
                                                color: Colors.white, size: 28,
                                              ),
                                            ),
                                          ],
                                        ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Center(
                              child: Text(
                                'Tap to change cover art',
                                style: AppTextStyles.bodySmallSecondary.copyWith(
                                  color: AppColors.textTertiary),
                              ),
                            ),
                            const SizedBox(height: 20),
                            _buildEditField(titleController, 'Title'),
                            const SizedBox(height: 12),
                            _buildEditField(artistController, 'Artist'),
                            const SizedBox(height: 12),
                            _buildEditField(albumController, 'Album'),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(child: _buildEditField(genreController, 'Genre')),
                                const SizedBox(width: 12),
                                Expanded(child: _buildEditField(yearController, 'Year',
                                  keyboardType: TextInputType.number)),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _buildEditField(versionController, 'Version (OG, Demo, Edit, V2…)'),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final v in const ['OG', 'Demo', 'Instrumental', 'Edit', 'Remix', 'Live', 'Acoustic',
                                    'Sped up', 'Slowed', 'Extended', 'V1', 'V2', 'V3'])
                                  GestureDetector(
                                    onTap: () => setSheetState(() => versionController.text = v),
                                    child: VersionBadge(v, fontSize: 11),
                                  ),
                                if (versionController.text.isNotEmpty)
                                  ActionChip(
                                    label: const Text('Clear'),
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => setSheetState(versionController.clear),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.lyrics_rounded, color: AppColors.accent),
                              title: const Text('Edit lyrics'),
                              subtitle: const Text('Saved into the song file'),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () async {
                                final data = await LyricsService.instance.getLyrics(song);
                                if (!context.mounted) return;
                                Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
                                  builder: (_) => LyricsEditorScreen(song: song, initial: data),
                                ));
                              },
                            ),
                            const SizedBox(height: 24),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.pop(context),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.textSecondary,
                                side: const BorderSide(color: AppColors.textTertiary),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                              ),
                              child: const Text('Cancel'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ElevatedButton(
                              onPressed: () async {
                                // Save all edits
                                final title = titleController.text.trim();
                                final artist = artistController.text.trim();
                                final album = albumController.text.trim();
                                final genre = genreController.text.trim();
                                final year = int.tryParse(yearController.text.trim()) ?? 0;
                                final version = versionController.text.trim();

                                if (title.isEmpty) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Title cannot be empty')),
                                  );
                                  return;
                                }

                                final updated = current.copyWith(
                                  title: title,
                                  artist: artist,
                                  album: album,
                                  genre: genre,
                                  year: year,
                                  version: version,
                                );
                                final messenger = ScaffoldMessenger.of(context);
                                final nav = Navigator.of(context);
                                final where = await saveSongEdits(ref, current, updated,
                                    newArtSource: pickedArtPath);

                                nav.pop();
                                messenger.showSnackBar(
                                  SnackBar(content: Text('Song info saved $where')),
                                );
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.accent,
                                foregroundColor: AppColors.background,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                              ),
                              child: const Text('Save'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEditField(TextEditingController controller, String label,
      {TextInputType keyboardType = TextInputType.text}) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      style: AppTextStyles.bodyMedium.copyWith(color: AppColors.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: AppTextStyles.bodySmallSecondary,
        filled: true,
        fillColor: AppColors.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      ),
    );
  }
}

// ─── Favorite Button with persistence ─────────────────────────

class _FavoriteButton extends ConsumerStatefulWidget {
  final String songId;
  const _FavoriteButton({required this.songId});

  @override
  ConsumerState<_FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends ConsumerState<_FavoriteButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnim;
  bool _isFav = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
    _scaleAnim = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.3), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 1.3, end: 0.9), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 0.9, end: 1.0), weight: 30),
    ]).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
    _loadFavorite();
  }

  Future<void> _loadFavorite() async {
    final repo = ref.read(favoritesRepositoryProvider);
    final fav = await repo.isFavorite(widget.songId);
    if (mounted) setState(() => _isFav = fav);
  }

  @override
  void dispose() { _controller.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _scaleAnim,
      child: GestureDetector(
        onTap: () async {
          final repo = ref.read(favoritesRepositoryProvider);
          final newState = await repo.toggleFavorite(widget.songId);
          setState(() => _isFav = newState);
          _controller.forward(from: 0);
        },
        child: Icon(
          _isFav ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
          color: _isFav ? AppColors.accent : AppColors.textSecondary,
          size: 24,
        ),
      ),
    );
  }
}

// ─── Main Play Button ─────────────────────────────────────────

class _MainPlayButton extends StatelessWidget {
  final bool isPlaying;
  final VoidCallback onTap;
  const _MainPlayButton({required this.isPlaying, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 68, height: 68,
        decoration: BoxDecoration(
          color: AppColors.textPrimary,
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(
            color: AppColors.textPrimary.withOpacity(0.3),
            blurRadius: 16, spreadRadius: 2,
          )],
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          transitionBuilder: (child, anim) => ScaleTransition(scale: anim, child: child),
          child: Icon(
            isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            color: AppColors.background, size: 38,
            key: ValueKey(isPlaying),
          ),
        ),
      ),
    );
  }
}

// ─── Small Control Button ─────────────────────────────────────

class _ControlButton extends StatelessWidget {
  final IconData icon;
  final double size;
  final bool isActive;
  final VoidCallback onTap;
  const _ControlButton({required this.icon, this.size = 24, this.isActive = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Icon(icon, color: isActive ? AppColors.accent : AppColors.textSecondary, size: size),
    );
  }
}

// ─── Bottom Action ────────────────────────────────────────────

class _BottomAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _BottomAction({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: AppColors.textSecondary, size: 22),
          const SizedBox(height: 4),
          Text(label, style: AppTextStyles.labelSmall.copyWith(color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}
