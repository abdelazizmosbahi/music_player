import 'package:flutter/material.dart';
import '../../services/app_features.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/artist.dart';
import '../../data/models/artist_credits.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../shared_widgets/song_tile.dart';
import '../../shared_widgets/song_selection.dart';
import '../../shared_widgets/artist_avatar.dart';
import '../../services/custom_artist_photos.dart';
import 'package:file_picker/file_picker.dart';

enum ArtistSongFilter {
  all('All'),
  solo('Solo'),
  withFeatures('With features'),
  featuredOn('Featured on');

  final String label;
  const ArtistSongFilter(this.label);
}

/// Song filter shared by the Artists library tab and the artist pages.
final artistFilterProvider = StateProvider<ArtistSongFilter>((ref) => ArtistSongFilter.all);

/// Splits the library into one artist's song groups.
Map<ArtistSongFilter, List<Song>> artistSongGroups(List<Song> library, String name) {
  final solo = <Song>[], withFeat = <Song>[], featuredOn = <Song>[];
  for (final s in library) {
    final c = ArtistCredits.of(s);
    if (c.isMain(name)) {
      (c.hasFeatures ? withFeat : solo).add(s);
    } else if (c.isFeatured(name)) {
      featuredOn.add(s);
    }
  }
  return {
    ArtistSongFilter.all: [...solo, ...withFeat, ...featuredOn],
    ArtistSongFilter.solo: solo,
    ArtistSongFilter.withFeatures: withFeat,
    ArtistSongFilter.featuredOn: featuredOn,
  };
}

/// Song counts per filter for EVERY artist in one pass (lower-cased names).
Map<String, Map<ArtistSongFilter, int>> artistFilterCounts(List<Song> library) {
  final out = <String, Map<ArtistSongFilter, int>>{};
  void add(String name, ArtistSongFilter f) {
    final m = out.putIfAbsent(name.toLowerCase(), () => {for (final f in ArtistSongFilter.values) f: 0});
    m[f] = m[f]! + 1;
    m[ArtistSongFilter.all] = m[ArtistSongFilter.all]! + 1;
  }
  for (final s in library) {
    final c = ArtistCredits.of(s);
    add(c.main, c.hasFeatures ? ArtistSongFilter.withFeatures : ArtistSongFilter.solo);
    for (final f in c.featured) {
      add(f, ArtistSongFilter.featuredOn);
    }
  }
  return out;
}

/// [artistFilterCounts] for the whole library, computed once per library change.
final artistFilterCountsProvider = Provider<Map<String, Map<ArtistSongFilter, int>>>((ref) {
  final songs = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
  return artistFilterCounts(songs);
});

/// Row of filter chips (All · Solo · With features · Featured on).
class ArtistFilterChips extends ConsumerWidget {
  /// Count shown on each chip (hidden when null).
  final Map<ArtistSongFilter, int>? counts;
  final EdgeInsets padding;
  const ArtistFilterChips({super.key, this.counts, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(artistFilterProvider);
    if (!ref.watch(featureProvider(Feature.artistFilters))) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(
        children: [
          for (final f in ArtistSongFilter.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(counts == null ? f.label : '${f.label} · ${counts![f] ?? 0}'),
                selected: current == f,
                showCheckmark: false,
                selectedColor: AppColors.accent,
                labelStyle: TextStyle(
                  color: current == f ? Colors.black : AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
                onSelected: (_) => ref.read(artistFilterProvider.notifier).state = f,
              ),
            ),
        ],
      ),
    );
  }
}

class ArtistDetailScreen extends ConsumerStatefulWidget {
  final Artist artist;

  const ArtistDetailScreen({super.key, required this.artist});

  @override
  ConsumerState<ArtistDetailScreen> createState() => _ArtistDetailScreenState();
}

