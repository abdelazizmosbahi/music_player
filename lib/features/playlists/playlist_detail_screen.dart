import 'package:flutter/material.dart';
import '../../core/utils/plural.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/playlist.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../shared_widgets/alphabet_song_list.dart';
import '../../shared_widgets/song_selection.dart';
import 'playlist_cover.dart';

const _kHeader = 250.0;

class PlaylistDetailScreen extends ConsumerStatefulWidget {
  final Playlist playlist;

  const PlaylistDetailScreen({super.key, required this.playlist});

  @override
  ConsumerState<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen> {
  List<Song> _songs = []; // playlist order
  List<Song> _shown = [];
  bool _loading = true;
  bool _az = true; // A–Z (with letter bar) or the order songs were added
  late Playlist _playlist = widget.playlist;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _az = p.getBool('playlist_sort_az') ?? true);
      _apply();
    });
    _loadSongs();
  }

  Future<void> _loadSongs() async {
    final repo = ref.read(playlistRepositoryProvider);
    final songs = await repo.getPlaylistSongs(_playlist.id);
    if (!mounted) return;
    setState(() {
      _songs = songs;
      _playlist = _playlist.copyWith(songIds: [for (final s in songs) s.id]);
      _loading = false;
    });
    _apply();
  }

  void _apply() => setState(() => _shown = _az ? sortByTitle(_songs) : List.of(_songs));

  Future<void> _remove(List<Song> songs) async {
    final repo = ref.read(playlistRepositoryProvider);
    for (final s in songs) {
      await repo.removeSongFromPlaylist(_playlist.id, s.id);
    }
    ref.invalidate(playlistsProvider);
    await _loadSongs();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(
      content: GestureDetector(
        onTap: messenger.hideCurrentSnackBar,
        child: Text(songs.length == 1 ? 'Removed "${songs.first.title}"' : 'Removed ${songCountLabel(songs.length)}'),
      ),
      persist: false,
      duration: const Duration(seconds: 5),
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          for (final s in songs) {
            await repo.addSongToPlaylist(_playlist.id, s.id);
          }
          ref.invalidate(playlistsProvider);
          _loadSongs();
        },
      ),
    ));
  }

  Future<void> _rename() async {
    final c = TextEditingController(text: _playlist.name);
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
    if (name == null || name.isEmpty) return;
    await ref.read(playlistRepositoryProvider).updatePlaylist(_playlist.id, name: name);
    ref.invalidate(playlistsProvider);
    setState(() => _playlist = _playlist.copyWith(name: name));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: AppColors.card,
        title: Text('Delete "${_playlist.name}"?'),
        content: const Text('Only the playlist is deleted, your songs stay on the phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(playlistRepositoryProvider).deletePlaylist(_playlist.id);
    await resetPlaylistCover(ref, _playlist.id);
    ref.invalidate(playlistsProvider);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _onMenu(String v, SongSelection sel) async {
    switch (v) {
      case 'select':
        sel.start();
      case 'sort':
        final p = await SharedPreferences.getInstance();
        _az = !_az;
        await p.setBool('playlist_sort_az', _az);
        _apply();
      case 'rename':
        await _rename();
      case 'cover':
        await pickPlaylistCover(ref, _playlist.id);
      case 'resetCover':
        await resetPlaylistCover(ref, _playlist.id);
      case 'delete':
        await _delete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final sel = ref.watch(songSelectionProvider('playlist_${_playlist.id}'));
    ref.listen(allSongsProvider, (_, __) => _loadSongs()); // library changed
    final audio = ref.read(audioServiceProvider);
    final current = ref.watch(currentSongProvider).valueOrNull;
    final hasCustomCover = ref.watch(playlistCoverProvider(_playlist.id)).valueOrNull != null;

    return PopScope(
      canPop: !sel.active,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) sel.clear();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        bottomNavigationBar: SelectionBottomBar(selection: sel, songs: _shown, onRemove: _remove),
        appBar: AppBar(
          backgroundColor: AppColors.background,
          title: Text(_playlist.name, style: AppTextStyles.headingSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            if (_songs.isNotEmpty) SelectButton(sel),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded),
              color: AppColors.card,
              onSelected: (v) => _onMenu(v, sel),
              itemBuilder: (_) => [
                if (_songs.isNotEmpty)
                  const PopupMenuItem(value: 'select', child: ListTile(leading: Icon(Icons.checklist_rounded), title: Text('Select songs'))),
                PopupMenuItem(
                  value: 'sort',
                  child: ListTile(
                    leading: const Icon(Icons.sort_rounded),
                    title: Text(_az ? 'Sort: order added' : 'Sort: A–Z'),
                  ),
                ),
                const PopupMenuItem(value: 'rename', child: ListTile(leading: Icon(Icons.edit_rounded), title: Text('Rename'))),
                const PopupMenuItem(value: 'cover', child: ListTile(leading: Icon(Icons.image_rounded), title: Text('Change cover'))),
                if (hasCustomCover)
                  const PopupMenuItem(
                      value: 'resetCover', child: ListTile(leading: Icon(Icons.grid_view_rounded), title: Text('Automatic cover'))),
                const PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    leading: Icon(Icons.delete_rounded, color: AppColors.error),
                    title: Text('Delete playlist', style: TextStyle(color: AppColors.error)),
                  ),
                ),
              ],
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
            : _songs.isEmpty
                ? Column(children: [SizedBox(height: _kHeader, child: _header()), Expanded(child: _empty())])
                : AlphabetSongList(
                    songs: _shown,
                    letters: _az,
                    selection: sel,
                    currentId: current?.id,
                    header: _header(),
                    headerExtent: _kHeader,
                    onRefresh: _loadSongs,
                    onPlay: (s) => audio.playSong(s, fromList: _shown),
                    trailing: (s) => IconButton(
                      tooltip: 'Remove from playlist',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _remove([s]),
                      icon: const Icon(Icons.remove_circle_outline_rounded, color: AppColors.textTertiary, size: 22),
                    ),
                  ),
      ),
    );
  }

  Widget _header() {
    final audio = ref.read(audioServiceProvider);
    final total = _songs.fold<Duration>(Duration.zero, (a, s) => a + s.duration);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.accent.withValues(alpha: 0.22), AppColors.background],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        children: [
          GestureDetector(
            onTap: () => pickPlaylistCover(ref, _playlist.id),
            child: PlaylistCover(playlist: _playlist, size: 150, radius: 12),
          ),
          const SizedBox(height: 10),
          Text(
            '${_songs.length} songs · ${total.inHours > 0 ? '${total.inHours} h ' : ''}${total.inMinutes.remainder(60)} min',
            style: AppTextStyles.bodySmallSecondary,
          ),
          const Spacer(),
          if (_songs.isNotEmpty)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => audio.playAll([..._shown]..shuffle()),
                    icon: const Icon(Icons.shuffle_rounded),
                    label: const Text('Shuffle'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: AppColors.accent, foregroundColor: Colors.black),
                    onPressed: () => audio.playAll(_shown),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Play'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _empty() => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.music_off_rounded, size: 56, color: AppColors.textTertiary.withValues(alpha: 0.5)),
            const SizedBox(height: 12),
            Text('No songs yet', style: AppTextStyles.headingSmall.copyWith(color: AppColors.textSecondary)),
            const SizedBox(height: 6),
            Text('Long-press songs anywhere in your library\nand tap "Add to playlist".',
                style: AppTextStyles.bodySmallSecondary, textAlign: TextAlign.center),
          ],
        ),
      );
}
