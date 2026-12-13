import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text_styles.dart';
import '../data/models/song.dart';
import '../features/playlists/add_to_playlist_sheet.dart';
import '../providers/media_provider.dart';
import 'mini_player.dart';

/// Multi-select state for one song list screen.
class SongSelection extends ChangeNotifier {
  final Set<String> ids = {};
  bool active = false;

  void start() {
    active = true;
    notifyListeners();
  }

  void toggle(Song s) {
    active = true;
    if (!ids.remove(s.id)) ids.add(s.id);
    notifyListeners();
  }

  void toggleAll(List<Song> songs) {
    if (ids.length == songs.length) {
      ids.clear();
    } else {
      ids.addAll(songs.map((s) => s.id));
    }
    notifyListeners();
  }

  void clear() {
    active = false;
    ids.clear();
    notifyListeners();
  }

  List<Song> picked(List<Song> songs) => songs.where((s) => ids.contains(s.id)).toList();
}

/// One selection per screen (keyed, e.g. 'album_123'); disposed with the screen.
final songSelectionProvider =
    ChangeNotifierProvider.autoDispose.family<SongSelection, String>((ref, key) => SongSelection());

/// Tick circle shown at the start of each row while selecting.
Widget selectionTick(bool selected) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 150),
      child: Icon(
        selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
        key: ValueKey(selected),
        color: selected ? AppColors.accent : AppColors.textTertiary,
        size: 26,
      ),
    );

/// "Select" button for app bars.
class SelectButton extends StatelessWidget {
  final SongSelection selection;
  const SelectButton(this.selection, {super.key});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Select songs',
        onPressed: selection.start,
        icon: const Icon(Icons.checklist_rounded),
      );
}

/// Bottom bar: the mini player normally, the selection actions while selecting.
class SelectionBottomBar extends ConsumerWidget {
  final SongSelection selection;
  final List<Song> songs;

  /// Shown only inside a playlist: removes the picked songs from it
  /// (the files themselves are never deleted).
  final Future<void> Function(List<Song> picked)? onRemove;
  const SelectionBottomBar({super.key, required this.selection, required this.songs, this.onRemove});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!selection.active) return const SafeArea(top: false, child: MiniPlayer());
    final audio = ref.read(audioServiceProvider);
    final picked = selection.picked(songs);
    final none = picked.isEmpty;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12)],
        ),
        child: Row(
          children: [
            IconButton(onPressed: selection.clear, icon: const Icon(Icons.close_rounded)),
            Text('${picked.length} selected', style: AppTextStyles.labelLarge),
            const Spacer(),
            IconButton(
              tooltip: 'Select all',
              onPressed: () => selection.toggleAll(songs),
              icon: const Icon(Icons.select_all_rounded),
            ),
            IconButton(
              tooltip: 'Play',
              onPressed: none
                  ? null
                  : () {
                      audio.playAll(picked);
                      selection.clear();
                    },
              icon: const Icon(Icons.play_arrow_rounded),
            ),
            IconButton(
              tooltip: 'Add to queue',
              onPressed: none
                  ? null
                  : () {
                      for (final s in picked) {
                        audio.addToQueue(s);
                      }
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text('Added ${picked.length} songs to the queue')));
                      selection.clear();
                    },
              icon: const Icon(Icons.queue_music_rounded),
            ),
            IconButton(
              tooltip: 'Add to playlist',
              onPressed: none
                  ? null
                  : () async {
                      if (await showAddToPlaylistSheet(context, ref, picked)) selection.clear();
                    },
              icon: const Icon(Icons.playlist_add_rounded, color: AppColors.accent),
            ),
            if (onRemove != null)
              IconButton(
                tooltip: 'Remove from playlist',
                onPressed: none
                    ? null
                    : () async {
                        await onRemove!(picked);
                        selection.clear();
                      },
                icon: const Icon(Icons.playlist_remove_rounded, color: AppColors.error),
              ),
          ],
        ),
      ),
    );
  }
}
