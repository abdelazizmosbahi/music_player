import 'package:flutter/material.dart';
import '../../../core/utils/plural.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../data/models/album.dart';
import '../../../data/models/artist.dart';
import '../../../data/models/playlist.dart';
import '../../../data/models/song.dart';
import '../../../providers/media_provider.dart';
import '../../../shared_widgets/album_art_display.dart';
import '../../../shared_widgets/artist_avatar.dart';
import '../../../shared_widgets/song_tile.dart';
import '../../home/song_list_screen.dart';
import '../../../shared_widgets/song_selection.dart';
import '../../playlists/playlist_detail_screen.dart';
import '../album_detail_screen.dart';
import '../artist_detail_screen.dart';
import 'folders_tab.dart';
import 'genres_tab.dart';

/// Results for the Library search box. Only the kind of the tab the search
/// was opened from: Songs → songs, Albums → albums, Artists → artists…
class LibrarySearchResults extends ConsumerWidget {
  final String query;

  /// Library tab: 0 songs, 1 albums, 2 artists, 3 playlists, 4 folders, 5 genres.
  final int tab;
  const LibrarySearchResults({super.key, required this.query, this.tab = 0});

  static const _kinds = ['songs', 'albums', 'artists', 'playlists', 'folders', 'genres'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return Center(
        child: Text('Search ${_kinds[tab]}',
            style: AppTextStyles.bodyMediumSecondary, textAlign: TextAlign.center),
      );
    }
    bool has(String s) => s.toLowerCase().contains(q);

    final songs = tab != 0
        ? const <Song>[]
        : (ref.watch(allSongsProvider).valueOrNull ?? const <Song>[])
            .where((s) => has(s.title) || has(s.artist) || has(s.album))
            .toList();
    final artists = tab != 2
        ? const <Artist>[]
        : ((ref.watch(allArtistsProvider).valueOrNull as List<Artist>?) ?? const <Artist>[])
            .where((a) => has(a.name))
            .toList();
    final albums = tab != 1
        ? const <Album>[]
        : ((ref.watch(allAlbumsProvider).valueOrNull as List<Album>?) ?? const <Album>[])
            .where((a) => has(a.title) || has(a.artist))
            .toList();
    final playlists = tab != 3
        ? const <Playlist>[]
        : ((ref.watch(playlistsProvider).valueOrNull as List?) ?? const [])
            .cast<Playlist>()
            .where((p) => has(p.name))
            .toList();
    final genres = tab != 5
        ? const <Genre>[]
        : (ref.watch(genresProvider).valueOrNull ?? const <Genre>[])
            .where((g) => !g.unknown && has(g.name))
            .toList();
    final folders = <FolderNode>[];
    void walk(FolderNode n) {
      for (final c in n.children.values) {
        if (has(c.name)) folders.add(c);
        walk(c);
      }
    }

    final tree = tab == 4 ? ref.watch(folderTreeProvider).valueOrNull : null;
    if (tree != null) walk(tree);

    if (songs.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty && folders.isEmpty && genres.isEmpty) {
      return Center(child: Text('No results for "$query"', style: AppTextStyles.bodyMediumSecondary));
    }

