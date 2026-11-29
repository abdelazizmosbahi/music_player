import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../data/models/song.dart';
import '../../../providers/media_provider.dart';
import '../../../shared_widgets/song_tile.dart';
import '../../playlists/add_to_playlist_sheet.dart';
import '../../../core/back_dispatcher.dart';

// ─── Sorting ───────────────────────────────────────────────────

enum SongSortField {
  title('Title', Icons.sort_by_alpha_rounded),
  artist('Artist', Icons.person_rounded),
  album('Album', Icons.album_rounded),
  duration('Length', Icons.timer_outlined),
  dateAdded('Date added', Icons.calendar_today_rounded),
  plays('Most played', Icons.trending_up_rounded);

  const SongSortField(this.label, this.icon);
  final String label;
  final IconData icon;

  /// Alphabet sidebar only makes sense for text sorts.
  bool get alphabetical => this == title || this == artist || this == album;
}

class SongSort {
  final SongSortField field;
  final bool ascending;
  const SongSort(this.field, this.ascending);
}

class SongSortNotifier extends StateNotifier<SongSort> {
  SongSortNotifier() : super(const SongSort(SongSortField.title, true)) {
    SharedPreferences.getInstance().then((p) {
      final f = SongSortField.values.where((v) => v.name == p.getString(_kField));
      if (mounted && f.isNotEmpty) state = SongSort(f.first, p.getBool(_kAsc) ?? true);
    });
  }
  static const _kField = 'songs_sort_field';
  static const _kAsc = 'songs_sort_asc';

  Future<void> set(SongSort s) async {
    state = s;
    final p = await SharedPreferences.getInstance();
    await p.setString(_kField, s.field.name);
    await p.setBool(_kAsc, s.ascending);
  }
}

final songSortProvider = StateNotifierProvider<SongSortNotifier, SongSort>((ref) => SongSortNotifier());

List<Song> sortSongs(List<Song> songs, SongSort sort) {
  int cmpText(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
  final list = [...songs];
  list.sort((a, b) {
    final r = switch (sort.field) {
      SongSortField.title => cmpText(a.title, b.title),
      SongSortField.artist => cmpText(a.artist, b.artist) != 0 ? cmpText(a.artist, b.artist) : cmpText(a.title, b.title),
      SongSortField.album => cmpText(a.album, b.album) != 0 ? cmpText(a.album, b.album) : cmpText(a.title, b.title),
      SongSortField.duration => a.duration.compareTo(b.duration),
      SongSortField.dateAdded => a.dateAdded.compareTo(b.dateAdded),
      SongSortField.plays => a.playCount.compareTo(b.playCount),
    };
    return sort.ascending ? r : -r;
  });
  return list;
}

Future<void> showSongSortSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true, // size to content (the default height cap caused an overflow)
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Consumer(builder: (ctx, ref, _) {
      final s = ref.watch(songSortProvider);
      return SafeArea(
        child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 4),
              child: Row(
                children: [
                  Text('Sort songs by', style: AppTextStyles.headingSmall),
                  const Spacer(),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, icon: Icon(Icons.arrow_upward_rounded, size: 18), label: Text('Asc')),
                      ButtonSegment(value: false, icon: Icon(Icons.arrow_downward_rounded, size: 18), label: Text('Desc')),
                    ],
                    selected: {s.ascending},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => ref.read(songSortProvider.notifier).set(SongSort(s.field, v.first)),
                  ),
                ],
              ),
            ),
            for (final f in SongSortField.values)
              ListTile(
                leading: Icon(f.icon, color: f == s.field ? AppColors.accent : AppColors.textSecondary),
                title: Text(f.label,
                    style: TextStyle(color: f == s.field ? AppColors.accent : AppColors.textPrimary)),
                trailing: f == s.field ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
                onTap: () {
                  // Sensible default direction per field (newest/longest/most first).
                  final asc = f == s.field ? s.ascending : f.alphabetical;
                  ref.read(songSortProvider.notifier).set(SongSort(f, asc));
                  Navigator.pop(ctx);
                },
              ),
            const SizedBox(height: 8),
          ],
        )),
      );
    }),
  );
}

