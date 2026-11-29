import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/visualizer_service.dart';
import '../../shared_widgets/album_art_display.dart';
import '../lyrics/cover_color.dart';
import '../player_theme/player_theme.dart';

/// How the artwork area of Now Playing looks.
enum PlayerStyle {
  cover('Cover', Icons.crop_square_rounded, false),
  vinyl('Vinyl', Icons.album_rounded, false),
  circleSpectrum('Circle spectrum', Icons.blur_circular_rounded, true),
  bars('Bars', Icons.equalizer_rounded, true),
  pulse('Pulse', Icons.radio_button_checked_rounded, true);

  const PlayerStyle(this.label, this.icon, this.usesVisualizer);
  final String label;
  final IconData icon;
  final bool usesVisualizer;
}

class PlayerStyleNotifier extends StateNotifier<PlayerStyle> {
  PlayerStyleNotifier() : super(PlayerStyle.cover) {
    SharedPreferences.getInstance().then((p) {
      final name = p.getString(_key);
      if (mounted && name != null) {
        state = PlayerStyle.values.firstWhere((s) => s.name == name, orElse: () => PlayerStyle.cover);
      }
    });
  }
  static const _key = 'player_style';

  Future<void> set(PlayerStyle s) async {
    state = s;
    (await SharedPreferences.getInstance()).setString(_key, s.name);
  }
}

final playerStyleProvider =
    StateNotifierProvider<PlayerStyleNotifier, PlayerStyle>((ref) => PlayerStyleNotifier());

/// Bottom sheet to pick a style (asks for the visualizer permission when needed).
Future<void> showPlayerStylePicker(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF1E1E1E),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Consumer(builder: (ctx, ref, _) {
      final current = ref.watch(playerStyleProvider);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Player style', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  for (final s in PlayerStyle.values)
                    ChoiceChip(
                      avatar: Icon(s.icon, size: 18),
                      label: Text(s.label),
                      selected: s == current,
                      onSelected: (_) async {
                        await ref.read(playerStyleProvider.notifier).set(s);
                        if (s.usesVisualizer && !await VisualizerService.ensurePermission()) {
                          if (!ctx.mounted) return;
                          final ask = await showDialog<bool>(
                            context: ctx,
                            builder: (d) => AlertDialog(
                              title: const Text('Make it react to the music?'),
                              content: const Text(
                                'To read the music LocalWave is playing, Android requires the '
                                '"microphone" permission. Nothing is recorded or sent anywhere.\n\n'
                                'Without it, the animation is simulated instead of following the sound.',
                              ),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Simulated')),
                                FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Allow')),
                              ],
                            ),
                          );
                          if (ask == true) await VisualizerService.ensurePermission(ask: true);
                          ref.invalidate(visualizerProvider);
                        }
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    }),
  );
}

/// The artwork area in the chosen style.
class PlayerArtwork extends ConsumerWidget {
  final Song song;
  final double size;
  const PlayerArtwork({super.key, required this.song, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(playerStyleProvider);
    final cover = AlbumArtDisplay(
      songId: int.tryParse(song.id),
      artPath: song.albumArtPath,
      title: song.title,
      size: size,
      borderRadius: 20,
    );
    switch (style) {
      case PlayerStyle.cover:
        return cover;
      case PlayerStyle.vinyl:
        return _Vinyl(song: song, size: size);
      case PlayerStyle.circleSpectrum:
        return _CircleSpectrum(song: song, size: size);
      case PlayerStyle.bars:
        return _Bars(song: song, size: size);
      case PlayerStyle.pulse:
        return _Pulse(song: song, size: size);
    }
  }
}

Color _accent(WidgetRef ref, Song song) =>
    ref.watch(coverColorProvider(song)).valueOrNull?.withValues(alpha: 1) ?? const Color(0xFF1ED760);

/// Light version of the cover color for bars / glows.
Color _bright(Color c) {
  final h = HSLColor.fromColor(c);
  return h.withLightness(max(h.lightness, 0.62)).withSaturation(min(1, h.saturation + 0.2)).toColor();
}

class _RoundArt extends ConsumerWidget {
  final Song song;
  final double size;
  const _RoundArt({required this.song, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Uint8List? bytes = ref.watch(coverBytesProvider(song)).valueOrNull;
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: bytes != null
            ? Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true)
            : Container(
                color: const Color(0xFF1ED760),
                child: Icon(Icons.music_note_rounded, size: size * 0.4, color: Colors.black54),
              ),
      ),
    );
  }
}

