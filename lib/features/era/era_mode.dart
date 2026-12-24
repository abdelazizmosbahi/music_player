import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../services/app_features.dart';
import '../lyrics/lyric_scenes.dart' show calmLyricEffects;

/// Item 19: each album era gets its own look (colors, font, a moving motif).
/// All designs are original: palettes and abstract shapes, no album artwork
/// or logos.
enum Motif { bubbles, rays, grain, fog, float, pulse, snow, stars }

class Era {
  final String key, name;
  final List<Color> colors; // background gradient, top → bottom
  final Color accent;
  final TextStyle Function(TextStyle) font;
  final Motif motif;
  const Era(this.key, this.name, this.colors, this.accent, this.font, this.motif);
}

TextStyle _same(TextStyle s) => s;

final eras = <Era>[
  Era('myworld', 'Bright debut', const [Color(0xFF5B3FD1), Color(0xFF1E1B4B)], const Color(0xFF8EC5FF),
      (s) => GoogleFonts.nunito(textStyle: s, fontWeight: FontWeight.w800), Motif.bubbles),
  Era('believe', 'Spotlight', const [Color(0xFF7A0E16), Color(0xFF120406)], const Color(0xFFFF5A5F),
      (s) => GoogleFonts.oswald(textStyle: s, fontWeight: FontWeight.w600, letterSpacing: 0.5), Motif.rays),
  Era('journals', 'Notebook', const [Color(0xFF6B4E31), Color(0xFF1F160D)], const Color(0xFFE8C99B),
      (s) => GoogleFonts.playfairDisplay(textStyle: s, fontStyle: FontStyle.italic), Motif.grain),
  Era('purpose', 'Stone & mist', const [Color(0xFF5C5F63), Color(0xFF111213)], const Color(0xFFDADDE0),
      (s) => GoogleFonts.montserrat(textStyle: s, fontWeight: FontWeight.w300, letterSpacing: 3), Motif.fog),
  Era('changes', 'Pastel', const [Color(0xFFB57FA6), Color(0xFF3B3557)], const Color(0xFFFFD1E8),
      (s) => GoogleFonts.quicksand(textStyle: s, fontWeight: FontWeight.w700), Motif.float),
  Era('justice', 'Steel & spark', const [Color(0xFF1C2E4A), Color(0xFF070B12)], const Color(0xFFFFB347),
      (s) => GoogleFonts.bebasNeue(textStyle: s, letterSpacing: 1.5), Motif.pulse),
  Era('swag', 'Sand & tape', const [Color(0xFF6E6A4A), Color(0xFF191812)], const Color(0xFFE9DFB4),
      (s) => GoogleFonts.spaceMono(textStyle: s, fontWeight: FontWeight.w700), Motif.grain),
  Era('holiday', 'Winter', const [Color(0xFF0F4A3A), Color(0xFF07140F)], const Color(0xFFFF6B6B),
      (s) => GoogleFonts.playfairDisplay(textStyle: s, fontWeight: FontWeight.w700), Motif.snow),
  // By decade, for everything else.
  Era('y70', '70s warm', const [Color(0xFF9A4F1B), Color(0xFF2A1406)], const Color(0xFFFFC46B),
      (s) => GoogleFonts.righteous(textStyle: s), Motif.float),
  Era('y80', '80s neon', const [Color(0xFF6A1B9A), Color(0xFF0B0320)], const Color(0xFF00E5FF),
      (s) => GoogleFonts.orbitron(textStyle: s, fontWeight: FontWeight.w700), Motif.stars),
  Era('y90', '90s', const [Color(0xFF00695C), Color(0xFF1A0B2E)], const Color(0xFFFFEB3B),
      (s) => GoogleFonts.archivoBlack(textStyle: s), Motif.pulse),
  Era('y00', '2000s chrome', const [Color(0xFF455A7A), Color(0xFF0D1220)], const Color(0xFFB3E5FC),
      (s) => GoogleFonts.exo2(textStyle: s, fontWeight: FontWeight.w700), Motif.rays),
  Era('y10', '2010s', const [Color(0xFF37474F), Color(0xFF0E1215)], const Color(0xFF80CBC4), _same, Motif.fog),
  Era('y20', '2020s', const [Color(0xFF3E2C5E), Color(0xFF0D0916)], const Color(0xFFCE93D8), _same, Motif.float),
];

