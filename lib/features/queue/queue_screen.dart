import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../shared_widgets/album_art_placeholder.dart';
import '../../shared_widgets/version_badge.dart';

const double _kRow = 64;

/// Queue: the current song and what plays next, in real PLAY order (shuffle
/// aware). Drag to reorder, swipe or ✕ to remove, tap to jump to a song.
class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audio = ref.read(audioServiceProvider);
    ref.watch(currentSongProvider); // rebuild when the song changes
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Queue'),
        centerTitle: true,
        actions: [
          TextButton(
            onPressed: () => audio.clearQueue(),
            child: Text('Clear', style: AppTextStyles.labelMedium.copyWith(color: AppColors.accent)),
          ),
        ],
      ),
      // Live: rebuilds when songs are added, removed or moved.
      body: StreamBuilder<void>(
        stream: audio.queueChanges,
        builder: (context, _) {
          final queue = audio.queue;
          final current = audio.currentIndex;
          if (queue.isEmpty || current < 0 || current >= queue.length) return _buildEmpty();
          final upcoming = audio.upcomingIndices;

          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: _header('Now playing', null)),
              SliverToBoxAdapter(
                child: _QueueRow(song: queue[current], playing: true, onTap: () {}),
              ),
              SliverToBoxAdapter(child: _header('Up next', upcoming.length)),
              if (upcoming.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('Nothing after this song', style: AppTextStyles.bodySmallSecondary),
                  ),
                )
              else
                SliverReorderableList(
                  itemCount: upcoming.length,
                  // Fixed row height: smooth scrolling even with thousands of songs.
                  itemExtent: _kRow,
                  onReorder: (from, to) {
                    if (to > from) to -= 1;
                    audio.moveUpcoming(from, to);
                  },
                  itemBuilder: (context, i) {
                    final qi = upcoming[i];
                    final song = queue[qi];
                    return Dismissible(
                      key: ValueKey('q_${song.id}_$qi'),
                      direction: DismissDirection.endToStart,
                      onDismissed: (_) => audio.removeFromQueue(qi),
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        color: AppColors.error.withValues(alpha: 0.85),
                        child: const Icon(Icons.delete_rounded, color: Colors.white),
                      ),
                      child: _QueueRow(
                        song: song,
                        dragIndex: i,
                        onTap: () => audio.handler.skipToQueueItem(qi),
                        onRemove: () => audio.removeFromQueue(qi),
                      ),
                    );
                  },
                ),
              const SliverPadding(padding: EdgeInsets.only(bottom: 120)),
            ],
          );
        },
      ),
    );
  }

  Widget _header(String title, int? count) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: Row(
          children: [
            Text(title, style: AppTextStyles.headingSmall),
            if (count != null) ...[
              const SizedBox(width: 8),
              Text('$count songs', style: AppTextStyles.bodySmallSecondary),
            ],
          ],
        ),
      );

  Widget _buildEmpty() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.queue_music_rounded, size: 64, color: AppColors.textTertiary.withValues(alpha: 0.5)),
          const SizedBox(height: 16),
          Text('Queue is empty', style: AppTextStyles.headingMedium.copyWith(color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}

class _QueueRow extends StatelessWidget {
  final Song song;
  final bool playing;
  final int? dragIndex;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  const _QueueRow({required this.song, this.playing = false, this.dragIndex, required this.onTap, this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: playing ? AppColors.accent.withValues(alpha: 0.08) : AppColors.background,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: _kRow,
          child: Row(
            children: [
              const SizedBox(width: 16),
              Stack(
                alignment: Alignment.center,
                children: [
                  AlbumArtPlaceholder(
                    size: 46,
                    title: song.title,
                    songId: int.tryParse(song.id),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  if (playing)
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(Icons.equalizer_rounded, color: AppColors.accent),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.bodyMedium.copyWith(
                              color: playing ? AppColors.accent : AppColors.textPrimary,
                              fontWeight: playing ? FontWeight.w600 : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (song.version.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          VersionBadge(song.version, fontSize: 9),
                        ],
                      ],
                    ),
                    Text(song.artist,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppTextStyles.bodySmallSecondary),
                  ],
                ),
              ),
              if (onRemove != null)
                IconButton(
                  onPressed: onRemove,
                  icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textTertiary),
                ),
              if (dragIndex != null)
                ReorderableDragStartListener(
                  index: dragIndex!,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 20),
                    child: Icon(Icons.drag_handle_rounded, color: AppColors.textTertiary),
                  ),
                )
              else
                const SizedBox(width: 16),
            ],
          ),
        ),
      ),
    );
  }
}