class _ArtistDetailScreenState extends ConsumerState<ArtistDetailScreen> {
  Artist get artist => widget.artist;

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(allSongsProvider).valueOrNull ?? artist.songs;
    final groups = artistSongGroups(library, artist.name);
    final filter = ref.watch(featureProvider(Feature.artistFilters))
        ? ref.watch(artistFilterProvider)
        : ArtistSongFilter.all;
    final songs = groups[filter]!;
    final sel = ref.watch(songSelectionProvider('artist_${artist.id}'));
    return PopScope(
      canPop: !sel.active,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) sel.clear(); // Back leaves select mode first
      },
      child: Scaffold(
      // Mini-player normally; selection actions while selecting.
      bottomNavigationBar: SelectionBottomBar(selection: sel, songs: songs),
      backgroundColor: AppColors.background,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 240,
            pinned: true,
            backgroundColor: AppColors.background,
            flexibleSpace: FlexibleSpaceBar(
              background: _buildHeader(),
              titlePadding: const EdgeInsets.only(left: 16, bottom: 16),
              title: Text(artist.name, style: AppTextStyles.headingMedium,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            actions: [
              SelectButton(sel),
              IconButton(
                onPressed: () => ref.read(audioServiceProvider).playPlaylist(songs),
                icon: const Icon(Icons.shuffle_rounded),
              ),
              IconButton(
                onPressed: () => ref.read(audioServiceProvider).playAll(songs),
                icon: const Icon(Icons.play_circle_filled_rounded),
              ),
              IconButton(
                tooltip: 'Artist photo',
                onPressed: () => _photoOptions(context),
                icon: const Icon(Icons.add_a_photo_outlined),
              ),
            ],
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  _buildStat('${groups[ArtistSongFilter.solo]!.length + groups[ArtistSongFilter.withFeatures]!.length}', 'Songs'),
                  const SizedBox(width: 24),
                  _buildStat('${groups[ArtistSongFilter.featuredOn]!.length}', 'Features'),
                  const SizedBox(width: 24),
                  _buildStat('${artist.albums.length}', 'Albums'),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
              child: ArtistFilterChips(counts: {for (final e in groups.entries) e.key: e.value.length}),
            ),
          ),
          if (songs.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  switch (filter) {
                    ArtistSongFilter.solo => 'No solo songs',
                    ArtistSongFilter.withFeatures => 'No songs with featured artists',
                    ArtistSongFilter.featuredOn => "${artist.name} isn't featured on any song",
                    ArtistSongFilter.all => 'No songs',
                  },
                  textAlign: TextAlign.center,
                  style: AppTextStyles.bodyMediumSecondary,
                ),
              ),
            ),
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                return SongTile(
                  song: songs[index],
                  onLongPress: () => sel.toggle(songs[index]),
                  leading: sel.active ? selectionTick(sel.ids.contains(songs[index].id)) : null,
                  animate: false,
                  index: index,
                  showIndex: false,
                  onTap: () {
                    if (sel.active) {
                      sel.toggle(songs[index]);
                      return;
                    }
                    ref.read(audioServiceProvider).playSong(songs[index], fromList: songs);
                  },
                );
              },
              childCount: songs.length,
            ),
          ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 100)),
        ],
      ),
    ),
    );
  }

  Widget _buildHeader() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [AppColors.accent.withOpacity(0.25), AppColors.background],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.only(top: 60),
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 30, offset: const Offset(0, 12))],
            ),
            child: GestureDetector(
              onTap: () => _photoOptions(context),
              child: ArtistAvatar(name: artist.name, size: 150),
            ),
          ),
        ),
      ),
    );
  }

  /// Pick your own photo for the artist (or go back to the downloaded one).
  Future<void> _photoOptions(BuildContext context) async {
    final name = widget.artist.name;
    final hasCustom = CustomArtistPhotos.of(name) != null;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: AppColors.accent),
              title: Text(hasCustom ? 'Change artist photo' : 'Choose artist photo'),
              subtitle: const Text('From your gallery or files'),
              onTap: () => Navigator.pop(c, 'pick'),
            ),
            if (hasCustom)
              ListTile(
                leading: const Icon(Icons.restore_rounded),
                title: const Text('Remove my photo'),
                subtitle: const Text('Back to the downloaded photo (if there is one)'),
                onTap: () => Navigator.pop(c, 'remove'),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (choice == 'remove') {
        await CustomArtistPhotos.remove(name);
        messenger.showSnackBar(const SnackBar(content: Text('Artist photo removed')));
        return;
      }
      final res = await FilePicker.platform.pickFiles(type: FileType.image, compressionQuality: 0);
      final path = res?.files.single.path;
      if (path == null) return;
      await CustomArtistPhotos.set(name, path);
      messenger.showSnackBar(SnackBar(content: Text('Photo set for $name')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text("Couldn't change the photo: $e")));
    }
  }

  Widget _buildStat(String value, String label) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: AppTextStyles.headingMedium),
        Text(label, style: AppTextStyles.bodySmallSecondary),
      ],
    );
  }
}
