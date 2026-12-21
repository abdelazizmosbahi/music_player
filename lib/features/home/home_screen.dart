import '../concert/concert.dart';
import '../anniversary/release_days.dart';
import '../challenge/one_second_challenge.dart';
import '../../shared_widgets/letter_bar.dart' show AutoHideOnScroll;
import '../../shared_widgets/alphabet_song_list.dart';
import '../../core/back_dispatcher.dart';
import '../../shared_widgets/song_selection.dart';
import '../../data/models/song.dart';
import '../playlists/add_to_playlist_sheet.dart';
import '../../services/app_features.dart';
import '../downloads/downloads_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../shared_widgets/mini_player.dart';
import '../../shared_widgets/album_art_placeholder.dart';
import '../../shared_widgets/song_tile.dart';
import '../settings/settings_screen.dart';
import '../sleep_timer/sleep_timer_screen.dart';
import '../library/library_screen.dart' show libraryTabProvider;
import '../main_navigation_shell.dart' show currentIndexProvider;
import 'song_list_screen.dart';

/// Home with a "back to top" button that appears after scrolling down the
/// song list, so Quick Access & co. are one tap away.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

/// Where Home's "All Songs" list starts, and each row's letter (for the A–Z bar).
class _HomeIndex {
  double start = 0;
  List<String> rowLetters = const [];
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _scroll = ScrollController();
  final _index = _HomeIndex();
  final _drag = ValueNotifier<String?>(null);

  void _jump(String l) {
    final i = _index.rowLetters.indexOf(l);
    if (i < 0 || !_scroll.hasClients) return;
    final y = _index.start + i * kSongTileHeight;
    _scroll.jumpTo(y.clamp(0.0, _scroll.position.maxScrollExtent));
  }

  String? _current() {
    final rows = _index.rowLetters;
    if (rows.isEmpty || !_scroll.hasClients) return null;
    final i = ((_scroll.offset - _index.start) / kSongTileHeight).floor();
    return rows[i.clamp(0, rows.length - 1)];
  }
  bool _showTop = false;
  Object? _backToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Back leaves select mode first.
      _backToken = BackDispatcher.register(context, () {
        final sel = ref.read(songSelectionProvider(homeSelectionKey));
        if (!sel.active) return false;
        sel.clear();
        return true;
      });
    });
    _scroll.addListener(() {
      final show = _scroll.offset > 700;
      if (show != _showTop) setState(() => _showTop = show);
    });
  }

  @override
  void dispose() {
    if (_backToken != null) BackDispatcher.unregister(_backToken!);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sel = ref.watch(songSelectionProvider(homeSelectionKey));
    final pool = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    return SongPickArea(
      selection: sel,
      pool: pool,
      child: Stack(
      children: [
        _HomeContent(controller: _scroll, selection: sel, index: _index),
        // A–Z bar for the All Songs list (shows while scrolling).
        if (ref.watch(featureProvider(Feature.homeAllSongs)) && pool.isNotEmpty)
          Positioned(
            right: 2,
            top: 120,
            bottom: 150,
            child: AutoHideOnScroll(
              controller: _scroll,
              child: ValueListenableBuilder<String?>(
                valueListenable: _drag,
                builder: (_, drag, __) => AlphabetBar(
                  letters: (pool.map((s) => sectionLetter(s.title)).toSet().toList()
                    ..sort((a, b) => a == '#' ? -1 : (b == '#' ? 1 : a.compareTo(b)))),
                  active: drag ?? _current(),
                  onLetter: (l) {
                    _drag.value = l;
                    _jump(l);
                  },
                  onEnd: () => _drag.value = null,
                ),
              ),
            ),
          ),
        Positioned(
          right: 16,
          bottom: 96, // above the mini player
          child: AnimatedScale(
            scale: _showTop ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutBack,
            child: FloatingActionButton.small(
              heroTag: 'home_top',
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.black,
              tooltip: 'Back to top',
              onPressed: () => _scroll.animateTo(
                0,
                duration: Duration(milliseconds: (_scroll.offset / 12).clamp(250, 700).round()),
                curve: Curves.easeOutCubic,
              ),
              child: const Icon(Icons.keyboard_arrow_up_rounded, size: 28),
            ),
          ),
        ),
      ],
    ),
    );
  }
}

class _HomeContent extends ConsumerWidget {
  final ScrollController controller;
  final SongSelection selection;
  final _HomeIndex index;
  const _HomeContent({required this.controller, required this.selection, required this.index});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hour = DateTime.now().hour;
    final greeting = _getGreeting(hour);
    final allSongsAsync = ref.watch(allSongsProvider);
    final recentlyPlayedAsync = ref.watch(recentlyPlayedProvider);