Era? eraByKey(String? k) => eras.where((e) => e.key == k).firstOrNull;

/// [base] in the title font of era [key] (plain when there is none).
TextStyle eraTitleStyle(String? key, TextStyle base) => eraByKey(key)?.font(base) ?? base;

class EraMode {
  static const _prefs = 'era_override_v1';
  static final overrides = ValueNotifier<Map<String, String>>({}); // album → era key ('off' = none)

  static Future<void> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_prefs);
      if (raw != null) overrides.value = (jsonDecode(raw) as Map).cast<String, String>();
    } catch (_) {}
  }

  static Future<void> setOverride(String album, String? key) async {
    final m = Map<String, String>.from(overrides.value);
    key == null ? m.remove(album) : m[album] = key;
    overrides.value = m;
    await (await SharedPreferences.getInstance()).setString(_prefs, jsonEncode(m));
  }

  /// The era picked from the album and year (no override).
  static Era? auto(Song s) {
    final t = '${s.album} ${s.filePath}'.toLowerCase();
    const albums = {
      'my world': 'myworld', 'never say never': 'myworld', 'believe': 'believe', 'journals': 'journals',
      'purpose': 'purpose', 'changes': 'changes', 'justice': 'justice', 'swag': 'swag',
      'mistletoe': 'holiday', 'christmas': 'holiday',
    };
    for (final e in albums.entries) {
      if (t.contains(e.key)) return eraByKey(e.value);
    }
    final y = s.year;
    if (y < 1965 || y > 2100) return null;
    if (y < 1980) return eraByKey('y70');
    if (y < 1990) return eraByKey('y80');
    if (y < 2000) return eraByKey('y90');
    if (y < 2010) return eraByKey('y00');
    if (y < 2020) return eraByKey('y10');
    return eraByKey('y20');
  }

  static Era? of(Song? s) {
    if (s == null || !AppFeatures.isOn(Feature.eraMode)) return null;
    final o = overrides.value[s.album];
    if (o == 'off') return null;
    return eraByKey(o) ?? auto(s);
  }
}

/// The era background: gradient plus its motif, still when Calm effects is on.
class EraBackground extends StatefulWidget {
  final Era era;
  final Widget child;
  const EraBackground({super.key, required this.era, required this.child});

  @override
  State<EraBackground> createState() => _EraBackgroundState();
}

class _EraBackgroundState extends State<EraBackground> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 24));

  void _calm() => calmLyricEffects.value ? _c.stop() : _c.repeat();

  @override
  void initState() {
    super.initState();
    calmLyricEffects.addListener(_calm);
    _calm();
  }

  @override
  void dispose() {
    calmLyricEffects.removeListener(_calm);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.era;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 600),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: e.colors),
      ),
      child: Stack(fit: StackFit.expand, children: [
        RepaintBoundary(
          child: IgnorePointer(
            child: CustomPaint(painter: _MotifPainter(e.motif, e.accent, _c)),
          ),
        ),
        RepaintBoundary(child: widget.child),
      ]),
    );
  }
}

