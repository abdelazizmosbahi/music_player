import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/lyrics_data.dart';
import '../../providers/media_provider.dart';
import '../../services/visualizer_service.dart';
import '../../shared_widgets/marquee_text.dart';
import '../player_theme/player_theme.dart';
import 'lyric_text.dart';

/// How a line enters (and moves while it is on screen).
enum _Motion { riseUp, dropDown, slideAway, comeBack, zoomIn, spinIn, shake, heartbeat }

const _motionWords = <_Motion, List<String>>{
  _Motion.riseUp: ['up', 'high', 'higher', 'fly', 'flying', 'rise', 'sky', 'heaven', 'above', 'float', 'top', 'moon', 'stars', 'star'],
  _Motion.dropDown: ['down', 'fall', 'falling', 'fell', 'low', 'drown', 'rain', 'raining', 'cry', 'crying', 'tears', 'sink', 'ground', 'floor'],
  _Motion.slideAway: ['go', 'gone', 'away', 'leave', 'leaving', 'left', 'run', 'running', 'goodbye', 'bye', 'escape'],
  _Motion.comeBack: ['come', 'back', 'return', 'here', 'closer', 'coming', 'stay', 'right'],
  _Motion.heartbeat: ['love', 'lover', 'loving', 'heart', 'kiss', 'baby', 'babe', 'hold', 'need', 'mine'],
  _Motion.shake: ['fire', 'burn', 'burning', 'crazy', 'wild', 'boom', 'bang', 'shake', 'loud', 'scream', 'mad', 'lit'],
  _Motion.spinIn: ['world', 'around', 'spin', 'spinning', 'turn', 'round', 'forever', 'again', 'circle', 'dizzy'],
};

/// Keyword → emoji, and whether it rises (true) or falls (false).
const _emojiFor = <String, (String, bool)>{
  'love': ('❤️', true), 'lover': ('❤️', true), 'loving': ('❤️', true), 'heart': ('💖', true),
  'broken': ('💔', false), 'kiss': ('💋', true), 'baby': ('💕', true), 'babe': ('💕', true),
  'fire': ('🔥', true), 'burn': ('🔥', true), 'burning': ('🔥', true), 'hot': ('🔥', true), 'lit': ('🔥', true),
  'money': ('💸', false), 'cash': ('💸', false), 'rich': ('💰', false), 'paid': ('💸', false),
  'diamond': ('💎', true), 'diamonds': ('💎', true), 'ice': ('💎', true), 'gold': ('🥇', true),
  'rain': ('🌧️', false), 'raining': ('🌧️', false), 'cry': ('😢', false), 'crying': ('😢', false), 'tears': ('💧', false),
  'night': ('🌙', true), 'tonight': ('🌙', true), 'moon': ('🌙', true), 'sun': ('☀️', true), 'sunshine': ('☀️', true),
  'star': ('⭐', true), 'stars': ('⭐', true), 'sky': ('☁️', true), 'fly': ('🕊️', true), 'high': ('🚀', true),
  'heaven': ('😇', true), 'angel': ('😇', true), 'god': ('🙏', true), 'pray': ('🙏', true),
  'dance': ('💃', true), 'dancing': ('🕺', true), 'party': ('🎉', true), 'drink': ('🥂', true),
  'smoke': ('💨', true), 'peaches': ('🍑', true), 'crown': ('👑', true), 'king': ('👑', true), 'queen': ('👑', true),
  'car': ('🏎️', true), 'ride': ('🏎️', true), 'ocean': ('🌊', true), 'sea': ('🌊', true), 'wave': ('🌊', true),
  'rose': ('🌹', false), 'roses': ('🌹', false), 'flower': ('🌸', false), 'ghost': ('👻', true), 'devil': ('😈', true),
  'smile': ('😊', true), 'happy': ('😊', true), 'eyes': ('👀', true), 'world': ('🌍', true), 'time': ('⏰', true),
  'phone': ('📱', true), 'call': ('📱', true), 'music': ('🎵', true), 'song': ('🎶', true), 'sing': ('🎤', true),
  'beautiful': ('✨', true), 'pretty': ('✨', true), 'crazy': ('🤪', true), 'dead': ('💀', false), 'magic': ('🪄', true),
  'forever': ('♾️', true), 'peace': ('☮️', true), 'snow': ('❄️', false), 'cold': ('❄️', false),
};