    return SafeArea(
      child: RefreshIndicator(
        notificationPredicate: (n) => n.depth == 0 && AppFeatures.isOn(Feature.pullToRefresh),
        onRefresh: () => rescanLibrary(context, ref),
        child: CustomScrollView(
          controller: controller,
          slivers: [
            // App Bar
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Shrinks to fit when the header has many icons.
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            greeting,
                            style: AppTextStyles.displaySmall,
                          ),
                        ).animate().fadeIn(duration: 300.ms).slideY(begin: 0.1, end: 0),
                        const SizedBox(height: 4),
                        Text(
                          'Your music, your way',
                          style: AppTextStyles.bodyMediumSecondary,
                        ).animate().fadeIn(delay: 100.ms, duration: 300.ms),
                      ],
                    )),
                    IconButtonTheme(
                      data: IconButtonThemeData(
                        style: IconButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.all(6),
                          minimumSize: const Size(40, 40),
                        ),
                      ),
                      child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (ref.watch(featureProvider(Feature.concerts)))
                        IconButton(
                          tooltip: 'Your concerts',
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(builder: (_) => const ConcertsScreen()),
                          ),
                          icon: const Icon(Icons.stadium_rounded, size: 25),
                        ),
                        if (ref.watch(featureProvider(Feature.oneSecond)))
                        IconButton(
                          tooltip: 'One-second challenge',
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(builder: (_) => const OneSecondChallengeScreen()),
                          ),
                          icon: const Icon(Icons.quiz_rounded, size: 25),
                        ),
                        if (ref.watch(featureProvider(Feature.downloads)))
                        IconButton(
                          tooltip: 'Downloads',
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(builder: (_) => const DownloadsScreen()),
                            );
                          },
                          icon: const Icon(Icons.download_rounded, size: 26),
                        ),
                        IconButton(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(builder: (_) => const SettingsScreen()),
                            );
                          },
                          icon: const Icon(Icons.settings_rounded, size: 24),
                        ),
                      ],
                    )),
                  ],
                ),
              ),
            ),

            // Release-day anniversaries (only shows on the day).
            const SliverToBoxAdapter(child: AnniversaryCard()),
            // Recently Played Section
            if (ref.watch(featureProvider(Feature.homeRecent))) ...[
            const SliverToBoxAdapter(
              child: _SectionHeader(title: 'Recently Played'),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 200,
                child: recentlyPlayedAsync.when(
                  data: (songs) => songs.isEmpty
                      ? _buildEmptyHorizontal('No recently played songs')
                      : _RecentlyPlayedSongs(songs: songs),
                  loading: () => _buildLoadingHorizontal(),
                  error: (_, __) => _buildEmptyHorizontal('Could not load'),
                ),
              ),
            ),
            ],

            // Quick Actions Grid
            if (ref.watch(featureProvider(Feature.homeQuickAccess))) ...[
            const SliverToBoxAdapter(
              child: _SectionHeader(title: 'Quick Access'),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: _QuickActionsGrid(),
              ),
            ),
            ],

            if (ref.watch(featureProvider(Feature.homeAllSongs))) ...[
            // All Songs Section
            SliverToBoxAdapter(
              child: Row(
                children: [
                  const Expanded(child: _SectionHeader(title: 'All Songs')),
                  Padding(padding: const EdgeInsets.only(right: 12), child: SelectButton(selection)),
                ],
              ),
            ),

            // Song list
            allSongsAsync.when(
              data: (all) {
                if (all.isEmpty) {
                  return SliverToBoxAdapter(
                    child: _buildEmptyState(),
                  );
                }
                // A–Z by title, rows of a fixed height so the A–Z bar jumps exactly.
                final songs = sortByTitle(all);
                index.rowLetters = [for (final s in songs) sectionLetter(s.title)];
                return SliverLayoutBuilder(builder: (context, c) {
                  index.start = c.precedingScrollExtent;
                  return SliverFixedExtentList(
                  itemExtent: kSongTileHeight,
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final song = songs[index];
                      return SongTile(
                        song: song,
                        // Long-press starts selecting (or adds to a playlist when multi-select is off).
                        onLongPress: () => AppFeatures.isOn(Feature.multiSelect)
                            ? selection.toggle(song)
                            : showAddToPlaylistSheet(context, ref, [song]),
                        leading: selection.active ? selectionTick(selection.ids.contains(song.id)) : null,
                        index: index,
                        onTap: () {
                          if (selection.active) {
                            selection.toggle(song);
                            return;
                          }
                          ref.read(audioServiceProvider).playSong(
                            songs[index],
                            fromList: songs,
                          );
                        },
                      );
                    },
                    childCount: songs.length,
                  ),
                );
                });
              },
              loading: () => const SliverFillRemaining(
                child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
              ),
              error: (e, _) => SliverToBoxAdapter(
                child: _buildEmptyState(),
              ),
            ),
            ],

            // Bottom padding for mini player
            const SliverPadding(padding: EdgeInsets.only(bottom: 140)),
          ],
        ),
      ),
    );
  }

  String _getGreeting(int hour) {
    if (hour < 12) return 'Good Morning';
    if (hour < 17) return 'Good Afternoon';
    return 'Good Evening';
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.music_off_rounded,
            size: 64,
            color: AppColors.textTertiary.withOpacity(0.5),
          ),
          const SizedBox(height: 16),
          Text(
            'No Music Found',
            style: AppTextStyles.headingMedium.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Pull down to scan for music\non your device.',
            style: AppTextStyles.bodySmallSecondary,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyHorizontal(String message) {
    return Center(
      child: Text(
        message,
        style: AppTextStyles.bodySmallSecondary,
      ),
    );
  }

  Widget _buildLoadingHorizontal() {
    return const Center(
      child: CircularProgressIndicator(color: AppColors.accent),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(title, style: AppTextStyles.headingMedium),
        ],
      ),
    );
  }
}

