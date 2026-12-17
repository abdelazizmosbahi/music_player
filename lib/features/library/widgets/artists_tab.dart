import 'package:flutter/material.dart';
import '../../../services/app_features.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared_widgets/letter_bar.dart';
import '../../../shared_widgets/alphabet_song_list.dart' show sectionLetter;
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../providers/media_provider.dart';
import '../artist_detail_screen.dart';
import '../../../data/models/song.dart';
import '../../../shared_widgets/song_selection.dart';
import '../../../shared_widgets/artist_avatar.dart';

class ArtistsTab extends ConsumerWidget {
  const ArtistsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artistsAsync = ref.watch(allArtistsProvider);
    final filter = ref.watch(featureProvider(Feature.artistFilters))
        ? ref.watch(artistFilterProvider)
        : ArtistSongFilter.all;
    final library = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    final sel = ref.watch(songSelectionProvider('tab_artists'));
    // The artist's songs that match the chosen filter (what selecting picks).
    List<Song> songsOf(String name) => artistSongGroups(library, name)[filter]!;

    return artistsAsync.when(
      data: (allArtists) {
        if (allArtists.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.person_rounded, size: 48, color: AppColors.textTertiary.withOpacity(0.5)),
                const SizedBox(height: 12),
                Text('No artists found', style: AppTextStyles.bodyMediumSecondary),
              ],
            ),
          );
        }

        final counts = ref.watch(artistFilterCountsProvider);
        int countOf(String name, ArtistSongFilter f) => counts[name.toLowerCase()]?[f] ?? 0;
        // Only artists that have songs of the chosen kind.
        final artists = filter == ArtistSongFilter.all || library.isEmpty
            ? allArtists
            : allArtists.where((a) => countOf(a.name, filter) > 0).toList();
        final totals = {
          for (final f in ArtistSongFilter.values)
            f: f == ArtistSongFilter.all
                ? allArtists.length
                : allArtists.where((a) => countOf(a.name, f) > 0).length,
        };

        return SongPickArea(
          selection: sel,
          pool: library,
          child: LetterBarScope(
          // Item 0 is the filter chips row; it takes the first artist's letter.
          itemLetters: [
            if (artists.isNotEmpty) sectionLetter(artists.first.name),
            for (final a in artists) sectionLetter(a.name),
          ],
          top: 56,
          builder: (context, controller) => ListView.builder(
          controller: controller,
          padding: const EdgeInsets.only(bottom: 160),
          itemCount: artists.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ArtistFilterChips(counts: totals, padding: const EdgeInsets.fromLTRB(16, 8, 8, 4)),
                  if (artists.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text('No artists match this filter',
                          textAlign: TextAlign.center, style: AppTextStyles.bodyMediumSecondary),
                    ),
                ],
              );
            }
            final artist = artists[i - 1];
            final n = library.isEmpty ? artist.songCount : countOf(artist.name, filter);
            final label = switch (filter) {
              ArtistSongFilter.all => '$n songs',
              ArtistSongFilter.solo => '$n solo songs',
              ArtistSongFilter.withFeatures => '$n songs with features',
              ArtistSongFilter.featuredOn => 'Featured on $n songs',
            };
            // Only computed while selecting (visible rows only).
            final picked = sel.active && sel.groupPicked(songsOf(artist.name));
            return ListTile(
              tileColor: picked ? AppColors.accent.withValues(alpha: 0.12) : null,
              contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              leading: ArtistAvatar(name: artist.name, size: 56),
              trailing: sel.active ? selectionTick(picked) : null,
              onLongPress: () => sel.toggleGroup(songsOf(artist.name)),
              title: Text(artist.name, style: AppTextStyles.bodyLarge,
                maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                filter == ArtistSongFilter.all ? '$label · ${artist.albums.length} albums' : label,
                style: AppTextStyles.bodySmallSecondary),
              onTap: () {
                if (sel.active) {
                  sel.toggleGroup(songsOf(artist.name));
                  return;
                }
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => ArtistDetailScreen(artist: artist)),
                );
              },
            );
          },
          ),
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator(color: AppColors.accent)),
      error: (e, _) => Center(child: Text('Error loading artists', style: AppTextStyles.bodyMediumSecondary)),
    );
  }
}