class _MotifPainter extends CustomPainter {
  final Motif motif;
  final Color accent;
  final Animation<double> t;
  _MotifPainter(this.motif, this.accent, this.t) : super(repaint: t);

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value, w = size.width, h = size.height;
    final rnd = Random(7);
    final p = Paint();
    switch (motif) {
      case Motif.bubbles:
        for (var i = 0; i < 14; i++) {
          final x = rnd.nextDouble() * w, r = 10 + rnd.nextDouble() * 34, sp = 0.5 + rnd.nextDouble();
          final y = h - ((v * sp + rnd.nextDouble()) % 1) * (h + 80) + 40;
          p.color = accent.withOpacity(0.07);
          canvas.drawCircle(Offset(x + sin(v * 6 + i) * 12, y), r, p);
        }
      case Motif.rays:
        final c = Offset(w / 2, -h * 0.1);
        for (var i = 0; i < 7; i++) {
          final a = pi / 2 + sin(v * 2 * pi + i) * 0.5 + (i - 3) * 0.16;
          final path = Path()
            ..moveTo(c.dx, c.dy)
            ..lineTo(c.dx + cos(a - 0.04) * h * 1.4, c.dy + sin(a - 0.04) * h * 1.4)
            ..lineTo(c.dx + cos(a + 0.04) * h * 1.4, c.dy + sin(a + 0.04) * h * 1.4)
            ..close();
          p.color = accent.withOpacity(0.05);
          canvas.drawPath(path, p);
        }
      case Motif.grain:
        final g = Random((v * 40).floor()); // changes ~2× a second
        p.color = accent.withOpacity(0.08);
        for (var i = 0; i < 260; i++) {
          canvas.drawCircle(Offset(g.nextDouble() * w, g.nextDouble() * h), 0.8 + g.nextDouble(), p);
        }
      case Motif.fog:
        p.maskFilter = const MaskFilter.blur(BlurStyle.normal, 60);
        for (var i = 0; i < 4; i++) {
          final x = ((v + i * 0.27) % 1) * (w + 400) - 200;
          p.color = accent.withOpacity(0.06);
          canvas.drawCircle(Offset(x, h * (0.25 + i * 0.18)), 160, p);
        }
      case Motif.float:
        p.maskFilter = const MaskFilter.blur(BlurStyle.normal, 40);
        for (var i = 0; i < 5; i++) {
          final a = v * 2 * pi + i * 1.3;
          p.color = accent.withOpacity(0.08);
          canvas.drawCircle(Offset(w * (0.2 + 0.15 * i) + cos(a) * 30, h * (0.2 + 0.13 * i) + sin(a) * 40), 90, p);
        }
      case Motif.pulse:
        p
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2;
        for (var i = 0; i < 3; i++) {
          final f = (v * 6 + i / 3) % 1;
          p.color = accent.withOpacity(0.12 * (1 - f));
          canvas.drawCircle(Offset(w / 2, h * 0.32), 60 + f * w * 0.7, p);
        }
      case Motif.snow:
        p.color = Colors.white.withOpacity(0.25);
        for (var i = 0; i < 40; i++) {
          final x = rnd.nextDouble() * w, sp = 0.6 + rnd.nextDouble();
          final y = ((v * sp * 3 + rnd.nextDouble()) % 1) * h;
          canvas.drawCircle(Offset(x + sin(v * 20 + i) * 8, y), 1.5 + rnd.nextDouble() * 2, p);
        }
      case Motif.stars:
        for (var i = 0; i < 50; i++) {
          final tw = (sin(v * 2 * pi * 4 + i * 1.7) + 1) / 2;
          p.color = accent.withOpacity(0.05 + 0.2 * tw);
          canvas.drawCircle(Offset(rnd.nextDouble() * w, rnd.nextDouble() * h * 0.7), 1.2, p);
        }
    }
  }

  @override
  bool shouldRepaint(_MotifPainter old) => old.motif != motif || old.accent != accent;
}

/// Player menu: pick this album's era (or Automatic / None).
Future<void> showEraPicker(BuildContext context, Song song) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (ctx) => ValueListenableBuilder<Map<String, String>>(
      valueListenable: EraMode.overrides,
      builder: (_, o, __) {
        final current = o[song.album];
        final auto = EraMode.auto(song);
        Widget tile(String? key, String title, String sub, List<Color> colors) => ListTile(
              leading: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: LinearGradient(colors: colors, begin: Alignment.topCenter, end: Alignment.bottomCenter),
                ),
              ),
              title: Text(title),
              subtitle: Text(sub),
              trailing: current == key ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
              onTap: () => EraMode.setOverride(song.album, key),
            );
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 18, 8, 24), children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('Era for "${song.album.isEmpty ? 'this album' : song.album}"',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 8),
            tile(null, 'Automatic', auto == null ? 'No era found: normal player theme' : 'From album and year: ${auto.name}',
                auto?.colors ?? const [Colors.grey, Colors.black]),
            tile('off', 'None', 'Normal player theme for this album', const [Color(0xFF333333), Color(0xFF111111)]),
            for (final e in eras) tile(e.key, e.name, _motifLabel(e.motif), e.colors),
          ]),
        );
      },
    ),
  );
}

String _motifLabel(Motif m) => switch (m) {
      Motif.bubbles => 'Rising bubbles',
      Motif.rays => 'Light rays',
      Motif.grain => 'Paper grain',
      Motif.fog => 'Drifting mist',
      Motif.float => 'Soft floating light',
      Motif.pulse => 'Pulse rings',
      Motif.snow => 'Snow',
      Motif.stars => 'Twinkling stars',
    };
