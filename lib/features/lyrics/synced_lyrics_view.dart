import '../era/era_mode.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/lyrics_data.dart';
import '../../providers/media_provider.dart';
import '../player_theme/player_theme.dart';
import 'lyric_text.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../data/models/artist_credits.dart';
import '../../data/models/song_parts.dart';
import '../../services/app_features.dart';
import '../../shared_widgets/artist_avatar.dart';
import 'cover_color.dart';
import 'lyric_scenes.dart' show calmLyricEffects;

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

class _SyncedLyricsViewState extends ConsumerState<SyncedLyricsView> with SingleTickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  // Item 12: part + singer of every line, worked out once per lyrics.
  LyricsData? _styledFor;
  List<PartMark?> _partOf = const [];
  List<LineSinger> _singerOf = const [];
  late final AnimationController _beat =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 520))..repeat(reverse: true);
  String? _chipSinger;
  Timer? _chipTimer;

  void _analyze(LyricsData d) {
    if (identical(_styledFor, d)) return;
    _styledFor = d;
    _partOf = SongParts.partOfLines(d.lines.length, d.parts);
    _singerOf = [for (var i = 0; i < d.lines.length; i++) SongParts.singerOf(d.lines[i].text, _partOf[i])];
  }

  void _singerChanged(int from, int to) {
    if (to < 0 || to >= _singerOf.length || from == to) return;
    final now = _singerOf[to].lead;
    final before = from >= 0 && from < _singerOf.length ? _singerOf[from].lead : null;
    if (now == null || now == before) return;
    _chipTimer?.cancel();
    _chipSinger = now;
    _chipTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _chipSinger = null);
    });
  }
  List<GlobalKey> _keys = [];
  int _active = -1;
  bool _userScrolling = false;
  Timer? _resumeTimer;

  @override
  void dispose() {
    _beat.dispose();
    _chipTimer?.cancel();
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


  /// 0 main, 1 first feature, 2 second feature (null = unknown singer).
  static int? _role(String? name, ArtistCredits? c) {
    if (name == null || c == null) return null;
    if (c.isMain(name) || c.main.toLowerCase().contains(name.toLowerCase())) return 0;
    final i = c.featured.indexWhere((f) => f.toLowerCase() == name.toLowerCase());
    if (i >= 0) return i == 0 ? 1 : 2;
    return null;
  }

  static Color _tone(Color base, double hueShift) {
    final h = HSLColor.fromColor(base);
    return h.withHue((h.hue + hueShift) % 360).withSaturation(h.saturation.clamp(0.45, 0.85)).withLightness(0.68).toColor();
  }

  Color _singerColor(String name, Color cover, ArtistCredits? c) => switch (_role(name, c)) {
        1 => _tone(cover, 180),
        2 => _tone(cover, 120),
        _ => _tone(cover, 0),
      };

  Widget _styledLine(int i, LyricsData data, Color upcoming, Color cover, ArtistCredits? credits, bool calm) {
    final part = _partOf[i];
    final kind = part?.kind;
    final who = _singerOf[i];
    final role = _role(who.lead, credits);
    final hasFeat = credits?.hasFeatures ?? false;
    final together = who.together.length >= 2;
    final active = i == _active;
    final sung = data.synced && i < _active;

    // Side: by singer on songs with features, else by part.
    TextAlign align;
    if (hasFeat && (role != null || together)) {
      align = together || role == 2 ? TextAlign.center : role == 1 ? TextAlign.right : TextAlign.left;
    } else {
      align = const {PartKind.chorus, PartKind.drop, PartKind.intro, PartKind.outro}.contains(kind)
          ? TextAlign.center
          : TextAlign.left;
    }
    final size = widget.fontSize * (kind == PartKind.chorus || kind == PartKind.drop ? 1.12 : 1.0);
    var style = AppTextStyles.headingLarge.copyWith(
      fontSize: size,
      height: 1.25,
      fontWeight: switch (kind) {
        PartKind.intro || PartKind.outro => FontWeight.w300,
        PartKind.chorus || PartKind.drop => FontWeight.w900,
        _ => FontWeight.w800,
      },
      letterSpacing: kind == PartKind.intro || kind == PartKind.outro ? 2.5 : null,
      fontStyle: kind == PartKind.bridge ? FontStyle.italic : null,
    );
    // Lead lines in the album's lettering; featured singers keep their own look.
    if (role == null || role == 0) style = eraLyricStyle(ref.read(currentSongProvider).valueOrNull, style);
    if (role == 1) style = GoogleFonts.playfairDisplay(textStyle: style, fontStyle: FontStyle.italic);
    if (role == 2) style = GoogleFonts.oswald(textStyle: style);
    final lead = who.lead == null ? (kind == PartKind.chorus ? Color.lerp(Colors.white, _tone(cover, 0), 0.35)! : Colors.white)
        : _singerColor(who.lead!, cover, credits);
    final color = !data.synced
        ? lead.withValues(alpha: 0.9)
        : active
            ? lead
            : sung
                ? lead.withValues(alpha: 0.5)
                : upcoming;
    // Pre-chorus glow builds line by line; drop gets a soft burst.
    var glow = 0.0;
    if (active && !calm) {
      if (kind == PartKind.preChorus) {
        var k = 0;
        for (var j = i; j >= 0 && _partOf[j] == part; j--) {
          k++;
        }
        glow = (6.0 * k).clamp(6, 24);
      } else if (kind == PartKind.drop) {
        glow = 28;
      }
    }
    style = style.copyWith(
      color: color,
      shadows: glow > 0 ? [Shadow(color: lead.withValues(alpha: 0.7), blurRadius: glow)] : null,
    );
    Widget text = LyricText(data.lines[i].text, align: align);
    if (together && active) {
      final a = _tone(cover, 0), b = _tone(cover, 180);
      text = ShaderMask(
        shaderCallback: (r) => LinearGradient(colors: [a, b]).createShader(r),
        blendMode: BlendMode.srcIn,
        child: text,
      );
    }
    final scale = !active || calm
        ? 1.0
        : switch (kind) {
            PartKind.preChorus => 1.04,
            PartKind.drop => 1.1,
            _ => 1.0,
          };
    Widget line = AnimatedScale(
      scale: scale,
      duration: const Duration(milliseconds: 400),
      alignment: align == TextAlign.center ? Alignment.center : align == TextAlign.right ? Alignment.centerRight : Alignment.centerLeft,
      child: AnimatedDefaultTextStyle(
        duration: Duration(milliseconds: kind == PartKind.intro || kind == PartKind.outro ? 900 : 300),
        curve: Curves.easeOut,
        style: style,
        child: SizedBox(width: double.infinity, child: text),
      ),
    );
    if (active && !calm && kind == PartKind.chorus) {
      line = AnimatedBuilder(
        animation: _beat,
        builder: (_, child) => Transform.scale(scale: 1 + 0.025 * Curves.easeInOut.transform(_beat.value), child: child),
        child: line,
      );
    }
    final first = i == 0 || _partOf[i - 1] != part;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (first && part != null)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 14, bottom: 2),
          child: Text(kind!.label.toUpperCase(),
              textAlign: align,
              style: TextStyle(color: _tone(cover, 0).withValues(alpha: 0.8), fontSize: 11, letterSpacing: 2, fontWeight: FontWeight.w700)),
        ),
      GestureDetector(
        key: _keys[i],
        behavior: HitTestBehavior.opaque,
        onTap: data.synced
            ? () {
                final shifted = data.lines[i].timestamp + Duration(milliseconds: ref.read(lyricsTimingPreviewProvider));
                ref.read(audioServiceProvider).seek(shifted < Duration.zero ? Duration.zero : shifted);
                setState(() => _userScrolling = false);
              }
            : null,
        child: Container(
          // Bridge: the background shifts to a tint of the cover.
          color: kind == PartKind.bridge ? _tone(cover, 40).withValues(alpha: 0.10) : null,
          padding: EdgeInsets.symmetric(vertical: widget.fontSize * 0.35, horizontal: kind == PartKind.bridge ? 8 : 0),
          child: line,
        ),
      ),
    ]);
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
        _singerChanged(_active, idx);
        setState(() => _active = idx);
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
      }
    });
    _analyze(data);
    final styled = ref.watch(featureProvider(Feature.songParts)) && (data.parts.isNotEmpty);
    final song = ref.watch(currentSongProvider).valueOrNull;
    final credits = song == null ? null : ArtistCredits.of(song);
    final cover = (song == null ? null : ref.watch(coverColorProvider(song)).valueOrNull) ?? const Color(0xFF1DB954);
    final calm = calmLyricEffects.value;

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
                  if (styled)
                    _styledLine(i, data, upcoming, cover, credits, calm)
                  else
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
                        style: eraLyricStyle(song, AppTextStyles.headingLarge).copyWith(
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
        if (styled && _chipSinger != null)
          Positioned(
            top: 8,
            right: 16,
            child: TweenAnimationBuilder<double>(
              key: ValueKey(_chipSinger),
              tween: Tween(begin: 1, end: 0),
              duration: const Duration(milliseconds: 380),
              curve: Curves.easeOutCubic,
              builder: (_, t, child) => Transform.translate(offset: Offset(60 * t, 0), child: Opacity(opacity: 1 - t, child: child)),
              child: Container(
                padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(30)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  ArtistAvatar(name: _chipSinger!, size: 28),
                  const SizedBox(width: 8),
                  Text(_chipSinger!, style: TextStyle(color: _singerColor(_chipSinger!, cover, credits), fontWeight: FontWeight.w700)),
                ]),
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
