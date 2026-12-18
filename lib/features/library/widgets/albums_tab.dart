import '../../../core/utils/plural.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../providers/media_provider.dart';
import '../../../shared_widgets/album_art_display.dart';
import '../album_detail_screen.dart';
import '../../../data/models/song.dart';
import '../../../data/models/album.dart';
import '../../../shared_widgets/song_selection.dart';
import '../../../shared_widgets/letter_bar.dart';
import '../../../shared_widgets/alphabet_song_list.dart' show sectionLetter;

enum AlbumKind {
  all('All'),
  albums('Albums'),
  singles('Singles');

  final String label;
  const AlbumKind(this.label);
  bool matches(Album a) => switch (this) {
        AlbumKind.all => true,
        AlbumKind.albums => !a.isSingle,
        AlbumKind.singles => a.isSingle,
      };
}

/// All / Albums / Singles filter of the Albums tab.
final albumKindProvider = StateProvider<AlbumKind>((ref) => AlbumKind.all);

class AlbumsTab extends ConsumerWidget {
  const AlbumsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albumsAsync = ref.watch(allAlbumsProvider);
    final sel = ref.watch(songSelectionProvider('tab_albums'));
    final library = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];

    return albumsAsync.when(
      data: (allAlbums) {
        final kind = ref.watch(albumKindProvider);
        final counts = {for (final k in AlbumKind.values) k: allAlbums.where(k.matches).length};
        final albums = allAlbums.where(kind.matches).toList();
        final chips = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 0),
          child: Row(
            children: [
              for (final k in AlbumKind.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('${k.label} · ${counts[k]}'),
                    selected: kind == k,
                    showCheckmark: false,
                    selectedColor: AppColors.accent,
                    labelStyle: TextStyle(
                      color: kind == k ? Colors.black : AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => ref.read(albumKindProvider.notifier).state = k,
                  ),
                ),
            ],
          ),
        );
        if (allAlbums.isEmpty) {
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

        return SongPickArea(
          selection: sel,
          pool: library,
          child: Column(
          children: [
          chips,
          if (albums.isEmpty)
            Expanded(
              child: Center(
                child: Text('No ${kind.label.toLowerCase()} found', style: AppTextStyles.bodyMediumSecondary),
              ),
            )
          else
          Expanded(
          child: LetterBarScope(
          itemLetters: [for (final a in albums) sectionLetter(a.title)],
          columns: 2,
          builder: (context, controller) => GridView.builder(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 160),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2, childAspectRatio: 0.74,
            mainAxisSpacing: 16, crossAxisSpacing: 16,
          ),
          itemCount: albums.length,
          itemBuilder: (context, index) {
            final album = albums[index];
            final picked = sel.groupPicked(album.songs);
            return GestureDetector(
              onLongPress: () => sel.toggleGroup(album.songs),
              onTap: () {
                if (sel.active) {
                  sel.toggleGroup(album.songs);
                  return;
                }
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => AlbumDetailScreen(album: album)),
                );
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Square cover filling the tile width, taken from the album's
                  // first track (or a custom cover if one was set).
                  LayoutBuilder(
                    builder: (context, box) => Stack(
                      children: [
                        AnimatedScale(
                          scale: picked ? 0.92 : 1,
                          duration: const Duration(milliseconds: 150),
                          child: AlbumArtDisplay(
                            key: ValueKey('album_${album.id}'),
                            artPath: album.albumArtPath,
                            songId: int.tryParse(album.coverSong?.id ?? ''),
                            title: album.title,
                            size: box.maxWidth,
                            borderRadius: 8,
                            showShadow: false,
                          ),
                        ),
                        if (sel.active) Positioned(top: 6, right: 6, child: coverTick(picked)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(album.title,
                      style: AppTextStyles.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text('${album.artist} · ${songCountLabel(album.songCount)}',
                      style: AppTextStyles.bodySmallSecondary,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            );
          },
          ),
          ),
          ),
          ],
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator(color: AppColors.accent)),
      error: (e, _) => Center(child: Text('Error loading albums', style: AppTextStyles.bodyMediumSecondary)),
    );
  }
}