class _RecentlyPlayedSongs extends ConsumerWidget {
  final List<Song> songs;

  const _RecentlyPlayedSongs({required this.songs});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView.builder(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: songs.length,
      itemBuilder: (context, index) {
        final song = songs[index];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: GestureDetector(
            onTap: () {
              ref.read(audioServiceProvider).playSong(song, fromList: songs);
            },
                    child: Column(
                      children: [
                        AlbumArtPlaceholder(
                          size: 140,
                          title: song.title,
                          songId: int.tryParse(song.id),
                          borderRadius: BorderRadius.circular(12),
                        ),
                const SizedBox(height: 8),
                SizedBox(
                  width: 140,
                  child: Text(
                    song.title,
                    style: AppTextStyles.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ).animate().fadeIn(delay: 200.ms, duration: 400.ms);
  }
}

class _QuickActionsGrid extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = [
      ('Liked Songs', Icons.favorite_rounded, AppColors.accent),
      ('Recently Added', Icons.access_time_rounded, const Color(0xFF509BF5)),
      ('Artists', Icons.person_rounded, const Color(0xFFE91E63)),
      ('Albums', Icons.album_rounded, const Color(0xFFFF9800)),
      ('Playlists', Icons.queue_music_rounded, const Color(0xFF9C27B0)),
      ('Sleep Timer', Icons.nightlight_round, const Color(0xFF00BCD4)),
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 2.5,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final (title, icon, color) = items[index];
        return GestureDetector(
          onTap: () {
            final nav = Navigator.of(context);
            switch (index) {
              case 0:
                nav.push(MaterialPageRoute<void>(
                  builder: (_) => SongListScreen(
                    title: 'Liked Songs',
                    icon: icon,
                    color: color,
                    load: (ref) => ref.read(favoritesRepositoryProvider).getFavoriteSongs(),
                  ),
                ));
                break;
              case 1:
                nav.push(MaterialPageRoute<void>(
                  builder: (_) => SongListScreen(
                    title: 'Recently Added',
                    icon: icon,
                    color: color,
                    load: (ref) => ref.read(mediaRepositoryProvider).getRecentlyAdded(limit: 100),
                  ),
                ));
                break;
              case 2: // Artists tab
              case 3: // Albums tab
              case 4: // Playlists tab
                final tab = {2: 2, 3: 1, 4: 3}[index]!;
                ref.read(libraryTabProvider.notifier).state = tab;
                ref.read(currentIndexProvider.notifier).state = 2;
                break;
              case 5:
                nav.push(MaterialPageRoute<void>(builder: (_) => const SleepTimerScreen()));
                break;
            }
          },
          child: Container(
            decoration: BoxDecoration(
              color: color.withOpacity(0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                const SizedBox(width: 12),
                Icon(icon, color: color, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: AppTextStyles.labelLarge.copyWith(
                      color: AppColors.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ).animate().fadeIn(delay: 300.ms, duration: 400.ms);
  }
}
