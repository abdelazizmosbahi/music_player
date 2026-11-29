import '../playlists/add_to_playlist_sheet.dart';
import '../../shared_widgets/mini_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../shared_widgets/song_tile.dart';
import '../../shared_widgets/song_selection.dart';

/// Simple full-screen list of songs (Liked Songs, Recently Added, …).
class SongListScreen extends ConsumerStatefulWidget {
  final String title;
  final IconData icon;
  final Color color;
  final Future<List<Song>> Function(WidgetRef ref) load;

  const SongListScreen({
    super.key,
    required this.title,
    required this.icon,
    required this.color,
    required this.load,
  });

  @override
  ConsumerState<SongListScreen> createState() => _SongListScreenState();
}

class _SongListScreenState extends ConsumerState<SongListScreen> {
  List<Song>? _songs;

  @override
  void initState() {
    super.initState();
    widget.load(ref).then((s) {
      if (mounted) setState(() => _songs = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final songs = _songs;
    final audio = ref.read(audioServiceProvider);
    final current = ref.watch(currentSongProvider).valueOrNull;
    final sel = ref.watch(songSelectionProvider('list_${widget.title}'));

    return PopScope(
      canPop: !sel.active,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) sel.clear();
      },
      child: Scaffold(
      bottomNavigationBar: SelectionBottomBar(selection: sel, songs: songs ?? const []),
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(widget.title, style: AppTextStyles.headingSmall),
        actions: [
          if (songs != null && songs.isNotEmpty) ...[
            SelectButton(sel),
            IconButton(
              tooltip: 'Shuffle',
              onPressed: () {
                final shuffled = [...songs]..shuffle();
                audio.playAll(shuffled);
              },
              icon: const Icon(Icons.shuffle_rounded),
            ),
            IconButton(
              tooltip: 'Play all',
              onPressed: () => audio.playAll(songs),
              icon: Icon(Icons.play_circle_filled_rounded, color: widget.color, size: 32),
            ),
          ],
        ],
      ),
      body: songs == null
          ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
          : songs.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(widget.icon, size: 56, color: widget.color.withValues(alpha: 0.6)),
                      const SizedBox(height: 12),
                      Text('Nothing here yet', style: AppTextStyles.bodyMediumSecondary),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 140),
                  itemCount: songs.length,
                  itemBuilder: (_, i) => SongTile(
                    song: songs[i],
                    animate: false,
                    leading: sel.active ? selectionTick(sel.ids.contains(songs[i].id)) : null,
                    onLongPress: () => sel.toggle(songs[i]),
                    isPlaying: current?.id == songs[i].id,
                    onTap: () => sel.active ? sel.toggle(songs[i]) : audio.playSong(songs[i], fromList: songs),
                  ),
                ),
    ),
    );
  }
}
