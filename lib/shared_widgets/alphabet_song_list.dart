import 'dart:async';
import 'dart:math';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/app_features.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text_styles.dart';
import '../data/models/song.dart';
import 'song_selection.dart';
import 'song_tile.dart';
import 'letter_bar.dart';

const double kSongTileHeight = 64;
const double kLetterHeaderHeight = 32;

/// First letter used for the A–Z sections ('#' for digits/symbols).
String sectionLetter(String text) {
  final t = text.trim();
  final first = t.isEmpty ? '#' : t[0].toUpperCase();
  return RegExp(r'^[A-Z]$').hasMatch(first) ? first : '#';
}

/// Songs sorted A–Z by title ('#' first), case-insensitive.
List<Song> sortByTitle(List<Song> songs) {
  int rank(Song s) => sectionLetter(s.title) == '#' ? 0 : 1;
  return [...songs]..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
}

/// A song list with letter sections, the A–Z side bar (like the Songs tab),
/// a back-to-top button, multi-select ticks and pull-to-refresh.
///
/// Rows have fixed heights, so jumping to a letter is instant.
class AlphabetSongList extends StatefulWidget {
  /// Songs in display order. With [letters] they should be sorted by title.
  final List<Song> songs;
  final bool letters;
  final SongSelection? selection;
  final String? currentId;
  final void Function(Song song) onPlay;
  final Widget Function(Song song)? trailing;
  final void Function(Song song)? onMore;

  /// Fixed-height widget scrolled above the songs (e.g. a playlist header).
  final Widget? header;
  final double headerExtent;
  final Future<void> Function()? onRefresh;

  const AlphabetSongList({
    super.key,
    required this.songs,
    required this.onPlay,
    this.letters = true,
    this.selection,
    this.currentId,
    this.trailing,
    this.onMore,
    this.header,
    this.headerExtent = 0,
    this.onRefresh,
  });

  @override
  State<AlphabetSongList> createState() => _AlphabetSongListState();
}

class _Row {
  final String? header;
  final int song;
  const _Row.header(this.header) : song = -1;
  const _Row.song(this.song) : header = null;
}

class _AlphabetSongListState extends State<AlphabetSongList> {
  final _scroll = ScrollController();
  final _scrollLetter = ValueNotifier<String?>(null);
  final _showTop = ValueNotifier<bool>(false);
  String? _dragLetter;

