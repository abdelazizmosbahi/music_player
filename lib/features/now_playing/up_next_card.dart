import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/audio_handler.dart';
import '../../shared_widgets/album_art_display.dart';

/// Slides in during the last 15 seconds of a song, showing what plays next.
/// Tap it to skip straight to that song.
class UpNextCard extends ConsumerWidget {
  final Song song;
  const UpNextCard({super.key, required this.song});

  static const _window = Duration(seconds: 15);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audio = ref.read(audioServiceProvider);
    final pos = ref.watch(playerPositionProvider.select(
        (p) => Duration(seconds: (p.valueOrNull ?? Duration.zero).inSeconds)));
    final dur = ref.watch(playerDurationProvider).valueOrNull ?? Duration.zero;
    final repeatOne = ref.watch(repeatModeProvider).valueOrNull == TrackRepeatMode.one;
    final next = audio.upNext;

    final remaining = dur - pos;
    final visible = !repeatOne &&
        next != null &&
        dur > const Duration(seconds: 30) &&
        remaining <= _window &&
        remaining > Duration.zero;

    return AnimatedSlide(
      offset: visible ? Offset.zero : const Offset(0, -0.3),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 300),
        child: IgnorePointer(
          ignoring: !visible,
          child: next == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.all(10),
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: audio.skipToNext,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            // AlbumArtDisplay caches the image bytes; the card
                            // rebuilds every tick for the countdown, and the
                            // uncached widget re-queried (flashed) each time.
                            AlbumArtDisplay(
                              key: ValueKey('upnext_${next.id}'),
                              size: 40,
                              title: next.title,
                              songId: int.tryParse(next.id),
                              borderRadius: 6,
                              showShadow: false,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'UP NEXT · ${remaining.inSeconds}s',
                                    style: AppTextStyles.labelSmall.copyWith(
                                      color: Colors.white60, letterSpacing: 0.8, fontSize: 10),
                                  ),
                                  Text(next.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.labelLarge.copyWith(color: Colors.white)),
                                  Text(next.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.bodySmall.copyWith(color: Colors.white70)),
                                ],
                              ),
                            ),
                            const Icon(Icons.skip_next_rounded, color: Colors.white70),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
