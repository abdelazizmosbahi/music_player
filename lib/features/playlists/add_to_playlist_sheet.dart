import 'package:flutter/material.dart';
import '../../core/utils/plural.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';

/// Adds one or many songs to an existing playlist, or a new one.
Future<bool> showAddToPlaylistSheet(BuildContext context, WidgetRef ref, List<Song> songs) async {
  if (songs.isEmpty) return false;
  final messenger = ScaffoldMessenger.of(context);
  final added = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.card,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => _AddToPlaylistSheet(songs: songs),
  );
  if (added != null) {
    ref.invalidate(playlistsProvider);
    messenger.showSnackBar(SnackBar(
      content: Text('Added ${songs.length == 1 ? '"${songs.first.title}"' : songCountLabel(songs.length)} to $added'),
    ));
    return true;
  }
  return false;
}

class _AddToPlaylistSheet extends ConsumerStatefulWidget {
  final List<Song> songs;
  const _AddToPlaylistSheet({required this.songs});

  @override
  ConsumerState<_AddToPlaylistSheet> createState() => _AddToPlaylistSheetState();
}

class _AddToPlaylistSheetState extends ConsumerState<_AddToPlaylistSheet> {
  bool _busy = false;

  Future<void> _addTo(String playlistId, String name) async {
    setState(() => _busy = true);
    final repo = ref.read(playlistRepositoryProvider);
    for (final s in widget.songs) {
      if (!await repo.isSongInPlaylist(playlistId, s.id)) {
        await repo.addSongToPlaylist(playlistId, s.id);
      }
    }
    if (mounted) Navigator.pop(context, name);
  }

  Future<void> _createAndAdd() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('New playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Playlist name'),
          onSubmitted: (v) => Navigator.pop(d, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, controller.text.trim()), child: const Text('Create')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final p = await ref.read(playlistRepositoryProvider).createPlaylist(name: name);
    await _addTo(p.id, name);
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(playlistsProvider).valueOrNull ?? const [];
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
              child: Text(
                widget.songs.length == 1 ? 'Add to playlist' : 'Add ${songCountLabel(widget.songs.length)} to playlist',
                style: AppTextStyles.headingSmall,
              ),
            ),
            ListTile(
              leading: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.add_rounded, color: Colors.black),
              ),
              title: const Text('New playlist'),
              onTap: _busy ? null : _createAndAdd,
            ),
            const Divider(height: 1, color: AppColors.divider),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: playlists.length,
                itemBuilder: (_, i) {
                  final p = playlists[i];
                  return ListTile(
                    leading: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(8)),
                      child: const Icon(Icons.queue_music_rounded, color: AppColors.textSecondary),
                    ),
                    title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(songCountLabel(p.songIds.length), style: AppTextStyles.bodySmallSecondary),
                    onTap: _busy ? null : () => _addTo(p.id, p.name),
                  );
                },
              ),
            ),
            if (_busy) const LinearProgressIndicator(color: AppColors.accent, minHeight: 2),
          ],
        ),
      ),
    );
  }
}
