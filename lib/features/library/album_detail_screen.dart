import 'dart:io';
import 'package:file_picker/file_picker.dart';
import '../../services/song_file_actions.dart';
import '../playlists/add_to_playlist_sheet.dart';
import '../../shared_widgets/mini_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/album.dart';
import '../../providers/media_provider.dart';
import '../../shared_widgets/song_tile.dart';
import '../../shared_widgets/song_selection.dart';
import '../../shared_widgets/album_art_placeholder.dart';

class AlbumDetailScreen extends ConsumerWidget {
  final Album album;

  const AlbumDetailScreen({super.key, required this.album});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sel = ref.watch(songSelectionProvider('album_${album.id}'));
    return PopScope(
      canPop: !sel.active,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) sel.clear(); // Back leaves select mode first
      },
      child: Scaffold(
      // Mini-player normally; selection actions while selecting.
      bottomNavigationBar: SelectionBottomBar(selection: sel, songs: album.songs),
      backgroundColor: AppColors.background,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 280,
            pinned: true,
            backgroundColor: AppColors.background,
            flexibleSpace: FlexibleSpaceBar(
              background: _buildHeader(context, ref),
              titlePadding: const EdgeInsets.only(left: 16, bottom: 16),
              title: Text(album.title, style: AppTextStyles.headingMedium,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            actions: [
              SelectButton(sel),
              IconButton(
                tooltip: 'Change album cover',
                onPressed: () => _changeCover(context, ref),
                icon: const Icon(Icons.image_rounded),
              ),
              IconButton(
                onPressed: () => ref.read(audioServiceProvider).playPlaylist(album.songs),
                icon: const Icon(Icons.shuffle_rounded),
              ),
              IconButton(
                onPressed: () => ref.read(audioServiceProvider).playAll(album.songs),
                icon: const Icon(Icons.play_circle_filled_rounded),
              ),
            ],
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  Flexible(child: Text(album.artist, style: AppTextStyles.bodyMediumSecondary, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 8),
                  Text('•', style: AppTextStyles.bodyMediumSecondary),
                  const SizedBox(width: 8),
                  Text('${album.songCount} songs', style: AppTextStyles.bodyMediumSecondary),
                ],
              ),
            ),
          ),
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                return SongTile(
                  song: album.songs[index],
                  onLongPress: () => sel.toggle(album.songs[index]),
                  leading: sel.active ? selectionTick(sel.ids.contains(album.songs[index].id)) : null,
                  animate: false,
                  index: index,
                  showIndex: false,
                  onTap: () {
                    if (sel.active) {
                      sel.toggle(album.songs[index]);
                      return;
                    }
                    ref.read(audioServiceProvider).playSong(album.songs[index], fromList: album.songs);
                  },
                );
              },
              childCount: album.songs.length,
            ),
          ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 100)),
        ],
      ),
    ),
    );
  }

  /// Pick a picture and give it to every song of the album.
  Future<void> _changeCover(BuildContext context, WidgetRef ref) async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image, compressionQuality: 0);
    final path = res?.files.single.path;
    if (path == null || !context.mounted) return;
    final songs = album.songs;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Change album cover?'),
        content: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(File(path), width: 72, height: 72, fit: BoxFit.cover),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text('This picture becomes the cover of all ${songs.length} songs of "${album.title}", '
                  'in LocalWave and inside the song files. The previous info of each song is kept, so '
                  '"Restore original info" can undo it.'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Apply')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final done = ValueNotifier<int>(0);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.card,
        content: ValueListenableBuilder<int>(
          valueListenable: done,
          builder: (_, n, __) => Row(
            children: [
              const CircularProgressIndicator(color: AppColors.accent),
              const SizedBox(width: 20),
              Expanded(child: Text('Saving cover… $n / ${songs.length}')),
            ],
          ),
        ),
      ),
    );
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final inFiles = await setAlbumCover(ref, songs, path, onProgress: (n) => done.value = n);
    nav.pop();
    messenger.showSnackBar(SnackBar(
      content: Text(inFiles == songs.length
          ? 'Album cover changed for ${songs.length} songs'
          : 'Album cover changed in the app ($inFiles of ${songs.length} files updated)'),
    ));
  }

  Widget _buildHeader(BuildContext context, WidgetRef ref) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [AppColors.accent.withOpacity(0.2), AppColors.background],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.only(top: 60),
          child: GestureDetector(
            onTap: () => _changeCover(context, ref),
            child: AlbumArtPlaceholder(
            size: 180, title: album.title,
            songId: int.tryParse(album.coverSong?.id ?? ''),
            borderRadius: BorderRadius.circular(12), icon: Icons.album_rounded,
          ),
          ),
        ),
      ),
    );
  }
}
