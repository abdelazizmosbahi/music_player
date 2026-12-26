import '../collection/tracker_links.dart';
import '../collection/era_organizer.dart';
import 'fix_album_screen.dart';
import '../../services/task_queue.dart';
import '../../data/models/song.dart';
import '../../core/utils/plural.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import '../../services/song_file_actions.dart';
import '../playlists/add_to_playlist_sheet.dart';
import '../../shared_widgets/mini_player.dart';
import 'package:flutter/material.dart';
import '../../services/native_bridge.dart';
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
            flexibleSpace: LayoutBuilder(builder: (context, box) {
              // 1 = header open, 0 = folded into the bar. Open, the title has
              // the full width; folding, it moves between the back arrow and
              // the buttons, never under them.
              final top = MediaQuery.of(context).padding.top;
              final open = ((box.maxHeight - kToolbarHeight - top) / (280 - kToolbarHeight)).clamp(0.0, 1.0);
              return FlexibleSpaceBar(
                background: _buildHeader(context, ref),
                titlePadding: EdgeInsetsDirectional.only(
                    start: 16 + 40 * (1 - open), end: 16 + 184 * (1 - open), bottom: 16),
                title: Text(album.title, style: AppTextStyles.headingMedium,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              );
            }),
            actions: [
              SelectButton(sel),
              IconButton(
                tooltip: 'Shuffle',
                onPressed: () => ref.read(audioServiceProvider).playPlaylist(album.songs),
                icon: const Icon(Icons.shuffle_rounded),
              ),
              IconButton(
                tooltip: 'Play',
                onPressed: () => ref.read(audioServiceProvider).playAll(album.songs),
                icon: const Icon(Icons.play_circle_filled_rounded),
              ),
              PopupMenuButton<String>(
                tooltip: 'More',
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (v) {
                  switch (v) {
                    case 'edit':
                      _editAlbum(context, ref);
                    case 'fix':
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FixAlbumScreen(album: album)));
                    case 'cover':
                      _changeCover(context, ref);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_rounded), title: Text('Edit album info'))),
                  PopupMenuItem(value: 'fix', child: ListTile(leading: Icon(Icons.auto_fix_high_rounded), title: Text('Fix album from internet'))),
                  PopupMenuItem(value: 'cover', child: ListTile(leading: Icon(Icons.image_rounded), title: Text('Change album cover'))),
                ],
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
                  Text(songCountLabel(album.songCount), style: AppTextStyles.bodyMediumSecondary),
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
          // An era album ("Bizzle Era"): the leaks you don't have yet.
          if (EraOrganizer.eraOfFolder(album.title) case final era?) MissingLeaksSliver(era: era),
          const SliverPadding(padding: EdgeInsets.only(bottom: 100)),
        ],
      ),
    ),
    );
  }

  /// Edit the album's info (title, artist, year, genre) for all its songs.
  Future<void> _editAlbum(BuildContext context, WidgetRef ref) async {
    final songs = album.songs;
    if (songs.isEmpty) return;
    String common(String Function(Song s) f) {
      final v = f(songs.first);
      return songs.every((s) => f(s) == v) ? v : '';
    }

    final title = TextEditingController(text: album.title);
    final artist = TextEditingController(text: common((s) => s.artist));
    final year = TextEditingController(text: common((s) => s.year > 0 ? '${s.year}' : ''));
    final genre = TextEditingController(text: common((s) => s.genre));
    final mixedArtist = artist.text.isEmpty;
    InputDecoration deco(String label, {String? hint}) => InputDecoration(
          labelText: label,
          hintText: hint,
          filled: true,
          fillColor: AppColors.surface,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        );
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Edit album'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Changes apply to all ${songs.length} songs. Leave a field empty to keep each song\'s own value.',
                  style: AppTextStyles.bodySmallSecondary),
              const SizedBox(height: 14),
              TextField(controller: title, decoration: deco('Album title')),
              const SizedBox(height: 10),
              TextField(
                controller: artist,
                decoration: deco('Artist', hint: mixedArtist ? 'Several artists: keep each' : null),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: year,
                      keyboardType: TextInputType.number,
                      decoration: deco('Year', hint: 'e.g. 2016'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: genre, decoration: deco('Genre'))),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final t = title.text.trim(), a = artist.text.trim(), g = genre.text.trim();
    final y = int.tryParse(year.text.trim());
    Song edited(Song s) => s.copyWith(
          album: t.isNotEmpty ? t : s.album,
          artist: a.isNotEmpty ? a : s.artist,
          year: y ?? s.year,
          genre: g.isNotEmpty ? g : s.genre,
        );
    final todo = songs.where((s) {
      final u = edited(s);
      return u.album != s.album || u.artist != s.artist || u.year != s.year || u.genre != s.genre;
    }).toList();
    if (todo.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nothing to change')));
      return;
    }
    // Saved in the background: browse and play meanwhile.
    var inFiles = 0;
    // One Android dialog to allow changing all of them.
    if (!await NativeBridge.requestWrite([for (final x in todo) x.id])) return;
    TaskQueue.instance.run<Song>(
      'Saving album',
      todo,
      (s) async {
        if (await saveSongEdits(ref, s, edited(s)) == 'in the song file') inFiles++;
      },
      summary: (task) => 'Album info saved for ${songCountLabel(task.done - task.failed)}'
          '${inFiles < task.done - task.failed ? ' ($inFiles files updated, the rest in the app only)' : ''}',
    );
    if (t.isNotEmpty && t != album.title && context.mounted) Navigator.of(context).pop(); // renamed: back to the list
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
    var inFiles = 0;
    // One Android dialog to allow changing all of them.
    if (!await NativeBridge.requestWrite([for (final x in songs) x.id])) return;
    TaskQueue.instance.run<Song>(
      'Saving album cover',
      songs,
      (s) async {
        if (await saveSongEdits(ref, s, s, newArtSource: path) == 'in the song file') inFiles++;
      },
      summary: (task) => inFiles == songs.length
          ? 'Album cover changed for ${songCountLabel(songs.length)}'
          : 'Album cover changed in the app ($inFiles of ${songs.length} files updated)',
    );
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
