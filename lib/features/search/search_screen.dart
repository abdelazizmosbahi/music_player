import '../lyrics_find/lyrics_find.dart';
import '../../services/app_features.dart';
import '../../core/utils/plural.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/constants.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../shared_widgets/song_tile.dart';
import '../../shared_widgets/artist_avatar.dart';
import '../../shared_widgets/album_art_display.dart';
import '../../data/models/album.dart';
import '../../data/models/artist.dart';
import '../home/song_list_screen.dart';
import '../library/album_detail_screen.dart';
import '../library/artist_detail_screen.dart';
import '../library/library_screen.dart' show libraryTabProvider;
import '../main_navigation_shell.dart' show currentIndexProvider;

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _searchController = TextEditingController();
  final _focusNode = FocusNode();
  String _query = '';
  List<String> _recentSearches = [];

  @override
  void initState() {
    super.initState();
    _loadRecentSearches();
  }

  Future<void> _loadRecentSearches() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _recentSearches = prefs.getStringList(AppConstants.keyRecentSearches) ?? [];
    });
  }

  Future<void> _saveSearch(String query) async {
    if (query.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    _recentSearches.remove(query);
    _recentSearches.insert(0, query);
    if (_recentSearches.length > AppConstants.maxRecentSearches) {
      _recentSearches = _recentSearches.sublist(0, AppConstants.maxRecentSearches);
    }
    await prefs.setStringList(AppConstants.keyRecentSearches, _recentSearches);
    setState(() {});
  }

  @override
  void dispose() {
    _searchController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final searchResultsAsync = ref.watch(searchResultsProvider);

    return SafeArea(
      child: Column(
        children: [
          // Search Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: TextField(
              controller: _searchController,
              focusNode: _focusNode,
              onChanged: (value) {
                setState(() => _query = value);
                ref.read(searchQueryProvider.notifier).state = value;
              },
              onSubmitted: (value) => _saveSearch(value),
              style: AppTextStyles.bodyMedium,
              decoration: InputDecoration(
                hintText: 'Search songs, artists, albums...',
                hintStyle: AppTextStyles.bodyMedium.copyWith(
                  color: AppColors.textTertiary,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  color: AppColors.textTertiary,
                  size: 22,
                ),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                          ref.read(searchQueryProvider.notifier).state = '';
                        },
                        icon: const Icon(
                          Icons.close_rounded,
                          color: AppColors.textTertiary,
                          size: 20,
                        ),
                      )
                    : null,
                filled: true,
                fillColor: AppColors.card,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
            ),
          ),
          if (ref.watch(featureProvider(Feature.lyricsFind)))
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: TextButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => LyricsFindScreen(initial: _query.trim()))),
                  icon: const Icon(Icons.format_quote_rounded, size: 18),
                  label: Text(_query.trim().isEmpty ? 'Find a song by a line of its lyrics' : 'Search lyrics for "${_query.trim()}"'),
                ),
              ),
            ),

          // Content
          Expanded(
            child: _query.isEmpty
                ? _buildBrowseView()
                : _buildSearchResults(searchResultsAsync),
          ),
        ],
      ),
    );
  }

  Widget _buildBrowseView() {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      children: [
        // Recent Searches
        if (_recentSearches.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Recent Searches', style: AppTextStyles.headingSmall),
              TextButton(
                onPressed: () async {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.remove(AppConstants.keyRecentSearches);
                  setState(() => _recentSearches.clear());
                },
                child: Text(
                  'Clear',
                  style: AppTextStyles.labelMedium.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ..._recentSearches.map((search) {
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.history_rounded,
                color: AppColors.textTertiary,
                size: 20,
              ),
              title: Text(
                search,
                style: AppTextStyles.bodyMedium,
              ),
              trailing: const Icon(
                Icons.north_west,
                color: AppColors.textTertiary,
                size: 16,
              ),
              onTap: () {
                _searchController.text = search;
                setState(() => _query = search);
                ref.read(searchQueryProvider.notifier).state = search;
              },
            );
          }),
        ],

        const SizedBox(height: 24),
        Text('Browse Categories', style: AppTextStyles.headingSmall),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _CategoryChip(label: 'All Songs', onTap: () => _openLibraryTab(0)),
            _CategoryChip(label: 'Artists', onTap: () => _openLibraryTab(2)),
            _CategoryChip(label: 'Albums', onTap: () => _openLibraryTab(1)),
            _CategoryChip(label: 'Folders', onTap: () => _openLibraryTab(4)),
            _CategoryChip(
              label: 'Recently Added',
              onTap: () => _openList('Recently Added', Icons.access_time_rounded,
                  (ref) => ref.read(mediaRepositoryProvider).getRecentlyAdded(limit: 100)),
            ),
            _CategoryChip(
              label: 'Most Played',
              onTap: () => _openList('Most Played', Icons.trending_up_rounded,
                  (ref) => ref.read(mediaRepositoryProvider).getMostPlayed(limit: 100)),
            ),
          ],
        ),
      ],
    ).animate().fadeIn(duration: 300.ms);
  }

  void _openLibraryTab(int tab) {
    ref.read(libraryTabProvider.notifier).state = tab;
    ref.read(currentIndexProvider.notifier).state = 2;
  }

  void _openList(String title, IconData icon, Future<List<Song>> Function(WidgetRef) load) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SongListScreen(title: title, icon: icon, color: AppColors.accent, load: load),
    ));
  }

  Widget _sectionTitle(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
        child: Text(t, style: AppTextStyles.headingSmall),
      );

  Widget _buildSearchResults(AsyncValue<List<Song>> searchResultsAsync) {
    final q = _query.trim().toLowerCase();
    final artists = ((ref.watch(allArtistsProvider).valueOrNull as List<Artist>?) ?? const <Artist>[])
        .where((a) => a.name.toLowerCase().contains(q))
        .take(8)
        .toList();
    final albums = ((ref.watch(allAlbumsProvider).valueOrNull as List<Album>?) ?? const <Album>[])
        .where((a) => a.title.toLowerCase().contains(q) || a.artist.toLowerCase().contains(q))
        .take(10)
        .toList();
    return searchResultsAsync.when(
      data: (results) {
        if (results.isEmpty && artists.isEmpty && albums.isEmpty && _query.isNotEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.search_off_rounded,
                  size: 48,
                  color: AppColors.textTertiary.withOpacity(0.5),
                ),
                const SizedBox(height: 12),
                Text(
                  'No results for "$_query"',
                  style: AppTextStyles.bodyMediumSecondary,
                ),
              ],
            ),
          );
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 140),
          children: [
            if (artists.isNotEmpty) ...[
              _sectionTitle('Artists'),
              SizedBox(
                height: 118,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  itemCount: artists.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (_, i) => GestureDetector(
                    onTap: () {
                      _saveSearch(_query);
                      Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => ArtistDetailScreen(artist: artists[i]),
                      ));
                    },
                    child: SizedBox(
                      width: 84,
                      child: Column(
                        children: [
                          ArtistAvatar(name: artists[i].name, size: 80),
                          const SizedBox(height: 6),
                          Text(artists[i].name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: AppTextStyles.bodySmall),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (albums.isNotEmpty) ...[
              _sectionTitle('Albums'),
              for (final a in albums)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: AlbumArtDisplay(
                    key: ValueKey('album_${a.id}'),
                songId: int.tryParse(a.coverSong?.id ?? ''),
                artPath: a.albumArtPath,
                    title: a.title,
                    size: 52,
                    borderRadius: 8,
                    showShadow: false,
                  ),
                  title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${a.artist} · ${songCountLabel(a.songCount)}',
                      style: AppTextStyles.bodySmallSecondary, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () {
                    _saveSearch(_query);
                    Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => AlbumDetailScreen(album: a),
                    ));
                  },
                ),
            ],
            if (results.isNotEmpty) ...[
              _sectionTitle('Songs'),
              for (final s in results)
                SongTile(
                  song: s,
                  onTap: () {
                    ref.read(audioServiceProvider).playSong(s, fromList: results);
                    _saveSearch(_query);
                  },
                ),
            ],
          ],
        );
      },
      loading: () => const Center(
        child: CircularProgressIndicator(color: AppColors.accent),
      ),
      error: (e, _) => Center(
        child: Text('Search error', style: AppTextStyles.bodyMediumSecondary),
      ),
    ).animate().fadeIn(duration: 200.ms);
  }
}

class _CategoryChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _CategoryChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      label: Text(label),
      labelStyle: AppTextStyles.labelMedium.copyWith(
        color: AppColors.textPrimary,
      ),
      backgroundColor: AppColors.card,
      side: BorderSide.none,
      onPressed: onTap,
    );
  }
}