// ─── Songs tab ─────────────────────────────────────────────────

const double _kTileHeight = 64;
const double _kHeaderHeight = 32;

class _Row {
  final String? header; // section letter, or null for a song row
  final int songIndex;
  const _Row.header(this.header) : songIndex = -1;
  const _Row.song(this.songIndex) : header = null;
}

class SongsTab extends ConsumerStatefulWidget {
  const SongsTab({super.key});

  @override
  ConsumerState<SongsTab> createState() => _SongsTabState();
}

class _SongsTabState extends ConsumerState<SongsTab> {
  final ScrollController _scroll = ScrollController();
  final Set<String> _selected = {};
  bool _selecting = false; // explicit select mode (ticks shown on every row)
  Object? _backToken;

  // Cached layout (recomputed only when songs or sort change).
  List<Song>? _sourceRef;
  SongSort? _sortRef;
  List<Song> _sorted = const [];
  List<_Row> _rows = const [];
  Map<String, double> _offsets = const {};
  List<String> _letters = const [];

  String? _dragLetter;

  /// Section currently at the top of the list (highlighted in the bar).
  /// (A notifier, so only the bar redraws while scrolling — not the list.)
  final _scrollLetter = ValueNotifier<String?>(null);

  void _onScroll() {
    if (_letters.isEmpty || !_scroll.hasClients) return;
    final y = _scroll.offset + 1;
    // Binary search: last section starting at or above the top edge.
    var lo = 0, hi = _letters.length - 1, found = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (_offsets[_letters[mid]]! <= y) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    final l = _letters[found];
    _scrollLetter.value = l; // notifies only when it changes
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // Back leaves select mode first (instead of leaving the screen).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _backToken = BackDispatcher.register(context, () {
        if (!_selecting) return false;
        _exitSelect();
        return true;
      });
    });
  }

  @override
  void dispose() {
    if (_backToken != null) BackDispatcher.unregister(_backToken!);
    _scroll.dispose();
    _scrollLetter.dispose();
    super.dispose();
  }

  void _exitSelect() => setState(() {
        _selecting = false;
        _selected.clear();
      });

  String _letterOf(Song s, SongSortField f) {
    final text = switch (f) {
      SongSortField.artist => s.artist,
      SongSortField.album => s.album,
      _ => s.title,
    };
    final first = text.trim().isEmpty ? '#' : text.trim()[0].toUpperCase();
    return RegExp(r'^[A-Z]$').hasMatch(first) ? first : '#';
  }

  void _layout(List<Song> songs, SongSort sort) {
    if (identical(songs, _sourceRef) && identical(sort, _sortRef)) return;
    _sourceRef = songs;
    _sortRef = sort;
    _sorted = sortSongs(songs, sort);
    final rows = <_Row>[];
    final offsets = <String, double>{};
    final letters = <String>[];
    double y = 0;
    String? current;
    for (var i = 0; i < _sorted.length; i++) {
      if (sort.field.alphabetical) {
        final l = _letterOf(_sorted[i], sort.field);
        if (l != current) {
          current = l;
          rows.add(_Row.header(l));
          offsets[l] = y;
          letters.add(l);
          y += _kHeaderHeight;
        }
      }
      rows.add(_Row.song(i));
      y += _kTileHeight;
    }
    _rows = rows;
    _offsets = offsets;
    _letters = letters;
    _scrollLetter.value = letters.isEmpty ? null : letters.first;
    WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
  }

  void _jumpTo(String letter) {
    final y = _offsets[letter];
    if (y == null || !_scroll.hasClients) return;
    _scroll.jumpTo(y.clamp(0.0, _scroll.position.maxScrollExtent)); // instant
  }

  void _toggle(Song s) => setState(() {
        _selecting = true;
        if (!_selected.remove(s.id)) _selected.add(s.id);
      });

  List<Song> get _selectedSongs => _sorted.where((s) => _selected.contains(s.id)).toList();

  @override
  Widget build(BuildContext context) {
    final songsAsync = ref.watch(allSongsProvider);
    final sort = ref.watch(songSortProvider);
    final current = ref.watch(currentSongProvider).valueOrNull;

    return songsAsync.when(
      data: (songs) {
        if (songs.isEmpty) {
          return Center(child: Text('No songs found', style: AppTextStyles.bodyMediumSecondary));
        }
        _layout(songs, sort);
        final showIndex = sort.field.alphabetical && _letters.length > 1;

        return Column(
            children: [
              _selecting ? _buildSelectionBar() : _buildSortBar(sort, songs.length),
              Expanded(
                child: Stack(
                  children: [
                    ListView.builder(
                      controller: _scroll,
                      // Exact row heights: jumping to a letter is O(1) instead of
                      // building every row in between (that caused the freeze/ANR).
                      itemExtentBuilder: (i, _) => i < _rows.length && _rows[i].header != null ? _kHeaderHeight : _kTileHeight,
                      padding: EdgeInsets.only(bottom: 140, right: showIndex ? 44 : 0),
                      itemCount: _rows.length,
                      itemBuilder: (context, i) {
                        final row = _rows[i];
                        if (row.header != null) return _buildHeader(row.header!);
                        final song = _sorted[row.songIndex];
                        final selected = _selected.contains(song.id);
                        return SizedBox(
                          height: _kTileHeight,
                          child: Container(
                            color: selected ? AppColors.accent.withValues(alpha: 0.12) : null,
                            child: SongTile(
                              song: song,
                              animate: false,
                              isPlaying: current?.id == song.id,
                              leading: _selecting
                                  ? AnimatedSwitcher(
                                      duration: const Duration(milliseconds: 150),
                                      child: Icon(
                                        selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                        key: ValueKey(selected),
                                        color: selected ? AppColors.accent : AppColors.textTertiary,
                                        size: 26,
                                      ),
                                    )
                                  : null,
                              onLongPress: () => _toggle(song),
                              onTap: () {
                                if (_selecting) {
                                  _toggle(song);
                                } else {
                                  ref.read(audioServiceProvider).playSong(song, fromList: _sorted);
                                }
                              },
                            ),
                          ),
                        );
                      },
                    ),
                    if (showIndex)
                      Positioned(
                        right: 2,
                        top: 4,
                        bottom: 140,
                        child: ValueListenableBuilder<String?>(
                          valueListenable: _scrollLetter,
                          builder: (_, scrollLetter, __) => _AlphabetBar(
                          letters: _letters,
                          active: _dragLetter ?? scrollLetter,
                          onLetter: (l) {
                            setState(() => _dragLetter = l);
                            _jumpTo(l);
                          },
                          onEnd: () => setState(() => _dragLetter = null)),
                        ),
                      ),
                    if (_dragLetter != null)
                      Center(
                        child: Container(
                          width: 104,
                          height: 104,
                          decoration: BoxDecoration(
                            color: AppColors.accent.withValues(alpha: 0.92),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Text(_dragLetter!,
                              style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w800, color: Colors.black)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
        );
      },
      loading: () => const Center(child: CircularProgressIndicator(color: AppColors.accent)),
      error: (e, _) => Center(child: Text('Error loading songs', style: AppTextStyles.bodyMediumSecondary)),
    );
  }

  Widget _buildSortBar(SongSort sort, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 2),
      child: Row(
        children: [
          Text('$count songs', style: AppTextStyles.bodySmallSecondary),
          const Spacer(),
          TextButton.icon(
            onPressed: () => showSongSortSheet(context, ref),
            icon: Icon(sort.ascending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 16),
            label: Text(sort.field.label),
            style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
          ),
          TextButton.icon(
            onPressed: () => setState(() => _selecting = true),
            icon: const Icon(Icons.checklist_rounded, size: 18),
            label: const Text('Select'),
            style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
          ),
          IconButton(
            tooltip: 'Shuffle all',
            onPressed: () {
              final shuffled = [..._sorted]..shuffle();
              ref.read(audioServiceProvider).playAll(shuffled);
            },
            icon: const Icon(Icons.shuffle_rounded, color: AppColors.accent),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectionBar() {
    final audio = ref.read(audioServiceProvider);
    return Container(
      color: AppColors.surfaceElevated,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          IconButton(onPressed: _exitSelect, icon: const Icon(Icons.close_rounded)),
          Text('${_selected.length} selected', style: AppTextStyles.labelLarge),
          const Spacer(),
          IconButton(
            tooltip: 'Select all',
            onPressed: () => setState(() {
              if (_selected.length == _sorted.length) {
                _selected.clear();
              } else {
                _selected.addAll(_sorted.map((s) => s.id));
              }
            }),
            icon: const Icon(Icons.select_all_rounded),
          ),
          IconButton(
            tooltip: 'Play',
            onPressed: _selected.isEmpty
                ? null
                : () {
                    audio.playAll(_selectedSongs);
                    _exitSelect();
                  },
            icon: const Icon(Icons.play_arrow_rounded),
          ),
          IconButton(
            tooltip: 'Add to queue',
            onPressed: _selected.isEmpty
                ? null
                : () {
                    for (final s in _selectedSongs) {
                      audio.addToQueue(s);
                    }
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Added ${_selected.length} songs to the queue')),
                    );
                    _exitSelect();
                  },
            icon: const Icon(Icons.queue_music_rounded),
          ),
          IconButton(
            tooltip: 'Add to playlist',
            onPressed: _selected.isEmpty
                ? null
                : () async {
                    final done = await showAddToPlaylistSheet(context, ref, _selectedSongs);
                    if (done && mounted) _exitSelect();
                  },
            icon: const Icon(Icons.playlist_add_rounded, color: AppColors.accent),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(String letter) {
    return Container(
      height: _kHeaderHeight,
      padding: const EdgeInsets.only(left: 16),
      alignment: Alignment.centerLeft,
      child: Text(letter,
          style: AppTextStyles.labelLarge.copyWith(color: AppColors.accent, fontWeight: FontWeight.w700)),
    );
  }
}

// ─── Alphabet bar ──────────────────────────────────────────────

class _AlphabetBar extends StatelessWidget {
  final List<String> letters;
  final String? active;
  final ValueChanged<String> onLetter;
  final VoidCallback onEnd;
  const _AlphabetBar({required this.letters, required this.onLetter, required this.onEnd, this.active});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final height = box.maxHeight;
      // ALWAYS show every letter that has songs (and #). Letters shrink to fit
      // the available height instead of being skipped.
      final shown = letters;
      final slot = min(30.0, height / shown.length);
      final barHeight = slot * shown.length;

      void hit(Offset p) {
        final f = (p.dy / barHeight).clamp(0.0, 0.9999);
        onLetter(letters[(f * letters.length).floor()]);
      }

      return Align(
        alignment: Alignment.center,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => hit(d.localPosition),
          onTapUp: (_) => onEnd(),
          onTapCancel: onEnd,
          onVerticalDragStart: (d) => hit(d.localPosition),
          onVerticalDragUpdate: (d) => hit(d.localPosition),
          onVerticalDragEnd: (_) => onEnd(),
          child: Container(
            width: 40,
            height: barHeight,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: active != null ? 0.14 : 0.08),
                  Colors.white.withValues(alpha: active != null ? 0.08 : 0.03),
                ],
              ),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                for (final l in shown)
                  SizedBox(
                    height: barHeight / shown.length,
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: min(28.0, slot),
                        height: min(28.0, slot),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: l == active ? AppColors.accent : Colors.transparent,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          l,
                          style: TextStyle(
                            fontSize: (slot * 0.66).clamp(8.0, 17.0),
                            fontWeight: FontWeight.w800,
                            color: l == active ? Colors.black : AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    });
  }
}