    Widget title(String t, int n) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          child: Text('$t · $n', style: AppTextStyles.headingSmall),
        );

    // Multi-select: long-press songs or whole albums, then play / queue /
    // add them all to a playlist (quick playlist) from the bar at the bottom.
    final sel = ref.watch(songSelectionProvider('library_search'));
    final pool = <Song>[...songs, for (final a in albums) ...a.songs];
    final selecting = sel.active;
    bool albumPicked(Album a) => sel.groupPicked(a.songs);
    void toggleAlbum(Album a) => sel.toggleGroup(a.songs);

    return Stack(
      children: [
        ListView(
      padding: const EdgeInsets.only(bottom: 160),
      children: [
        if (artists.isNotEmpty) ...[
          title('Artists', artists.length),
          for (final a in artists)
            ListTile(
              leading: ArtistAvatar(name: a.name, size: 50),
              title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(songCountLabel(a.songCount), style: AppTextStyles.bodySmallSecondary),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => ArtistDetailScreen(artist: a)),
              ),
            ),
        ],
        if (albums.isNotEmpty) ...[
          title('Albums', albums.length),
          for (final a in albums)
            ListTile(
              tileColor: albumPicked(a) ? AppColors.accent.withValues(alpha: 0.12) : null,
              onLongPress: () => toggleAlbum(a),
              trailing: selecting ? selectionTick(albumPicked(a)) : null,
              leading: AlbumArtDisplay(
                key: ValueKey('album_${a.id}'),
                songId: int.tryParse(a.coverSong?.id ?? ''),
                artPath: a.albumArtPath,
                title: a.title,
                size: 50,
                borderRadius: 8,
                showShadow: false,
              ),
              title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${a.artist} · ${songCountLabel(a.songCount)}', style: AppTextStyles.bodySmallSecondary),
              onTap: () => selecting
                  ? toggleAlbum(a)
                  : Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => AlbumDetailScreen(album: a)),
                    ),
            ),
        ],
        if (playlists.isNotEmpty) ...[
          title('Playlists', playlists.length),
          for (final p in playlists)
            ListTile(
              leading: Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.queue_music_rounded, color: AppColors.accent),
              ),
              title: Text(p.name),
              subtitle: Text(songCountLabel(p.songIds.length), style: AppTextStyles.bodySmallSecondary),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => PlaylistDetailScreen(playlist: p)),
              ),
            ),
        ],
        if (genres.isNotEmpty) ...[
          title('Genres', genres.length),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final g in genres)
                  ActionChip(
                    avatar: CircleAvatar(backgroundColor: genreColor(g.name), radius: 6),
                    label: Text('${g.name} · ${g.songs.length}'),
                    onPressed: () => openGenre(context, g),
                  ),
              ],
            ),
          ),
        ],
        if (folders.isNotEmpty) ...[
          title('Folders', folders.length),
          for (final f in folders)
            ListTile(
              leading: const SizedBox(width: 50, child: Icon(Icons.folder_rounded, color: AppColors.accent)),
              title: Text(f.name),
              subtitle: Text(songCountLabel(f.totalSongs), style: AppTextStyles.bodySmallSecondary),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => SongListScreen(
                  title: f.name,
                  alphabetical: true,
                  icon: Icons.folder_rounded,
                  color: AppColors.accent,
                  load: (_) async => f.allSongs,
                ),
              )),
            ),
        ],
        if (songs.isNotEmpty) ...[
          title('Songs', songs.length),
          for (final s in songs)
            ColoredBox(
              color: sel.ids.contains(s.id) ? AppColors.accent.withValues(alpha: 0.12) : Colors.transparent,
              child: SongTile(
                song: s,
                leading: selecting ? selectionTick(sel.ids.contains(s.id)) : null,
                onTap: () => selecting ? sel.toggle(s) : ref.read(audioServiceProvider).playSong(s, fromList: songs),
                onLongPress: () => sel.toggle(s),
              ),
            ),
        ],
      ],
        ),
        if (selecting)
          Positioned(
            left: 0,
            right: 0,
            bottom: 80, // above the app's mini player / navigation
            child: SelectionBottomBar(selection: sel, songs: pool),
          ),
        if (!selecting && (songs.isNotEmpty || albums.isNotEmpty))
          Positioned(
            right: 16,
            bottom: 150,
            child: FloatingActionButton.small(
              heroTag: 'search_select',
              tooltip: 'Select songs',
              backgroundColor: AppColors.card,
              onPressed: sel.start,
              child: const Icon(Icons.checklist_rounded, color: AppColors.accent),
            ),
          ),
      ],
    );
  }
}
