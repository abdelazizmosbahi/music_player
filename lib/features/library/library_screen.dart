import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import 'widgets/songs_tab.dart';
import 'widgets/albums_tab.dart';
import 'widgets/artists_tab.dart';
import 'widgets/playlists_tab.dart';
import 'widgets/folders_tab.dart';
import 'widgets/library_search.dart';
import 'widgets/genres_tab.dart';
import '../../core/back_dispatcher.dart';
import '../../providers/media_provider.dart';
import '../playlists/widgets/create_playlist_dialog.dart';
import '../../shared_widgets/song_selection.dart';

final libraryTabProvider = StateProvider<int>((ref) => 0);

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _searchController = TextEditingController();
  bool _searching = false;
  String _query = '';
  Object? _backToken;

  static const _tabs = [
    Tab(text: 'Songs'),
    Tab(text: 'Albums'),
    Tab(text: 'Artists'),
    Tab(text: 'Playlists'),
    Tab(text: 'Folders'),
    Tab(text: 'Genres'),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: _tabs.length,
      vsync: this,
      initialIndex: ref.read(libraryTabProvider),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _backToken = BackDispatcher.register(context, () {
        for (final key in librarySelectionKeys) {
          final sel = ref.read(songSelectionProvider(key));
          if (sel.active) {
            sel.clear();
            return true;
          }
        }
        if (!_searching) return false;
        setState(() {
          _searching = false;
          _query = '';
          _searchController.clear();
        });
        return true;
      });
    });
    _tabController.addListener(() {
      ref.read(libraryTabProvider.notifier).state = _tabController.index;
    });
  }

  @override
  void dispose() {
    if (_backToken != null) BackDispatcher.unregister(_backToken!);
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(libraryTabProvider, (_, i) {
      if (_tabController.index != i) _tabController.animateTo(i);
    });
    return SafeArea(
      child: Column(
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
            child: _searching
                ? Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchController,
                          autofocus: true,
                          onChanged: (v) => setState(() => _query = v),
                          style: AppTextStyles.bodyMedium,
                          decoration: InputDecoration(
                            hintText: 'Search songs, artists, albums, playlists…',
                            prefixIcon: const Icon(Icons.search_rounded, color: AppColors.textTertiary),
                            filled: true,
                            fillColor: AppColors.card,
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => setState(() {
                          _searching = false;
                          _query = '';
                          _searchController.clear();
                        }),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  )
                : Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Your Library', style: AppTextStyles.displaySmall)
                    .animate()
                    .fadeIn(duration: 300.ms),
                Row(
                  children: [
                    IconButton(
                      onPressed: () => setState(() => _searching = true),
                      icon: const Icon(Icons.search_rounded, size: 24),
                      tooltip: 'Search library',
                    ),
                    IconButton(
                      onPressed: () {
                        _tabController.animateTo(0); // sorting applies to Songs
                        showSongSortSheet(context, ref);
                      },
                      icon: const Icon(Icons.sort_rounded, size: 22),
                      tooltip: 'Sort',
                    ),
                    IconButton(
                      onPressed: () => CreatePlaylistDialog.show(context, onCreate: (name, desc) async {
                        await ref.read(playlistRepositoryProvider).createPlaylist(name: name, description: desc);
                        ref.invalidate(playlistsProvider);
                        _tabController.animateTo(3);
                      }),
                      icon: const Icon(Icons.add_rounded, size: 22),
                      tooltip: 'Create Playlist',
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (_searching)
            Expanded(child: LibrarySearchResults(query: _query))
          else ...[
          // Tab Bar
          TabBar(
            controller: _tabController,
            tabs: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: AppColors.textPrimary,
            unselectedLabelColor: AppColors.textTertiary,
            labelStyle: AppTextStyles.labelLarge,
            unselectedLabelStyle: AppTextStyles.labelLarge,
            indicatorColor: AppColors.textPrimary,
            indicatorWeight: 2,
            indicatorSize: TabBarIndicatorSize.label,
            dividerHeight: 0,
            splashBorderRadius: BorderRadius.circular(8),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),

          // Tab Content
          Expanded(
            // Pull down at the top of any tab to rescan the phone for music.
            child: RefreshIndicator(
              color: AppColors.accent,
              backgroundColor: AppColors.card,
              notificationPredicate: (n) => n.depth == 1 && n.metrics.axis == Axis.vertical,
              onRefresh: () => rescanLibrary(context, ref),
              child: TabBarView(
              controller: _tabController,
              children: const [
                SongsTab(),
                AlbumsTab(),
                ArtistsTab(),
                PlaylistsTab(),
                FoldersTab(),
                GenresTab(),
              ],
            ),
            ),
          ),
          ],
        ],
      ),
    );
  }
}
