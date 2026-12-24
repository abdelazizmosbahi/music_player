import '../era/era_mode.dart';
import '../../data/models/song_parts.dart';
import '../../services/tracklist_service.dart';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/lyrics_service.dart';
import '../../services/visualizer_service.dart';
import '../../shared_widgets/marquee_text.dart';
import '../player_theme/player_theme.dart';
import 'cover_color.dart';
import 'lyric_scenes.dart';

/// The animated lyrics "stage" — used full screen and inside the lyrics
/// screen when "Animated lyrics" is on in Settings.
///
/// Follows the meaning of each verse / chorus (not single words): every
/// part gets one scene (night city, rain on glass, sunrise…) picked from
/// its words, crossfading between parts, in the cover's colors. Words
/// appear with the voice, the scene pulses with the beat and every chorus
/// comes back a little bigger. Hold the screen to choose a scene yourself.
class AnimatedLyricsStage extends ConsumerStatefulWidget {
  final LyricsData data;
  const AnimatedLyricsStage({super.key, required this.data});

  @override
  ConsumerState<AnimatedLyricsStage> createState() => _AnimatedLyricsStageState();
}

class _AnimatedLyricsStageState extends ConsumerState<AnimatedLyricsStage> with TickerProviderStateMixin {
  /// Repaints the scene and word reveal (never calls setState).
  late final AnimationController _frame =
      AnimationController(vsync: this, duration: const Duration(seconds: 1))..repeat();
  late final AnimationController _fade = AnimationController(vsync: this, value: 1);
  final _clock = Stopwatch()..start();
  List<LyricPart> _plan = const [];
  int _idx = -2;
  int _part = -1;
  Scene? _from;
  double _lineStart = 0; // clock seconds when the current line started
  double _bass = 0;
  ProviderSubscription<AsyncValue<Duration>>? _posSub;
  ProviderSubscription<AsyncValue<List<double>>>? _vizSub;

  @override
  void initState() {
    super.initState();
    _replan();
    _posSub = ref.listenManual<AsyncValue<Duration>>(playerPositionProvider, (_, next) {
      final pos = next.valueOrNull;
      if (pos != null) _onPosition(pos);
    }, fireImmediately: true);
    _vizSub = ref.listenManual<AsyncValue<List<double>>>(visualizerProvider, (_, next) {
      final l = next.valueOrNull;
      if (l != null && l.length >= 5) _bass = _bass * 0.6 + 0.4 * (l.take(5).reduce((a, b) => a + b) / 5);
    });
  }

  @override
  void dispose() {
    _posSub?.close();
    _vizSub?.close();
    _frame.dispose();
    _fade.dispose();
    super.dispose();
  }

  void _replan() {
    final d = widget.data;
    final song = ref.read(currentSongProvider).valueOrNull;
    final mix = TracklistService.instance.active.value;
    _plan = d.synced
        ? planScenes(d.lines,
            choices: parseSceneChoices(d.meta['scenes']), tracklist: mix != null && mix.songId == song?.id)
        : const [];
  }

  @override
  void didUpdateWidget(covariant AnimatedLyricsStage old) {
    super.didUpdateWidget(old);
    if (!identical(old.data, widget.data)) {
      _replan();
      _idx = -2;
      _part = -1;
      _onPosition(ref.read(audioServiceProvider).position);
    }
  }

  int _partOf(int line) {
    for (var i = _plan.length - 1; i >= 0; i--) {
      if (line >= _plan[i].firstLine) return i;
    }
    return 0;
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
    final into = idx >= 0 ? (pos - lines[idx].timestamp).inMilliseconds / 1000 : 0.0;
    _lineStart = _clock.elapsedMilliseconds / 1000 - into.clamp(0, 2);
    final part = _plan.isEmpty ? -1 : _partOf(max(idx, 0));
    if (part != _part) {
      _from = _part >= 0 && _part < _plan.length ? _plan[_part].scene : null;
      _part = part;
      if (_from != null && _from != _plan[part].scene) {
        _fade.duration = Duration(milliseconds: calmLyricEffects.value ? 2600 : 1400);
        _fade.forward(from: 0);
      } else {
        _fade.value = 1;
      }
    }
    if (mounted) setState(() {}); // the only rebuild: once per line
  }

