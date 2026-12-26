import '../stems/stems_player.dart';
import 'lock_stems_view.dart';
import '../now_playing/tracklist_bar.dart';
import '../../shared_widgets/marquee_text.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/duration_formatter.dart';
import '../../data/models/lyrics_data.dart';
import '../../providers/media_provider.dart';
import '../../services/native_bridge.dart';
import '../../shared_widgets/album_art_display.dart';
import '../player_theme/player_theme.dart';
import '../lyrics/synced_lyrics_view.dart';
import '../now_playing/up_next_card.dart';

/// Full-screen player shown on top of the lock screen while music plays.
class LockScreenPlayer extends ConsumerStatefulWidget {
  const LockScreenPlayer({super.key});

  @override
  ConsumerState<LockScreenPlayer> createState() => _LockScreenPlayerState();
}

class _LockScreenPlayerState extends ConsumerState<LockScreenPlayer> {
  late Timer _clock;
  DateTime _now = DateTime.now();
  double _dragUp = 0;

  @override
  void initState() {
    super.initState();
    StemsPlayer.instance.addListener(_stemsChanged);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now();
      if (now.minute != _now.minute) setState(() => _now = now);
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    StemsPlayer.instance.removeListener(_stemsChanged);
    super.dispose();
  }

  void _unlock() => NativeBridge.dismissKeyguard();

  /// Changes when the stems open or close (not on every position tick).
  final _stemsOn = ValueNotifier<bool>(StemsPlayer.instance.ready);
  void _stemsChanged() => _stemsOn.value = StemsPlayer.instance.ready;

  @override
  Widget build(BuildContext context) {
    final song = ref.watch(currentSongProvider).valueOrNull;
    final lyricsAsync = ref.watch(currentSongLyricsProvider);
    final data = lyricsAsync.isLoading ? LyricsData.empty : (lyricsAsync.valueOrNull ?? LyricsData.empty);
    final hasLyrics = data.isNotEmpty;

    return PopScope(
      canPop: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          // Swipe up anywhere outside the lyrics to unlock.
          onVerticalDragUpdate: (d) => _dragUp -= d.delta.dy,
          onVerticalDragEnd: (_) {
            if (_dragUp > 120) _unlock();
            _dragUp = 0;
          },
          child: PlayerBackground(
            song: StemsPlayer.instance.ready ? (StemsPlayer.instance.song ?? song) : song,
            strong: true,
            child: SafeArea(
              child: ListenableBuilder(
                // Stems playing: their ring and buttons instead of the song.
                listenable: _stemsOn,
                builder: (context, _) => StemsPlayer.instance.ready
                    ? Column(children: [
                        const SizedBox(height: 16),
                        Text(DateFormat('HH:mm').format(_now),
                            style: AppTextStyles.displayLarge.copyWith(
                                fontSize: 56, fontWeight: FontWeight.w300, color: Colors.white, height: 1)),
                        const SizedBox(height: 12),
                        const Expanded(child: LockStemsView()),
                        GestureDetector(
                          onTap: _unlock,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                            child: Column(children: [
                              const Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white70, size: 28),
                              Text('Swipe up to unlock', style: AppTextStyles.bodySmall.copyWith(color: Colors.white70)),
                            ]),
                          ),
                        ),
                      ])
                    : Column(
                children: [
                  const SizedBox(height: 16),
                  Text(
                    DateFormat('HH:mm').format(_now),
                    style: AppTextStyles.displayLarge.copyWith(
                      fontSize: 64, fontWeight: FontWeight.w300, color: Colors.white, height: 1),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    DateFormat('EEEE, d MMMM').format(_now),
                    style: AppTextStyles.bodyMedium.copyWith(color: Colors.white70),
                  ),
                  const SizedBox(height: 20),
                  // Song header
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Row(
                      children: [
                        if (hasLyrics) ...[
                          AlbumArtDisplay(
                            songId: int.tryParse(song?.id ?? ''),
                            title: song?.title ?? '',
                            size: 56,
                            borderRadius: 8,
                            showShadow: false,
                          ),
                          const SizedBox(width: 14),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment:
                                hasLyrics ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                            children: [
                              MarqueeText(song?.title ?? '',
                                  key: ValueKey('lock_t_${song?.id}'),
                                  align: hasLyrics ? TextAlign.start : TextAlign.center,
                                  style: AppTextStyles.headingSmall.copyWith(color: Colors.white)),
                              Text(song?.artist ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.bodyMedium.copyWith(color: Colors.white70)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: hasLyrics
                        ? ShaderMask(
                            // Fade lyrics out at the top and bottom edges.
                            shaderCallback: (r) => const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
                              stops: [0, 0.08, 0.85, 1],
                            ).createShader(r),
                            blendMode: BlendMode.dstIn,
                            child: SyncedLyricsView(
                              key: ValueKey('lock_${song?.id}'),
                              data: data,
                              fontSize: 24,
                              alignment: 0.4,
                              padding: const EdgeInsets.fromLTRB(24, 40, 24, 160),
                            ),
                          )
                        : Center(
                            child: AlbumArtDisplay(
                              songId: int.tryParse(song?.id ?? ''),
                              title: song?.title ?? '',
                              size: MediaQuery.of(context).size.width * 0.7,
                              borderRadius: 16,
                            ),
                          ),
                  ),
                  if (song != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: UpNextCard(song: song),
                    ),
                  const _LockControls(),
                  GestureDetector(
                    onTap: _unlock,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: Column(
                        children: [
                          const Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white70, size: 28),
                          Text('Swipe up to unlock',
                              style: AppTextStyles.bodySmall.copyWith(color: Colors.white70)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LockControls extends ConsumerWidget {
  const _LockControls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pos = ref.watch(playerPositionProvider).valueOrNull ?? Duration.zero;
    final dur = ref.watch(playerDurationProvider).valueOrNull ?? Duration.zero;
    final playing = ref.watch(isPlayingProvider).valueOrNull ?? false;
    final audio = ref.read(audioServiceProvider);
    final max = dur.inMilliseconds.toDouble();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          TracklistBar(
            songId: ref.watch(currentSongProvider).valueOrNull?.id,
            position: pos,
            duration: dur,
            onSeek: audio.seek,
            light: true,
            fallback: Column(children: [
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
              overlayShape: SliderComponentShape.noOverlay,
              activeTrackColor: Colors.white,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
            ),
            child: Slider(
              value: max <= 0 ? 0 : pos.inMilliseconds.clamp(0, max).toDouble(),
              max: max <= 0 ? 1 : max,
              onChanged: max <= 0 ? null : (v) => audio.seek(Duration(milliseconds: v.round())),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Text(DurationFormatter.format(pos),
                    style: AppTextStyles.bodySmall.copyWith(color: Colors.white70)),
                const Spacer(),
                Text(DurationFormatter.format(dur),
                    style: AppTextStyles.bodySmall.copyWith(color: Colors.white70)),
              ],
            ),
          ),
            ]),
          ),
          // Gap so dragging the seek bar doesn't hit previous/next.
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                iconSize: 40,
                onPressed: audio.skipToPrevious,
                icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
              ),
              const SizedBox(width: 20),
              GestureDetector(
                onTap: audio.togglePlayPause,
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: Colors.black, size: 40),
                ),
              ),
              const SizedBox(width: 20),
              IconButton(
                iconSize: 40,
                onPressed: audio.skipToNext,
                icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
