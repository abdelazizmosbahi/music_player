import '../collection/collection.dart';
import '../vault/vault.dart';
import 'trash_screen.dart';
import 'package:flutter/material.dart';
import '../../services/app_features.dart';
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
    with TickerProviderStateMixin {
  late TabController _tabController;
  /// Full tab numbers (0 Songs … 5 Genres) shown right now.
  List<int> _visible = const [0, 1, 2, 3, 4, 5];
  final _searchController = TextEditingController();
  bool _searching = false;

  /// Library tab the search was opened from (only that kind is searched).
  int _searchTab = 0;
  String _query = '';
  Object? _backToken;

  static const _tabNames = ['Songs', 'Albums', 'Artists', 'Playlists', 'Folders', 'Genres'];
  static const _tabFeatures = {
    1: Feature.tabAlbums,
    2: Feature.tabArtists,
    3: Feature.tabPlaylists,
    4: Feature.tabFolders,
    5: Feature.tabGenres,
  };
  static const _tabBodies = <Widget>[SongsTab(), AlbumsTab(), ArtistsTab(), PlaylistsTab(), FoldersTab(), GenresTab()];

  List<int> _visibleTabs(Map<Feature, bool> on) =>
      [for (var i = 0; i < _tabNames.length; i++) if (i == 0 || (on[_tabFeatures[i]] ?? true)) i];

  void _onTabChanged() {
    final i = _tabController.index;
    if (i < _visible.length) ref.read(libraryTabProvider.notifier).state = _visible[i];
  }

  TabController _newController(int fullIndex) {
    final pos = _visible.indexOf(fullIndex);
    return TabController(length: _visible.length, vsync: this, initialIndex: pos < 0 ? 0 : pos)
      ..addListener(_onTabChanged);
  }

  /// Jump to a tab by its full number (ignored if that tab is hidden).
  void _goToTab(int full) {
    final pos = _visible.indexOf(full);
    if (pos >= 0 && _tabController.index != pos) _tabController.animateTo(pos);
  }

  @override
  void initState() {
    super.initState();
    _visible = _visibleTabs(ref.read(appFeaturesProvider));
    _tabController = _newController(ref.read(libraryTabProvider));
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
    ref.listen<int>(libraryTabProvider, (_, i) => _goToTab(i));
    final visible = _visibleTabs(ref.watch(appFeaturesProvider));
    if (visible.join(',') != _visible.join(',')) {
      // Tabs switched on/off in Settings: rebuild the tab bar.
      final current = _tabController.index < _visible.length ? _visible[_tabController.index] : 0;
      final old = _tabController;
      _visible = visible;
      _tabController = _newController(current);
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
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
                            hintText: 'Search ${_tabNames[_searchTab].toLowerCase()}…',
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
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text('Your Library', style: AppTextStyles.displaySmall)
                        .animate()
                        .fadeIn(duration: 300.ms),
                  ),
                ),
                IconButtonTheme(
                  data: IconButtonThemeData(
                    style: IconButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.all(6),
                      minimumSize: const Size(38, 38),
                    ),
                  ),
                  child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: () => setState(() {
                        _searchTab = _tabController.index < _visible.length ? _visible[_tabController.index] : 0;
                        _searching = true;
                      }),
                      icon: const Icon(Icons.search_rounded, size: 24),
                      tooltip: 'Search library',
                    ),
                    IconButton(
                      onPressed: () {
                        _goToTab(0); // sorting applies to Songs
                        showSongSortSheet(context, ref);
                      },
                      icon: const Icon(Icons.sort_rounded, size: 22),
                      tooltip: 'Sort',
                    ),
                    if (ref.watch(featureProvider(Feature.collection)))
                      IconButton(
                        onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(builder: (_) => const CollectionScreen())),
                        icon: const Icon(Icons.fact_check_rounded, size: 22),
                        tooltip: 'Collection',
                      ),
                    if (ref.watch(featureProvider(Feature.vault)))
                      IconButton(
                        onPressed: () => openVault(context),
                        icon: const Icon(Icons.lock_outline_rounded, size: 22),
                        tooltip: 'Vault',
                      ),
                    if (ref.watch(featureProvider(Feature.trash)))
                      IconButton(
                        onPressed: () => Navigator.of(context)
                            .push(MaterialPageRoute<void>(builder: (_) => const TrashScreen())),
                        icon: const Icon(Icons.delete_sweep_outlined, size: 22),
                        tooltip: 'Trash',
                      ),
                    IconButton(
                      onPressed: () => CreatePlaylistDialog.show(context, onCreate: (name, desc) async {
                        await ref.read(playlistRepositoryProvider).createPlaylist(name: name, description: desc);
                        ref.invalidate(playlistsProvider);
                        _goToTab(3);
                      }),
                      icon: const Icon(Icons.add_rounded, size: 22),
                      tooltip: 'Create Playlist',
                    ),
                  ],
                )),
              ],
            ),
          ),

          if (_searching)
            Expanded(child: LibrarySearchResults(query: _query, tab: _searchTab))
          else ...[
          // Tab Bar
          TabBar(
            controller: _tabController,
            tabs: [for (final i in _visible) Tab(text: _tabNames[i])],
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
              notificationPredicate: (n) =>
                  n.depth == 1 && n.metrics.axis == Axis.vertical && AppFeatures.isOn(Feature.pullToRefresh),
              onRefresh: () => rescanLibrary(context, ref),
              child: TabBarView(
              controller: _tabController,
              children: [for (final i in _visible) _tabBodies[i]],
            ),
            ),
          ),
          ],
        ],
      ),
    );
  }
}