  List<Song>? _ref;
  bool? _lettersRef;
  List<_Row> _rows = const [];
  Map<String, double> _offsets = const {};
  List<String> _letters = const [];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _scrollLetter.dispose();
    _showTop.dispose();
    super.dispose();
  }

  void _layout() {
    if (identical(widget.songs, _ref) && widget.letters == _lettersRef) return;
    _ref = widget.songs;
    _lettersRef = widget.letters;
    final rows = <_Row>[];
    final offsets = <String, double>{};
    final letters = <String>[];
    var y = widget.headerExtent;
    String? current;
    for (var i = 0; i < widget.songs.length; i++) {
      final l = sectionLetter(widget.songs[i].title);
      if (widget.letters) {
        if (l != current) {
          current = l;
          rows.add(_Row.header(l));
          if (!offsets.containsKey(l)) {
            offsets[l] = y;
            letters.add(l);
          }
          y += kLetterHeaderHeight;
        }
      } else if (!offsets.containsKey(l)) {
        // Not sorted A–Z (e.g. a playlist in its own order): a letter jumps
        // to the first song starting with it.
        offsets[l] = y;
        letters.add(l);
      }
      rows.add(_Row.song(i));
      y += kSongTileHeight;
    }
    if (!widget.letters) letters.sort((a, b) => a == '#' ? -1 : (b == '#' ? 1 : a.compareTo(b)));
    _rows = rows;
    _offsets = offsets;
    _letters = letters;
    WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    _showTop.value = _scroll.offset > 700;
    if (_letters.isEmpty) return;
    if (!widget.letters) {
      final i = ((_scroll.offset - widget.headerExtent) / kSongTileHeight).floor();
      if (i >= 0 && i < widget.songs.length) _scrollLetter.value = sectionLetter(widget.songs[i].title);
      return;
    }
    final y = _scroll.offset + 1;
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
    _scrollLetter.value = _letters[found];
  }

  void _jumpTo(String l) {
    final y = _offsets[l];
    if (y == null || !_scroll.hasClients) return;
    _scroll.jumpTo(y.clamp(0.0, _scroll.position.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    _layout();
    final hasHeader = widget.header != null;
    final showBar = _letters.length > 1;
    final sel = widget.selection;

    Widget list = ListView.builder(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      itemExtentBuilder: (i, _) {
        if (hasHeader && i == 0) return widget.headerExtent;
        final r = i - (hasHeader ? 1 : 0);
        return r < _rows.length && _rows[r].header != null ? kLetterHeaderHeight : kSongTileHeight;
      },
      padding: EdgeInsets.only(bottom: 140, right: showBar ? 44 : 0),
      itemCount: _rows.length + (hasHeader ? 1 : 0),
      itemBuilder: (context, i) {
        if (hasHeader && i == 0) return widget.header!;
        final row = _rows[i - (hasHeader ? 1 : 0)];
        if (row.header != null) {
          return Container(
            padding: const EdgeInsets.only(left: 16),
            alignment: Alignment.centerLeft,
            child: Text(row.header!,
                style: AppTextStyles.labelLarge.copyWith(color: AppColors.accent, fontWeight: FontWeight.w700)),
          );
        }
        final song = widget.songs[row.song];
        final selecting = sel?.active ?? false;
        final picked = sel?.ids.contains(song.id) ?? false;
        return ColoredBox(
          color: picked ? AppColors.accent.withValues(alpha: 0.12) : Colors.transparent,
          child: SongTile(
            song: song,
            animate: false,
            isPlaying: widget.currentId == song.id,
            leading: selecting ? selectionTick(picked) : null,
            trailing: selecting ? null : widget.trailing?.call(song),
            onMoreTap: selecting || widget.onMore == null ? null : () => widget.onMore!(song),
            onLongPress: sel == null ? null : () => sel.toggle(song),
            onTap: () => selecting ? sel!.toggle(song) : widget.onPlay(song),
          ),
        );
      },
    );
    if (widget.onRefresh != null && AppFeatures.isOn(Feature.pullToRefresh)) {
      list = RefreshIndicator(
        color: AppColors.accent,
        backgroundColor: AppColors.card,
        onRefresh: widget.onRefresh!,
        child: list,
      );
    }

    return Stack(
      children: [
        list,
        if (showBar)
          Positioned(
            right: 2,
            top: (hasHeader ? 0 : 4),
            bottom: 140,
            child: AutoHideOnScroll(
              controller: _scroll,
              child: ValueListenableBuilder<String?>(
                valueListenable: _scrollLetter,
                builder: (_, scrollLetter, __) => AlphabetBar(
                  letters: _letters,
                  active: _dragLetter ?? scrollLetter,
                  onLetter: (l) {
                    alphabetDial.value ? _dragLetter = l : setState(() => _dragLetter = l); // dial: no list rebuild per letter
                    _jumpTo(l);
                  },
                  onEnd: () => alphabetDial.value ? _dragLetter = null : setState(() => _dragLetter = null),
                ),
              ),
            ),
          ),
        if (_dragLetter != null && !alphabetDial.value) // the dial shows the letter itself
          Center(
            child: Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(color: AppColors.accent.withValues(alpha: 0.92), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Text(_dragLetter!,
                  style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w800, color: Colors.black)),
            ),
          ),
        Positioned(
          right: showBar ? 52 : 16,
          bottom: 24,
          child: BackToTopButton(controller: _scroll, visible: _showTop, heroTag: 'top_${widget.hashCode}'),
        ),
      ],
    );
  }
}

/// Small round "back to top" button that pops in after scrolling down.
class BackToTopButton extends StatelessWidget {
  final ScrollController controller;
  final ValueNotifier<bool> visible;
  final Object heroTag;
  const BackToTopButton({super.key, required this.controller, required this.visible, required this.heroTag});

  @override
  Widget build(BuildContext context) => Consumer(
        builder: (context, ref, _) =>
            ref.watch(featureProvider(Feature.backToTop)) ? _button() : const SizedBox.shrink(),
      );

  Widget _button() => ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (_, show, __) => AnimatedScale(
          scale: show ? 1 : 0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutBack,
          child: FloatingActionButton.small(
            heroTag: heroTag,
            backgroundColor: AppColors.accent,
            foregroundColor: Colors.black,
            tooltip: 'Back to top',
            onPressed: () => controller.animateTo(
              0,
              duration: Duration(milliseconds: (controller.offset / 12).clamp(250, 700).round()),
              curve: Curves.easeOutCubic,
            ),
            child: const Icon(Icons.keyboard_arrow_up_rounded),
          ),
        ),
      );
}

// ─── Alphabet bar ──────────────────────────────────────────────

/// Straight A–Z bar, or (Settings) a dial like an old rotary phone: while
/// you hold it, the letters turn on an arc under a fixed selector at
/// 9 o'clock.
final alphabetDial = ValueNotifier<bool>(true);

Future<void> loadAlphabetStyle() async {
  final p = await SharedPreferences.getInstance();
  alphabetDial.value = p.getBool('alphabet_dial') ?? true;
}

Future<void> setAlphabetDial(bool on) async {
  alphabetDial.value = on;
  await (await SharedPreferences.getInstance()).setBool('alphabet_dial', on);
}

class AlphabetBar extends StatefulWidget {
  final List<String> letters;
  final String? active;
  final ValueChanged<String> onLetter;
  final VoidCallback onEnd;
  const AlphabetBar({super.key, required this.letters, required this.onLetter, required this.onEnd, this.active});

  @override
  State<AlphabetBar> createState() => _AlphabetBarState();
}