  Future<void> _chooseScene(Song song) async {
    if (_part < 0 || _part >= _plan.length) return;
    final part = _plan[_part];
    final auto = Scene.forTheme(part.theme);
    final picked = await showModalBottomSheet<Object>(
      context: context,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(part.chorus ? 'Scene for this chorus' : 'Scene for this part',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded),
              title: Text('Automatic (${auto.label})'),
              trailing: part.manual ? null : const Icon(Icons.check_rounded, color: AppColors.accent),
              onTap: () => Navigator.pop(c, 'auto'),
            ),
            for (final s in Scene.values)
              ListTile(
                leading: Icon(s.icon),
                title: Text(s.label),
                trailing: part.manual && part.scene == s ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
                onTap: () => Navigator.pop(c, s),
              ),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final choices = parseSceneChoices(widget.data.meta['scenes']);
    final key = part.start.inMilliseconds;
    if (picked is Scene) {
      choices[key] = picked;
    } else {
      choices.remove(key);
    }
    final data = widget.data.withMeta('scenes', choices.isEmpty ? null : sceneChoicesToText(choices));
    final scene = picked is Scene ? picked : auto;
    setState(() {
      _from = part.scene;
      _plan = [
        for (var i = 0; i < _plan.length; i++) i == _part ? _plan[i].withScene(scene, manual: picked is Scene) : _plan[i],
      ];
      _fade.forward(from: 0);
    });
    // Saved with the lyrics (in the song file when possible).
    await LyricsService.instance.save(song, data, requestPermission: false);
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
    final song = ref.watch(currentSongProvider).valueOrNull;
    final base = (song == null ? null : ref.watch(coverColorProvider(song)).valueOrNull) ??
        HSLColor.fromAHSL(1, ((song?.title ?? '').hashCode % 360).abs().toDouble(), 0.5, 0.35).toColor();
    final hsl = HSLColor.fromColor(base);
    final second = hsl.withHue((hsl.hue + 40) % 360).toColor();
    final idx = _idx;
    final lines = data.lines;
    final text = idx >= 0 && idx < lines.length ? lyricDisplay(lines[idx].text) : '';
    final next = idx + 1 < lines.length ? lyricDisplay(lines[idx + 1].text) : null;
    final part = _part >= 0 && _part < _plan.length ? _plan[_part] : null;
    final scene = part?.scene ?? Scene.calmWaves;
    final energy = part == null || !part.chorus ? 0.0 : 1.0 + min(part.repeat, 3) * 0.5;
    // Line length → how fast its words appear.
    final lineSecs = idx >= 0 && idx + 1 < lines.length
        ? ((lines[idx + 1].timestamp - lines[idx].timestamp).inMilliseconds / 1000).clamp(0.8, 8.0)
        : 3.0;
    final words = text.isEmpty ? const ['♪'] : text.split(RegExp(r'\s+'));
    final revealSecs = min(lineSecs * 0.75, words.length * 0.38);
    final fontSize = 34.0 * (part?.chorus == true ? 1.1 + min(part!.repeat, 3) * 0.06 : 1.0);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: song == null ? null : () => _chooseScene(song),
      child: ValueListenableBuilder<bool>(
        valueListenable: calmLyricEffects,
        builder: (context, calm, _) => AnimatedBuilder(
          animation: _frame,
          builder: (context, _) {
            final t = _clock.elapsedMilliseconds / 1000;
            final beat = calm ? 0.0 : _bass.clamp(0.0, 1.0);
            final f = Curves.easeInOut.transform(_fade.value);
            // Gentle camera drift (none with calm effects).
            final cam = calm ? 1.0 : 1.06 + sin(t * 0.15) * 0.02 + beat * 0.015;
            final sceneLayer = Transform(
              alignment: Alignment.center,
              transform: Matrix4.translationValues(calm ? 0 : sin(t * 0.11) * 10, calm ? 0 : cos(t * 0.09) * 8, 0)
                ..scale(cam, cam),
              child: Stack(fit: StackFit.expand, children: [
                if (_from != null && f < 1)
                  CustomPaint(
                    painter: ScenePainter(
                        scene: _from!, t: calm ? t * 0.5 : t, beat: beat, energy: energy, a: base, b: second, opacity: 1),
                  ),
                CustomPaint(
                  painter: ScenePainter(
                      scene: scene, t: calm ? t * 0.5 : t, beat: beat, energy: energy, a: base, b: second, opacity: f),
                ),
              ]),
            );
            final shown = ((t - _lineStart) / max(revealSecs, 0.01) * words.length).clamp(0.0, words.length.toDouble());
            final pulse = calm ? 1.0 : 1 + beat * 0.05;
            return Stack(fit: StackFit.expand, children: [
              RepaintBoundary(child: ClipRect(child: sceneLayer)),
              // Keeps the words readable on bright scenes.
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(radius: 0.9, colors: [Color(0x66000000), Color(0x11000000)]),
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Transform.scale(
                      scale: pulse,
                      child: RichText(
                        textAlign: TextAlign.center,
                        maxLines: 5,
                        text: TextSpan(
                          style: eraLyricStyle(
                            ref.read(currentSongProvider).valueOrNull,
                            TextStyle(
                              fontSize: fontSize,
                              height: 1.18,
                              fontWeight: FontWeight.w900,
                              shadows: const [Shadow(color: Colors.black54, blurRadius: 10, offset: Offset(0, 3))],
                            ),
                          ),
                          children: [
                            for (var i = 0; i < words.length; i++)
                              TextSpan(
                                text: i == 0 ? words[i] : ' ${words[i]}',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: (0.18 + 0.82 * (shown - i).clamp(0.0, 1.0))),
                                ),
                              ),
                          ],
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
                  ]),
                ),
              ),
              if (part != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 24,
                  child: Opacity(
                    opacity: 0.55,
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(scene.icon, size: 14, color: Colors.white70),
                      const SizedBox(width: 6),
                      Text('${scene.label}${part.chorus ? ' · chorus' : ''} · hold to change',
                          style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    ]),
                  ),
                ),
            ]);
          },
        ),
      ),
    );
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
                    child: Builder(builder: (_) {
                      // The album's title lettering (item 19), like its visualizers.
                      final era = EraMode.of(song);
                      final base = AppTextStyles.labelLarge.copyWith(color: Colors.white70);
                      return MarqueeText(
                        era?.text(song?.title ?? '') ?? song?.title ?? '',
                        align: TextAlign.center,
                        style: era?.style(base.copyWith(fontSize: 18)) ?? base,
                      );
                    }),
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