// ─── Vinyl ──────────────────────────────────────────────────────

class _Vinyl extends ConsumerStatefulWidget {
  final Song song;
  final double size;
  const _Vinyl({required this.song, required this.size});

  @override
  ConsumerState<_Vinyl> createState() => _VinylState();
}

class _VinylState extends ConsumerState<_Vinyl> with SingleTickerProviderStateMixin {
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(seconds: 4));

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playing = ref.watch(isPlayingProvider).valueOrNull ?? false;
    if (playing && !_spin.isAnimating) _spin.repeat();
    if (!playing && _spin.isAnimating) _spin.stop(); // stays where it is
    final s = widget.size;
    final disc = s * 0.92;

    return SizedBox(
      width: s,
      height: s,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: (s - disc) / 2,
            child: RotationTransition(
              turns: _spin,
              child: SizedBox(
                width: disc,
                height: disc,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(size: Size.square(disc), painter: _DiscPainter()),
                    _RoundArt(song: widget.song, size: disc * 0.38),
                    Container(
                      width: disc * 0.04,
                      height: disc * 0.04,
                      decoration: const BoxDecoration(color: Color(0xFF111111), shape: BoxShape.circle),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Tonearm: swings onto the record when playing, lifts off on pause.
          Positioned(
            right: 0,
            top: 0,
            child: AnimatedRotation(
              // Needle on the grooves when playing; parked off the record when paused.
              turns: playing ? 0.03 : -0.04,
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeInOutCubic,
              alignment: const Alignment(0.55, -0.82),
              child: CustomPaint(size: Size(s * 0.36, s * 0.78), painter: _TonearmPainter()),
            ),
          ),
        ],
      ),
    );
  }
}

class _DiscPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFF0D0D0D));
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = const Color(0xFF262626);
    for (var gr = r * 0.97; gr > r * 0.42; gr -= r * 0.025) {
      canvas.drawCircle(c, gr, groove);
    }
    // Sheen that rotates with the disc.
    final sheen = Paint()
      ..shader = SweepGradient(
        colors: const [
          Color(0x00FFFFFF), Color(0x22FFFFFF), Color(0x00FFFFFF),
          Color(0x00FFFFFF), Color(0x18FFFFFF), Color(0x00FFFFFF),
        ],
        stops: const [0.0, 0.08, 0.18, 0.5, 0.58, 0.68],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r, sheen);
    canvas.drawCircle(
      c,
      r - 1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0x33FFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

class _TonearmPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final pivot = Offset(size.width * 0.78, size.height * 0.09);
    final elbow = Offset(size.width * 0.70, size.height * 0.72);
    final head = Offset(size.width * 0.30, size.height * 0.94);
    final arm = Paint()
      ..color = const Color(0xFFC9C9C9)
      ..strokeWidth = size.width * 0.05
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(Path()..moveTo(pivot.dx, pivot.dy)..lineTo(elbow.dx, elbow.dy)..lineTo(head.dx, head.dy), arm);
    // Base + counterweight
    canvas.drawCircle(pivot, size.width * 0.16, Paint()..color = const Color(0xFF2B2B2B));
    canvas.drawCircle(pivot, size.width * 0.09, Paint()..color = const Color(0xFF9E9E9E));
    // Headshell
    canvas.save();
    canvas.translate(head.dx, head.dy);
    canvas.rotate(-0.5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: size.width * 0.22, height: size.width * 0.13),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFFE0E0E0),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

// ─── Circle spectrum ────────────────────────────────────────────

class _CircleSpectrum extends ConsumerWidget {
  final Song song;
  final double size;
  const _CircleSpectrum({required this.song, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final levels = ref.watch(visualizerProvider).valueOrNull ?? const <double>[];
    final color = _bright(_accent(ref, song));
    final bass = levels.isEmpty ? 0.0 : (levels.take(6).reduce((a, b) => a + b) / 6);
    final art = size * 0.64;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(size: Size.square(size), painter: _RadialPainter(levels, color, art / 2)),
          Transform.scale(
            scale: 1 + bass * 0.06,
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: color.withValues(alpha: 0.25 + bass * 0.4), blurRadius: 30 + bass * 30)],
              ),
              child: _RoundArt(song: song, size: art),
            ),
          ),
        ],
      ),
    );
  }
}