class _AlphabetBarState extends State<AlphabetBar> with SingleTickerProviderStateMixin {
  List<String> get letters => widget.letters;
  String? get active => widget.active;
  ValueChanged<String> get onLetter => widget.onLetter;
  VoidCallback get onEnd => widget.onEnd;

  // ─── Dial ───
  static const _step = 18.0; // finger travel per letter
  static const _dTheta = 0.27; // radians between letters on the arc
  static const _radius = 150.0;
  late final AnimationController _spin = AnimationController.unbounded(vsync: this)..addListener(_onSpin);
  bool _dialOn = false;
  double _r = 0; // dial position (letter index, fractional)
  double _cy = 0; // dial center height
  int _last = -1;
  Timer? _fold;

  @override
  void dispose() {
    _spin.dispose();
    _fold?.cancel();
    super.dispose();
  }

  void _select(double r) {
    _r = r.clamp(0.0, letters.length - 1.0);
    final i = _r.round();
    if (i != _last) {
      _last = i;
      HapticFeedback.selectionClick();
      onLetter(letters[i]);
    }
    setState(() {});
  }

  void _onSpin() => _select(_spin.value);

  void _dialStart(Offset p, double barHeight) {
    _fold?.cancel();
    _spin.stop();
    final idx = active == null ? (p.dy / barHeight * letters.length).floor() : letters.indexOf(active!);
    _cy = p.dy;
    _last = -1;
    _dialOn = true;
    _select(idx.clamp(0, letters.length - 1).toDouble());
  }

  void _dialEnd(double velocity) {
    // A fling keeps turning, then snaps onto a letter.
    final sim = FrictionSimulation(0.2, _r, velocity / _step);
    final end = sim.finalX.clamp(0.0, letters.length - 1.0).roundToDouble();
    _spin.value = _r;
    _spin
        .animateWith(SpringSimulation(const SpringDescription(mass: 1, stiffness: 140, damping: 22), _r, end,
            velocity / _step))
        .whenComplete(() {
      _select(end);
      _fold = Timer(const Duration(milliseconds: 600), () {
        if (!mounted) return;
        setState(() => _dialOn = false);
        onEnd();
      });
    });
  }

  Widget _dial(double barHeight) {
    final children = <Widget>[];
    for (var i = 0; i < letters.length; i++) {
      final d = i - _r;
      if (d.abs() > 6) continue;
      final theta = pi + d * _dTheta; // 9 o'clock = selected; 7–11 o'clock visible
      final x = _radius * cos(theta) + _radius * 0.25;
      final y = _cy + _radius * sin(theta);
      final near = (1 - d.abs() / 6).clamp(0.0, 1.0);
      final sel = d.abs() < 0.5;
      children.add(Positioned(
        left: x,
        top: y - 20,
        child: Opacity(
          opacity: near,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: Text(letters[i],
                  style: TextStyle(
                    fontSize: 14 + 16 * pow(near, 3).toDouble(),
                    fontWeight: FontWeight.w900,
                    color: sel ? AppColors.accent : AppColors.textSecondary,
                  )),
            ),
          ),
        ),
      ));
    }
    return IgnorePointer(
      child: SizedBox(
        width: 40,
        height: barHeight,
        child: Stack(clipBehavior: Clip.none, children: [
          // Dark disk, then the fixed selector at 9 o'clock.
          Positioned(
            left: _radius * 0.25 + 20 - _radius,
            top: _cy - _radius,
            child: Container(
              width: _radius * 2,
              height: _radius * 2,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black.withValues(alpha: 0.55),
              ),
            ),
          ),
          Positioned(
            left: -_radius * 0.75 + 20 - 26,
            top: _cy - 26,
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.accent.withValues(alpha: 0.16),
                border: Border.all(color: AppColors.accent, width: 2),
              ),
            ),
          ),
          ...children,
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Consumer(
        builder: (context, ref, _) => ref.watch(featureProvider(Feature.alphabetBar))
            ? ValueListenableBuilder<bool>(
                valueListenable: alphabetDial,
                builder: (context, dial, _) => _bar(context, dial),
              )
            : const SizedBox.shrink(),
      );

  Widget _bar(BuildContext context, bool dial) {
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

      if (dial) {
        return Align(
          alignment: Alignment.center,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (d) => _dialStart(d.localPosition, barHeight),
            onVerticalDragUpdate: (d) => _select(_r + d.delta.dy / _step),
            onVerticalDragEnd: (d) => _dialEnd(d.primaryVelocity ?? 0),
            onTapDown: (d) => hit(d.localPosition),
            onTapUp: (_) => onEnd(),
            child: Stack(clipBehavior: Clip.none, children: [
              Opacity(opacity: _dialOn ? 0 : 1, child: _straight(barHeight, slot, shown)),
              if (_dialOn) _dial(barHeight),
            ]),
          ),
        );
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
          child: _straight(barHeight, slot, shown),
        ),
      );
    });
  }

  Widget _straight(double barHeight, double slot, List<String> shown) => Container(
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
          );
}