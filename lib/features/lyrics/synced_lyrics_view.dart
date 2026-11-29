import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/lyrics_data.dart';
import '../../providers/media_provider.dart';
import '../player_theme/player_theme.dart';
import 'lyric_text.dart';

/// Temporary timing shift (ms) previewed while using "Adjust timing".
/// Positive = lyrics appear later.
final lyricsTimingPreviewProvider = StateProvider<int>((ref) => 0);

/// Spotify-style auto-scrolling lyrics: active line white, sung lines dimmed,
/// upcoming lines dark. Tap a line to seek. Dragging pauses auto-follow.
class SyncedLyricsView extends ConsumerStatefulWidget {
  final LyricsData data;
  final Widget? header;
  final Widget? footer;
  final double fontSize;
  final EdgeInsets padding;

  /// Where the active line sits vertically (0 = top, 1 = bottom).
  final double alignment;

  /// Color for lines not sung yet (e.g. a tint of the cover). Null = theme default.
  final Color? upcomingColor;

  const SyncedLyricsView({
    super.key,
    required this.data,
    this.header,
    this.footer,
    this.fontSize = 26,
    this.padding = const EdgeInsets.fromLTRB(24, 24, 24, 220),
    this.alignment = 0.32,
    this.upcomingColor,
  });

  @override
  ConsumerState<SyncedLyricsView> createState() => _SyncedLyricsViewState();
}

class _SyncedLyricsViewState extends ConsumerState<SyncedLyricsView> {
  final ScrollController _scroll = ScrollController();
  List<GlobalKey> _keys = [];
  int _active = -1;
  bool _userScrolling = false;
  Timer? _resumeTimer;

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  int _indexFor(Duration rawPos) {
    final pos = rawPos - Duration(milliseconds: ref.read(lyricsTimingPreviewProvider));
    final data = widget.data;
    if (!data.synced || data.isEmpty) return -1;
    final lines = data.lines;
    var lo = 0, hi = lines.length - 1, idx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].timestamp <= pos) {
        idx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return idx;
  }

  void _scrollToActive() {
    if (_userScrolling || _active < 0 || _active >= _keys.length) return;
    final ctx = _keys[_active].currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: widget.alignment,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
  }

  void _onUserScroll() {
    _userScrolling = true;
    _resumeTimer?.cancel();
    _resumeTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      setState(() => _userScrolling = false);
      _scrollToActive();
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    if (_keys.length != data.lines.length) {
      _keys = List.generate(data.lines.length, (_) => GlobalKey());
      _active = _indexFor(ref.read(audioServiceProvider).position);
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
    }

    // Re-evaluate the active line when the timing preview changes.
    ref.listen<int>(lyricsTimingPreviewProvider, (_, __) {
      final idx = _indexFor(ref.read(audioServiceProvider).position);
      if (idx != _active) {
        setState(() => _active = idx);
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
      }
    });

    // Rebuild only when the active line changes, not on every position tick.
    ref.listen<AsyncValue<Duration>>(playerPositionProvider, (_, next) {
      final pos = next.valueOrNull;
      if (pos == null) return;
      final idx = _indexFor(pos);
      if (idx != _active) {
        setState(() => _active = idx);
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
      }
    });

    final upcoming = widget.upcomingColor ?? (ref.watch(playerThemeProvider).isVeryDark
        ? Colors.white.withValues(alpha: 0.35)
        : Colors.black.withValues(alpha: 0.55));

    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if ((n is ScrollStartNotification && n.dragDetails != null) ||
                (n is ScrollUpdateNotification && n.dragDetails != null)) {
              _onUserScroll();
            }
            return false;
          },
          child: SingleChildScrollView(
            controller: _scroll,
            padding: widget.padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.header != null) widget.header!,
                for (var i = 0; i < data.lines.length; i++)
                  GestureDetector(
                    key: _keys[i],
                    behavior: HitTestBehavior.opaque,
                    onTap: data.synced
                        ? () {
                            final shifted = data.lines[i].timestamp +
                                Duration(milliseconds: ref.read(lyricsTimingPreviewProvider));
                            ref.read(audioServiceProvider).seek(shifted < Duration.zero ? Duration.zero : shifted);
                            setState(() => _userScrolling = false);
                          }
                        : null,
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: widget.fontSize * 0.35),
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOut,
                        style: AppTextStyles.headingLarge.copyWith(
                          fontSize: widget.fontSize,
                          height: 1.25,
                          fontWeight: FontWeight.w800,
                          color: !data.synced
                              ? Colors.white.withValues(alpha: 0.9)
                              : i == _active
                                  ? Colors.white
                                  : i < _active
                                      ? Colors.white.withValues(alpha: 0.55)
                                      : upcoming,
                        ),
                        child: LyricText(data.lines[i].text),
                      ),
                    ),
                  ),
                if (widget.footer != null) widget.footer!,
              ],
            ),
          ),
        ),
        if (_userScrolling && data.synced && _active >= 0)
          Positioned(
            bottom: 16,
            left: 0,
            right: 0,
            child: Center(
              child: FilledButton.icon(
                onPressed: () {
                  setState(() => _userScrolling = false);
                  _scrollToActive();
                },
                icon: const Icon(Icons.my_location_rounded, size: 18),
                label: const Text('Back to current line'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