List<String> _wordsOf(String line) =>
    line.toLowerCase().replaceAll('’', "'").split(RegExp(r"[^a-z']+")).map((w) => w.replaceAll("'", '')).where((w) => w.isNotEmpty).toList();

_Motion _motionFor(String line, int index) {
  final words = _wordsOf(line).toSet();
  for (final m in _Motion.values) {
    if ((_motionWords[m] ?? const []).any(words.contains)) return m;
  }
  const cycle = [_Motion.zoomIn, _Motion.comeBack, _Motion.riseUp, _Motion.slideAway];
  return cycle[index % cycle.length];
}

class _Particle {
  final TextPainter glyph; // laid out once, only painted per frame
  final double startMs;
  final double x;
  final double drift;
  final double spin;
  final bool rises;
  const _Particle(this.glyph, this.startMs, this.x, this.drift, this.spin, this.rises);
}

/// Floating emojis drawn straight onto a canvas: no widgets rebuilt per frame.
class _ParticlePainter extends CustomPainter {
  final List<_Particle> particles;
  final Stopwatch clock;
  static const life = 2800.0;
  _ParticlePainter(this.particles, this.clock, Listenable repaint) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final now = clock.elapsedMilliseconds.toDouble();
    particles.removeWhere((p) => now - p.startMs > life);
    for (final p in particles) {
      final k = (now - p.startMs) / life;
      if (k <= 0) continue;
      final y = p.rises ? size.height * (0.9 - k * 0.9) : size.height * (-0.05 + k * 0.95);
      final x = size.width * (p.x + p.drift * k);
      // Grow in quickly, shrink away at the end (cheaper than per-glyph opacity).
      final s = k < 0.15 ? k / 0.15 : (k > 0.8 ? (1 - k) / 0.2 : 1.0);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(p.spin * k);
      canvas.scale(s);
      p.glyph.paint(canvas, Offset(-p.glyph.width / 2, -p.glyph.height / 2));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ParticlePainter old) => false;
}

/// The animated lyrics "stage" (no background) — used full screen and inside
/// the lyrics screen when "Animated lyrics" is on in Settings.
///
/// Performance: the widget tree only rebuilds when the LINE changes. Idle
/// motion (float / shake / heartbeat) is a transform on an already-built line,
/// and emojis are painted directly by [_ParticlePainter].
class AnimatedLyricsStage extends ConsumerStatefulWidget {
  final LyricsData data;
  const AnimatedLyricsStage({super.key, required this.data});

  @override
  ConsumerState<AnimatedLyricsStage> createState() => _AnimatedLyricsStageState();
}

class _AnimatedLyricsStageState extends ConsumerState<AnimatedLyricsStage> with SingleTickerProviderStateMixin {
  /// Drives idle motion + particle repaints (never calls setState).
  late final AnimationController _frame =
      AnimationController(vsync: this, duration: const Duration(seconds: 1))..repeat();
  final _clock = Stopwatch()..start();
  final _particles = <_Particle>[];
  final _glyphs = <String, TextPainter>{};
  final _rnd = Random();
  int _idx = -2;
  double _bass = 0;
  ProviderSubscription<AsyncValue<Duration>>? _posSub;
  ProviderSubscription<AsyncValue<List<double>>>? _vizSub;

  @override
  void initState() {
    super.initState();
    _posSub = ref.listenManual<AsyncValue<Duration>>(playerPositionProvider, (_, next) {
      final pos = next.valueOrNull;
      if (pos != null) _onPosition(pos);
    }, fireImmediately: true);
    _vizSub = ref.listenManual<AsyncValue<List<double>>>(visualizerProvider, (_, next) {
      final l = next.valueOrNull;
      if (l != null && l.length >= 5) _bass = l.take(5).reduce((a, b) => a + b) / 5; // no rebuild
    });
  }

