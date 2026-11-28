import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../providers/media_provider.dart';
import '../../../shared_widgets/album_art_display.dart';
import '../album_detail_screen.dart';

class AlbumsTab extends ConsumerWidget {
  const AlbumsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albumsAsync = ref.watch(allAlbumsProvider);

    return albumsAsync.when(
      data: (albums) {
        if (albums.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.album_rounded, size: 48, color: AppColors.textTertiary.withOpacity(0.5)),
                const SizedBox(height: 12),
                Text('No albums found', style: AppTextStyles.bodyMediumSecondary),
              ],
            ),
          );
        }

        return GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2, childAspectRatio: 0.74,
            mainAxisSpacing: 16, crossAxisSpacing: 16,
          ),
          itemCount: albums.length,
          itemBuilder: (context, index) {
            final album = albums[index];
            return GestureDetector(
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => AlbumDetailScreen(album: album)),
                );
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Square cover filling the tile width, taken from the album's
                  // first track (or a custom cover if one was set).
                  LayoutBuilder(
                    builder: (context, box) => AlbumArtDisplay(
                      key: ValueKey('album_${album.id}'),
                      artPath: album.albumArtPath,
                      songId: album.songs.isNotEmpty ? int.tryParse(album.songs.first.id) : null,
                      title: album.title,
                      size: box.maxWidth,
                      borderRadius: 8,
                      showShadow: false,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(album.title,
                      style: AppTextStyles.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text('${album.artist} · ${album.songCount} ${album.songCount == 1 ? 'song' : 'songs'}',
                      style: AppTextStyles.bodySmallSecondary,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            );
          },
        );
      },
      loading: () => const Center(child: CircularProgressIndicator(color: AppColors.accent)),
      error: (e, _) => Center(child: Text('Error loading albums', style: AppTextStyles.bodyMediumSecondary)),
    );
  }
}