class _RadialPainter extends CustomPainter {
  final List<double> levels;
  final Color color;
  final double inner;
  _RadialPainter(this.levels, this.color, this.inner);

  @override
  void paint(Canvas canvas, Size size) {
    if (levels.isEmpty) return;
    final c = size.center(Offset.zero);
    // Bars reach ~55% of the space around the cover (was 100%: too tall).
    final maxLen = (size.width / 2 - inner - 6) * 0.55;
    // Mirror the bands so the ring is symmetric (bass at the top and bottom).
    final mirrored = [...levels, ...levels.reversed];
    final n = mirrored.length;
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = max(2.0, 2 * pi * inner / n * 0.55);
    for (var i = 0; i < n; i++) {
      final a = -pi / 2 + 2 * pi * i / n;
      final len = 4 + mirrored[i] * maxLen;
      final dir = Offset(cos(a), sin(a));
      paint.color = Color.lerp(color.withValues(alpha: 0.55), color, mirrored[i])!;
      canvas.drawLine(c + dir * (inner + 6), c + dir * (inner + 6 + len), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RadialPainter old) => true;
}

// ─── Bars ───────────────────────────────────────────────────────

class _Bars extends ConsumerWidget {
  final Song song;
  final double size;
  const _Bars({required this.song, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final levels = ref.watch(visualizerProvider).valueOrNull ?? const <double>[];
    final color = _bright(_accent(ref, song));
    final art = size * 0.74;
    return SizedBox(
      width: size,
      height: size,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AlbumArtDisplay(
            songId: int.tryParse(song.id),
            artPath: song.albumArtPath,
            title: song.title,
            size: art,
            borderRadius: 16,
          ),
          SizedBox(height: size * 0.04),
          CustomPaint(size: Size(size, size * 0.2), painter: _BarsPainter(levels, color)),
        ],
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  final List<double> levels;
  final Color color;
  _BarsPainter(this.levels, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (levels.isEmpty) return;
    const count = 32;
    final gap = size.width / count * 0.3;
    final w = size.width / count - gap;
    final mid = size.height * 0.62;
    for (var i = 0; i < count; i++) {
      final v = levels[(i * levels.length / count).floor()];
      final h = max(3.0, v * mid);
      final x = i * (w + gap) + gap / 2;
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [color.withValues(alpha: 0.6), color],
        ).createShader(Rect.fromLTWH(x, mid - h, w, h));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, mid - h, w, h), Radius.circular(w / 2)),
        paint,
      );
      // Soft reflection below.
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, mid + 3, w, h * 0.45), Radius.circular(w / 2)),
        Paint()..color = color.withValues(alpha: 0.15),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BarsPainter old) => true;
}

// ─── Pulse ──────────────────────────────────────────────────────

class _Pulse extends ConsumerWidget {
  final Song song;
  final double size;
  const _Pulse({required this.song, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final levels = ref.watch(visualizerProvider).valueOrNull ?? const <double>[];
    final color = _bright(_accent(ref, song));
    final bass = levels.isEmpty ? 0.0 : (levels.take(5).reduce((a, b) => a + b) / 5);
    final art = size * 0.82;
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Expanding rings on the beat.
            for (var k = 0; k < 3; k++)
              Container(
                width: art * (1.02 + bass * (0.10 + k * 0.07)),
                height: art * (1.02 + bass * (0.10 + k * 0.07)),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24 + k * 6.0),
                  border: Border.all(color: color.withValues(alpha: (0.35 - k * 0.1) * bass), width: 2),
                ),
              ),
            Transform.scale(
              scale: 1 + bass * 0.05,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(color: color.withValues(alpha: 0.2 + bass * 0.5), blurRadius: 24 + bass * 40, spreadRadius: bass * 6),
                  ],
                ),
                child: AlbumArtDisplay(
                  songId: int.tryParse(song.id),
                  artPath: song.albumArtPath,
                  title: song.title,
                  size: art,
                  borderRadius: 20,
                  showShadow: false,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