  @override
  void dispose() {
    _posSub?.close();
    _vizSub?.close();
    _frame.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant AnimatedLyricsStage old) {
    super.didUpdateWidget(old);
    if (!identical(old.data, widget.data)) {
      _idx = -2;
      _onPosition(ref.read(audioServiceProvider).position);
    }
  }

  void _onPosition(Duration pos) {
    final lines = widget.data.lines;
    if (!widget.data.synced || lines.isEmpty) return;
    var idx = -1;
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].timestamp <= pos) {
        idx = i;
      } else {
        break;
      }
    }
    if (idx == _idx) return;
    _idx = idx;
    if (idx >= 0) _spawnFor(lines[idx].text);
    if (mounted) setState(() {}); // the only rebuild: once per line
  }

  TextPainter _glyph(String emoji, double size) {
    final key = '$emoji@${size.round()}';
    return _glyphs[key] ??= (TextPainter(
      text: TextSpan(text: emoji, style: TextStyle(fontSize: size.roundToDouble())),
      textDirection: TextDirection.ltr,
    )..layout());
  }

  void _spawnFor(String line) {
    final seen = <String>{};
    final now = _clock.elapsedMilliseconds.toDouble();
    for (final w in _wordsOf(line)) {
      final e = _emojiFor[w] ?? (w.endsWith('s') ? _emojiFor[w.substring(0, w.length - 1)] : null);
      if (e == null || !seen.add(e.$1) || seen.length > 3) continue;
      final n = 4 + _rnd.nextInt(3);
      for (var i = 0; i < n; i++) {
        _particles.add(_Particle(
          _glyph(e.$1, [30.0, 38.0, 46.0][_rnd.nextInt(3)]),
          now + i * 90 + seen.length * 150,
          0.08 + _rnd.nextDouble() * 0.84,
          (_rnd.nextDouble() - 0.5) * 0.35,
          (_rnd.nextDouble() - 0.5) * 5,
          e.$2,
        ));
      }
    }
    // Keep it light even on very emoji-heavy lines.
    if (_particles.length > 24) _particles.removeRange(0, _particles.length - 24);
  }

  String? _mainEmoji(String line) {
    for (final w in _wordsOf(line)) {
      final e = _emojiFor[w];
      if (e != null) return e.$1;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    if (!data.synced || data.isEmpty) {
      return Center(
        child: Text('Animated lyrics need synced lyrics.\nSync them first.',
            textAlign: TextAlign.center, style: AppTextStyles.bodyLarge.copyWith(color: Colors.white70)),
      );
    }
    final idx = _idx;
    final text = idx >= 0 && idx < data.lines.length ? data.lines[idx].text : '';
    final motion = _motionFor(text, max(idx, 0));
    final next = idx + 1 < data.lines.length ? data.lines[idx + 1].text : null;
    final emoji = _mainEmoji(text);

    // Built once per line; the idle motion below only transforms it.
    final lineText = DefaultTextStyle(
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 38,
        height: 1.15,
        fontWeight: FontWeight.w900,
        color: Colors.white,
        shadows: [Shadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 8, offset: const Offset(0, 3))],
      ),
      child: LyricText(text.isEmpty ? '♪' : text, align: TextAlign.center, maxLines: 5),
    );

    return Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(painter: _ParticlePainter(_particles, _clock, _frame)),
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 64,
                  child: emoji == null
                      ? null
                      : TweenAnimationBuilder<double>(
                          key: ValueKey('emoji_$idx'),
                          tween: Tween(begin: 0, end: 1),
                          duration: const Duration(milliseconds: 700),
                          curve: Curves.elasticOut,
                          builder: (_, v, child) => Transform.rotate(
                            angle: (1 - v) * -0.8,
                            child: Transform.scale(scale: v, child: child),
                          ),
                          child: Text(emoji, style: const TextStyle(fontSize: 48)),
                        ),
                ),
                const SizedBox(height: 12),
                RepaintBoundary(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 600),
                    switchInCurve: motion == _Motion.dropDown ? Curves.bounceOut : Curves.easeOutBack,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, anim) {
                      final key = child.key;
                      final childIdx = key is ValueKey<String> ? _idxForKey(key) : idx;
                      final m = _motionFor(_textAt(childIdx), max(childIdx, 0));
                      return _transition(m, anim, childIdx == idx, child);
                    },
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.center,
                      children: [...previous, if (current != null) current],
                    ),
                    child: AnimatedBuilder(
                      key: ValueKey('line_$idx'),
                      animation: _frame,
                      child: lineText,
                      builder: (_, child) {
                        final t = _clock.elapsedMilliseconds / 1000;
                        var dx = 0.0, scale = 1.0 + _bass * 0.04;
                        final dy = sin(t * 1.6) * 6;
                        if (motion == _Motion.shake) dx = sin(t * 38) * (2 + _bass * 5);
                        if (motion == _Motion.heartbeat) {
                          scale *= 1 + 0.06 * pow(max(0.0, sin(t * 2 * pi * 1.2)), 8);
                        }
                        return Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.translationValues(dx, dy, 0)..scale(scale, scale),
                          child: child,
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 36),
                if (next != null)
                  Text(
                    next.isEmpty ? '♪' : next,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.bodyLarge.copyWith(color: Colors.white38),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _textAt(int i) {
    final lines = widget.data.lines;
    return i >= 0 && i < lines.length ? lines[i].text : '';
  }

  int _idxForKey(ValueKey<String> key) => int.tryParse(key.value.replaceFirst('line_', '')) ?? 0;

  /// Entering lines come in according to their motion; leaving lines exit the
  /// matching way (e.g. "go away" leaves to the left, "fall" drops down).
  Widget _transition(_Motion m, Animation<double> a, bool incoming, Widget child) {
    final fade = FadeTransition(opacity: a, child: child);
    Offset from;
    switch (m) {
      case _Motion.riseUp:
        from = incoming ? const Offset(0, 0.9) : const Offset(0, -0.9);
      case _Motion.dropDown:
        from = incoming ? const Offset(0, -1.1) : const Offset(0, 1.0);
      case _Motion.slideAway:
        from = incoming ? const Offset(1.2, 0) : const Offset(-1.2, 0);
      case _Motion.comeBack:
        from = incoming ? const Offset(-1.2, 0) : const Offset(1.2, 0);
      case _Motion.zoomIn:
      case _Motion.heartbeat:
      case _Motion.shake:
        return ScaleTransition(
          scale: Tween<double>(begin: incoming ? 0.2 : 1.5, end: 1).animate(a),
          child: fade,
        );
      case _Motion.spinIn:
        return RotationTransition(
          turns: Tween<double>(begin: incoming ? -0.35 : 0.35, end: 0).animate(a),
          child: ScaleTransition(scale: Tween<double>(begin: 0.3, end: 1).animate(a), child: fade),
        );
    }
    return SlideTransition(position: Tween<Offset>(begin: from, end: Offset.zero).animate(a), child: fade);
  }
}

/// Full-screen animated lyrics (from the lyrics ⋮ menu).
class AnimatedLyricsScreen extends ConsumerWidget {
  const AnimatedLyricsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(currentSongProvider).valueOrNull;
    final async = ref.watch(currentSongLyricsProvider);
    final data = async.isLoading ? LyricsData.empty : (async.valueOrNull ?? LyricsData.empty);
    return Scaffold(
      backgroundColor: Colors.black,
      body: PlayerBackground(
        song: song,
        strong: true,
        child: Stack(
          children: [
            Container(color: Colors.black.withValues(alpha: 0.2)),
            Positioned.fill(child: AnimatedLyricsStage(key: ValueKey('stage_${song?.id}'), data: data)),
            SafeArea(
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 30),
                  ),
                  Expanded(
                    child: MarqueeText(
                      song?.title ?? '',
                      align: TextAlign.center,
                      style: AppTextStyles.labelLarge.copyWith(color: Colors.white70),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}