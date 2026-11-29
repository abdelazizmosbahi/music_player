import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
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
  final String emoji;
  final double startMs;
  final double x;
  final double drift;
  final double spin;
  final double size;
  final bool rises;
  const _Particle(this.emoji, this.startMs, this.x, this.drift, this.spin, this.size, this.rises);
}

/// The animated lyrics "stage" (no background) — used full screen and inside
/// the lyrics screen when "Animated lyrics" is on in Settings.
class AnimatedLyricsStage extends ConsumerStatefulWidget {
  final LyricsData data;
  const AnimatedLyricsStage({super.key, required this.data});

  @override
  ConsumerState<AnimatedLyricsStage> createState() => _AnimatedLyricsStageState();
}

class _AnimatedLyricsStageState extends ConsumerState<AnimatedLyricsStage> with SingleTickerProviderStateMixin {
  static const _life = 2800.0;
  late final Ticker _ticker;
  double _now = 0;
  final _particles = <_Particle>[];
  final _rnd = Random();
  int _lineIdx = -2;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((e) {
      _now = e.inMilliseconds.toDouble();
      _particles.removeWhere((p) => _now - p.startMs > _life);
      if (mounted) setState(() {});
    })
      ..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _spawnFor(String line) {
    final seen = <String>{};
    for (final w in _wordsOf(line)) {
      final e = _emojiFor[w] ?? (w.endsWith('s') ? _emojiFor[w.substring(0, w.length - 1)] : null);
      if (e == null || !seen.add(e.$1) || seen.length > 3) continue;
      final n = 5 + _rnd.nextInt(4);
      for (var i = 0; i < n; i++) {
        _particles.add(_Particle(
          e.$1,
          _now + i * 90 + seen.length * 150,
          0.08 + _rnd.nextDouble() * 0.84,
          (_rnd.nextDouble() - 0.5) * 0.35,
          (_rnd.nextDouble() - 0.5) * 5,
          28 + _rnd.nextDouble() * 28,
          e.$2,
        ));
      }
    }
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
    final pos = ref.read(audioServiceProvider).position;
    final levels = ref.watch(visualizerProvider).valueOrNull ?? const <double>[];
    final bass = levels.isEmpty ? 0.0 : levels.take(5).reduce((a, b) => a + b) / 5;

    var idx = -1;
    for (var i = 0; i < data.lines.length; i++) {
      if (data.lines[i].timestamp <= pos) {
        idx = i;
      } else {
        break;
      }
    }
    if (idx != _lineIdx) {
      _lineIdx = idx;
      if (idx >= 0) _spawnFor(data.lines[idx].text);
    }
    final text = idx >= 0 ? data.lines[idx].text : '';
    final motion = _motionFor(text, max(idx, 0));
    final next = idx + 1 < data.lines.length ? data.lines[idx + 1].text : null;
    final emoji = _mainEmoji(text);
    final size = MediaQuery.of(context).size;
    final t = _now / 1000;

    // Continuous motion while the line is on screen.
    var dx = 0.0, dy = sin(t * 1.6) * 6, scale = 1.0 + bass * 0.05;
    if (motion == _Motion.shake) dx = sin(t * 38) * (2 + bass * 6);
    if (motion == _Motion.heartbeat) scale *= 1 + 0.06 * pow(max(0.0, sin(t * 2 * pi * 1.2)), 8);

    return Stack(
      children: [
        for (final p in _particles)
          Builder(builder: (_) {
            final k = ((_now - p.startMs) / _life).clamp(0.0, 1.0);
            if (k <= 0) return const SizedBox.shrink();
            final y = p.rises ? size.height * (0.85 - k * 0.85) : size.height * (-0.05 + k * 0.9);
            return Positioned(
              left: size.width * (p.x + p.drift * k) - p.size / 2,
              top: y,
              child: Opacity(
                opacity: (k < 0.15 ? k / 0.15 : 1 - (k - 0.15) / 0.85).clamp(0.0, 1.0),
                child: Transform.rotate(
                  angle: p.spin * k,
                  child: Text(p.emoji, style: TextStyle(fontSize: p.size)),
                ),
              ),
            );
          }),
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
                          builder: (_, v, __) => Transform.rotate(
                            angle: (1 - v) * -0.8,
                            child: Transform.scale(
                              scale: v,
                              child: Text(emoji, style: const TextStyle(fontSize: 48)),
                            ),
                          ),
                        ),
                ),
                const SizedBox(height: 12),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 650),
                  switchInCurve: motion == _Motion.dropDown ? Curves.bounceOut : Curves.easeOutBack,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, anim) {
                    final incoming = child.key == ValueKey('line_$idx');
                    final m = (child.key is ValueKey<String>) ? _motionFor(_textForKey(child.key!), _idxForKey(child.key!)) : motion;
                    return _transition(m, anim, incoming, child);
                  },
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.center,
                    children: [...previous, if (current != null) current],
                  ),
                  child: Transform.translate(
                    key: ValueKey('line_$idx'),
                    offset: Offset(dx, dy),
                    child: Transform.scale(
                      scale: scale,
                      child: DefaultTextStyle(
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 38,
                          height: 1.15,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          shadows: [
                            Shadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 12, offset: const Offset(0, 4)),
                            Shadow(color: Colors.white.withValues(alpha: 0.15 + bass * 0.35), blurRadius: 24),
                          ],
                        ),
                        child: LyricText(text.isEmpty ? '♪' : text, align: TextAlign.center, maxLines: 5),
                      ),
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

  String _textForKey(Key key) {
    final i = _idxForKey(key);
    final lines = widget.data.lines;
    return i >= 0 && i < lines.length ? lines[i].text : '';
  }

  int _idxForKey(Key key) {
    final v = (key as ValueKey<String>).value;
    return int.tryParse(v.replaceFirst('line_', '')) ?? 0;
  }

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
