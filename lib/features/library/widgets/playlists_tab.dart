import 'package:flutter/material.dart';
import '../../../core/utils/plural.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../providers/media_provider.dart';
import '../../playlists/playlist_detail_screen.dart';
import '../../playlists/widgets/create_playlist_dialog.dart';
import '../../playlists/playlist_cover.dart';
import '../../home/song_list_screen.dart';
import '../../../data/models/song.dart';

class PlaylistsTab extends ConsumerWidget {
  const PlaylistsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlistsAsync = ref.watch(playlistsProvider);

    return ListView(
      padding: const EdgeInsets.only(bottom: 140),
      children: [
        const SizedBox(height: 8),

        // Create Playlist
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          leading: Container(
            width: 56, height: 56,
            decoration: BoxDecoration(
              color: AppColors.card, borderRadius: BorderRadius.circular(8),
            ),
            child: const Center(
              child: Icon(Icons.add_rounded, color: AppColors.accent, size: 28),
            ),
          ),
          title: Text('Create Playlist',
            style: AppTextStyles.bodyLarge.copyWith(color: AppColors.accent)),
          onTap: () => CreatePlaylistDialog.show(
            context,
            onCreate: (name, desc) async {
              final repo = ref.read(playlistRepositoryProvider);
              await repo.createPlaylist(name: name, description: desc);
              ref.invalidate(playlistsProvider);
            },
          ),
        ),

        // Smart Playlists
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Text('Smart Playlists', style: AppTextStyles.headingSmallSecondary),
        ),

        // Built from the library database every time (favorites, dates,
        // play counts), so they're always up to date and survive restarts.
        for (final sp in _smartLists(ref))
          _SmartPlaylistTile(
            title: sp.title,
            icon: sp.icon,
            color: sp.color,
            songCount: sp.count,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => SongListScreen(title: sp.title, icon: sp.icon, color: sp.color, load: sp.load),
            )),
          ),

        // User Playlists
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Text('Your Playlists', style: AppTextStyles.headingSmallSecondary),
        ),

        playlistsAsync.when(
          data: (playlists) {
            if (playlists.isEmpty) {
              return Padding(
                padding: const EdgeInsets.all(20),
                child: Text('No playlists yet. Create one above!',
                  style: AppTextStyles.bodySmallSecondary),
              );
            }
            return Column(
              children: playlists.map((playlist) {
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  leading: PlaylistCover(playlist: playlist, size: 56),
                  title: Text(playlist.name, style: AppTextStyles.bodyLarge,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(songCountLabel(playlist.songCount),
                    style: AppTextStyles.bodySmallSecondary),
                  trailing: PopupMenuButton(
                    icon: const Icon(Icons.more_vert_rounded, size: 20, color: AppColors.textTertiary),
                    itemBuilder: (context) => [
                      const PopupMenuItem(value: 'edit', child: Text('Rename')),
                      const PopupMenuItem(value: 'delete', child: Text('Delete',
                        style: TextStyle(color: AppColors.error))),
                    ],
                    onSelected: (value) async {
                      if (value == 'edit') {
                        final c = TextEditingController(text: playlist.name);
                        final name = await showDialog<String>(
                          context: context,
                          builder: (d) => AlertDialog(
                            backgroundColor: AppColors.card,
                            title: const Text('Rename playlist'),
                            content: TextField(controller: c, autofocus: true),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
                              FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Save')),
                            ],
                          ),
                        );
                        if (name != null && name.isNotEmpty) {
                          await ref.read(playlistRepositoryProvider).updatePlaylist(playlist.id, name: name);
                          ref.invalidate(playlistsProvider);
                        }
                      }
                      if (value == 'delete') {
                        final repo = ref.read(playlistRepositoryProvider);
                        await repo.deletePlaylist(playlist.id);
                        ref.invalidate(playlistsProvider);
                      }
                    },
                  ),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PlaylistDetailScreen(playlist: playlist)),
                    );
                  },
                );
              }).toList(),
            );
          },
          loading: () => const Center(
            child: CircularProgressIndicator(color: AppColors.accent)),
          error: (e, _) => const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _Smart {
  final String title;
  final IconData icon;
  final Color color;
  final int count;
  final Future<List<Song>> Function(WidgetRef) load;
  const _Smart(this.title, this.icon, this.color, this.count, this.load);
}

List<_Smart> _smartLists(WidgetRef ref) {
  final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
  final liked = ref.watch(favoriteSongsProvider).valueOrNull;
  final played = ref.watch(recentlyPlayedProvider).valueOrNull;
  final recentCut = DateTime.now().subtract(const Duration(days: 30));
  List<Song> recentlyAdded() =>
      (all.where((s) => s.dateAdded.isAfter(recentCut)).toList()..sort((a, b) => b.dateAdded.compareTo(a.dateAdded)))
          .take(100)
          .toList();
  List<Song> mostPlayed() =>
      (all.where((s) => s.playCount > 0).toList()..sort((a, b) => b.playCount.compareTo(a.playCount))).take(100).toList();
  return [
    _Smart('Liked Songs', Icons.favorite_rounded, AppColors.accent, liked?.length ?? 0,
        (r) => r.read(favoritesRepositoryProvider).getFavoriteSongs()),
    _Smart('Recently Added', Icons.access_time_rounded, const Color(0xFF509BF5), recentlyAdded().length,
        (_) async => recentlyAdded()),
    _Smart('Most Played', Icons.trending_up_rounded, const Color(0xFFFF9800), mostPlayed().length,
        (_) async => mostPlayed()),
    _Smart('Recently Played', Icons.history_rounded, const Color(0xFF9C27B0), played?.length ?? 0,
        (r) => r.read(mediaRepositoryProvider).getRecentlyPlayed(limit: 100)),
  ];
}

class _SmartPlaylistTile extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color color;
  final int songCount;
  final VoidCallback onTap;

  const _SmartPlaylistTile({
    required this.title, required this.icon, required this.color,
    required this.songCount, required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      leading: Container(
        width: 56, height: 56,
        decoration: BoxDecoration(
          color: color.withOpacity(0.15), borderRadius: BorderRadius.circular(8),
        ),
        child: Center(child: Icon(icon, color: color, size: 28)),
      ),
      title: Text(title, style: AppTextStyles.bodyLarge),
      subtitle: Text('$songCount songs', style: AppTextStyles.bodySmallSecondary),
      onTap: onTap,
    );
  }
}
