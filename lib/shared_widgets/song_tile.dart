import '../features/collection/tracker_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/media_provider.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text_styles.dart';
import '../core/utils/duration_formatter.dart';
import '../data/models/song.dart';
import 'album_art_placeholder.dart';
import 'version_badge.dart';
import 'artist_credit_text.dart';

class SongTile extends ConsumerWidget {
  final Song song;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMoreTap;
  final bool showIndex;
  final int? index;
  final bool isPlaying;
  final bool isCompact;
  final Widget? trailing;
  final Widget? leading;

  /// Fade/slide in when built. Off for long lists (jumping builds many rows).
  final bool animate;

  const SongTile({
    super.key,
    required this.song,
    this.onTap,
    this.onLongPress,
    this.onMoreTap,
    this.showIndex = false,
    this.index,
    this.isPlaying = false,
    this.isCompact = false,
    this.trailing,
    this.leading,
    this.animate = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Every list highlights the song that is playing.
    final isPlaying =
        this.isPlaying || ref.watch(currentSongProvider.select((a) => a.valueOrNull?.id == song.id));
    final tile = Material(
      color: isPlaying ? AppColors.accent.withValues(alpha: 0.10) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: isCompact ? 4 : 8,
          ),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 10)],
              // Album art
              if (showIndex && index != null && !isPlaying)
                SizedBox(
                  width: 48,
                  child: Center(
                    child: Text(
                      '${index! + 1}',
                      style: AppTextStyles.bodyMediumSecondary,
                    ),
                  ),
                )
              else
                AlbumArtPlaceholder(
                  size: isCompact ? 40 : 48,
                  title: song.title,
                  songId: int.tryParse(song.id),
                  borderRadius: BorderRadius.circular(isCompact ? 6 : 8),
                ),
              const SizedBox(width: 12),

              // Song info
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            song.title,
                            style: isPlaying
                                ? AppTextStyles.bodyMedium.copyWith(
                                    color: AppColors.accent,
                                    fontWeight: FontWeight.w600,
                                  )
                                : AppTextStyles.bodyMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (isPlaying) ...[
                          const SizedBox(width: 6),
                          const Icon(Icons.graphic_eq_rounded, color: AppColors.accent, size: 16),
                        ],
                        if (song.version.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          VersionBadge(song.version, fontSize: 9),
                        ],
                        if (SameTitle.formatOf(song) case final fmt?) ...[
                          const SizedBox(width: 6),
                          VersionBadge(fmt, fontSize: 9),
                        ],
                        TrackerBadge(song),
                      ],
                    ),
                    const SizedBox(height: 2),
                    ArtistCreditText(song, style: AppTextStyles.bodySmallSecondary),
                  ],
                ),
              ),

              // Duration or trailing
              if (trailing != null)
                trailing!
              else if (!isCompact)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    DurationFormatter.format(song.duration),
                    style: AppTextStyles.bodySmallSecondary,
                  ),
                ),

              // More button
              if (onMoreTap != null)
                IconButton(
                  onPressed: onMoreTap,
                  icon: const Icon(
                    Icons.more_vert_rounded,
                    color: AppColors.textSecondary,
                    size: 20,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return animate ? tile.animate().fadeIn(duration: 200.ms).slideX(begin: 0.02, end: 0) : tile;
  }
}
