import '../../shared_widgets/album_art_placeholder.dart';
import 'dart:ui' show ImageFilter;
import 'dart:typed_data';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../services/app_features.dart';
import '../lyrics/lyric_scenes.dart' show calmLyricEffects;

/// Item 19: each album era gets its own look. Album eras take the playing
/// song's own cover (blurred) and a title font close to the album's
/// lettering; decade eras keep a palette and a moving motif.
enum Motif { bubbles, rays, grain, fog, float, pulse, snow, stars }

class Era {
  final String key, name;
  final List<Color> colors; // background gradient, top → bottom (no cover)
  final Color accent;
  final String font; // Google Fonts family; '' = app font
  final FontWeight weight;
  final double spacing;
  final bool caps, italic;
  final Motif? motif; // null = the song's cover, no motif
  const Era(this.key, this.name, this.colors, this.accent, this.font, this.motif,
      {this.weight = FontWeight.w700, this.spacing = 0, this.caps = false, this.italic = false});

  bool get album => motif == null;

  /// [base] in this era's title font (or the one you picked for it).
  TextStyle style(TextStyle base) {
    final family = EraFonts.of(this);
    if (family.isEmpty) return base;
    final f = EraFonts.choices.where((c) => c.family == family).firstOrNull;
    try {
      return GoogleFonts.getFont(family,
          textStyle: base,
          fontWeight: f?.weight ?? weight,
          letterSpacing: f?.spacing ?? spacing,
          fontStyle: (f?.italic ?? italic) ? FontStyle.italic : null);
    } catch (_) {
      return base;
    }
  }

  /// [t] as this era writes titles (some albums are all capitals).
  String text(String t) => (EraFonts.choices.where((c) => c.family == EraFonts.of(this)).firstOrNull?.caps ?? caps)
      ? t.toUpperCase()
      : t;
}

/// Album lettering → nearest Google Fonts. Purpose is RETNA's hand brush
/// lettering, Justice heavy capitals: no exact font exists, so these are
/// close looks you can change per album.
final eras = <Era>[
  Era('myworld', 'My World', const [Color(0xFF7FB2E0), Color(0xFF1E3A6E)], const Color(0xFFBFE0FF), 'Comfortaa', null,
      weight: FontWeight.w700),
  Era('believe', 'Believe', const [Color(0xFF2B3A42), Color(0xFF0E1215)], const Color(0xFFE8C547), 'Josefin Sans', null,
      weight: FontWeight.w300, spacing: 5, caps: true),
  Era('journals', 'Journals', const [Color(0xFF8C8580), Color(0xFF1A1A1A)], const Color(0xFFEDEDED), 'Homemade Apple', null,
      weight: FontWeight.w400),
  Era('purpose', 'Purpose', const [Color(0xFF7F7F7F), Color(0xFF0A0A0A)], const Color(0xFFEDEDED), 'Permanent Marker', null,
      weight: FontWeight.w400, spacing: 1, caps: true),
  // Changes: white graffiti-tag capitals, sharp triangular strokes (the C is a "<").
  Era('changes', 'Changes', const [Color(0xFFE0453A), Color(0xFF3A0E0B)], const Color(0xFFFFE3DE), 'Sedgwick Ave Display', null,
      weight: FontWeight.w400, spacing: 1, caps: true),
  // Justice: ultra-heavy packed capitals with angled notches cut in.
  Era('justice', 'Justice', const [Color(0xFF1E4E79), Color(0xFF050B14)], const Color(0xFF8FD3FF), 'Dela Gothic One', null,
      weight: FontWeight.w400, spacing: 0, caps: true),
  Era('swag', 'SWAG', const [Color(0xFF555555), Color(0xFF000000)], const Color(0xFFD9D9D9), 'Cormorant Garamond', null,
      weight: FontWeight.w600, spacing: 3, caps: true),
  Era('swag2', 'SWAG II', const [Color(0xFFF4C2C2), Color(0xFF3A2526)], const Color(0xFFF4C2C2), 'DM Serif Display', null,
      weight: FontWeight.w400, spacing: 2, caps: true),
  Era('holiday', 'Under the Mistletoe', const [Color(0xFFB3122E), Color(0xFF1A0508)], const Color(0xFFF2EFEA), 'Great Vibes', null,
      weight: FontWeight.w400),
  // By decade, for everything else.
  Era('y70', '70s warm', const [Color(0xFF9A4F1B), Color(0xFF2A1406)], const Color(0xFFFFC46B), 'Righteous', Motif.float,
      weight: FontWeight.w400),
  Era('y80', '80s neon', const [Color(0xFF6A1B9A), Color(0xFF0B0320)], const Color(0xFF00E5FF), 'Orbitron', Motif.stars),
  Era('y90', '90s', const [Color(0xFF00695C), Color(0xFF1A0B2E)], const Color(0xFFFFEB3B), 'Archivo Black', Motif.pulse,
      weight: FontWeight.w400),
  Era('y00', '2000s chrome', const [Color(0xFF455A7A), Color(0xFF0D1220)], const Color(0xFFB3E5FC), 'Exo 2', Motif.rays),
  Era('y10', '2010s', const [Color(0xFF37474F), Color(0xFF0E1215)], const Color(0xFF80CBC4), '', Motif.fog),
  Era('y20', '2020s', const [Color(0xFF3E2C5E), Color(0xFF0D0916)], const Color(0xFFCE93D8), '', Motif.float),
];

/// A title font you can pick for an album.
class FontChoice {
  final String family;
  final FontWeight weight;
  final double spacing;
  final bool caps, italic;
  const FontChoice(this.family, {this.weight = FontWeight.w700, this.spacing = 0, this.caps = false, this.italic = false});
}

class EraFonts {
  static const _prefs = 'era_font_v1';
  static final picked = ValueNotifier<Map<String, String>>({}); // era key → family

  static const choices = [
    FontChoice('Permanent Marker', weight: FontWeight.w400, spacing: 1, caps: true),
    FontChoice('Sedgwick Ave Display', weight: FontWeight.w400, spacing: 1, caps: true),
    FontChoice('Dela Gothic One', weight: FontWeight.w400, caps: true),
    FontChoice('Rubik Mono One', weight: FontWeight.w400, caps: true),
    FontChoice('Sedgwick Ave', weight: FontWeight.w400, caps: true),
    FontChoice('Rock Salt', weight: FontWeight.w400),
    FontChoice('Archivo Black', weight: FontWeight.w400, spacing: 2, caps: true),
    FontChoice('Anton', weight: FontWeight.w400, spacing: 1.5, caps: true),
    FontChoice('Bebas Neue', weight: FontWeight.w400, spacing: 2, caps: true),
    FontChoice('Josefin Sans', weight: FontWeight.w300, spacing: 5, caps: true),
    FontChoice('Montserrat', weight: FontWeight.w500, spacing: 4, caps: true),
    FontChoice('Questrial', weight: FontWeight.w400, spacing: 2, caps: true),
    FontChoice('Comfortaa'),
    FontChoice('Cormorant Garamond', weight: FontWeight.w600, spacing: 3, caps: true),
    FontChoice('DM Serif Display', weight: FontWeight.w400, spacing: 2, caps: true),
    FontChoice('Playfair Display', italic: true),
    FontChoice('Homemade Apple', weight: FontWeight.w400),
    FontChoice('Great Vibes', weight: FontWeight.w400),
    FontChoice('Oswald', weight: FontWeight.w600, spacing: 0.5),
  ];

  static String of(Era e) => picked.value[e.key] ?? e.font;

  static Future<void> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_prefs);
      if (raw != null) picked.value = (jsonDecode(raw) as Map).cast<String, String>();
    } catch (_) {}
  }

  static Future<void> set(String era, String? family) async {
    final m = Map<String, String>.from(picked.value);
    family == null ? m.remove(era) : m[era] = family;
    picked.value = m;
    await (await SharedPreferences.getInstance()).setString(_prefs, jsonEncode(m));
  }
}

Era? eraByKey(String? k) => eras.where((e) => e.key == k).firstOrNull;

/// [base] in the title font of era [key] (plain when there is none).
TextStyle eraTitleStyle(String? key, TextStyle base) => eraByKey(key)?.style(base) ?? base;

/// Lyrics in the album's lettering: its font, with the lyrics' own size,
/// weight and color (spacing capped so lines stay readable). Album eras only.
TextStyle eraLyricStyle(Song? song, TextStyle base) {
  final e = song == null ? null : EraMode.of(song);
  if (e == null || !e.album) return base;
  final s = e.style(base);
  return s.copyWith(
    fontWeight: base.fontWeight,
    letterSpacing: ((s.letterSpacing ?? 0).clamp(-1.0, 1.0)).toDouble(),
  );
}

/// [t] as era [key] writes titles.
String eraTitleText(String? key, String t) => eraByKey(key)?.text(t) ?? t;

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
      'purpose': 'purpose', 'changes': 'changes', 'justice': 'justice', 'swag ii': 'swag2', 'swag 2': 'swag2',
      'swag': 'swag', 'mistletoe': 'holiday', 'christmas': 'holiday',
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

/// The era background. Album eras: the song's own cover, blurred and
/// darkened (the era's colors when it has none). Decade eras: gradient
/// plus a motif, still when Calm effects is on.
class EraBackground extends StatefulWidget {
  final Era era;
  final Song? song;
  final Widget child;
  const EraBackground({super.key, required this.era, this.song, required this.child});

  @override
  State<EraBackground> createState() => _EraBackgroundState();
}

class _EraBackgroundState extends State<EraBackground> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 24));

  void _calm() => calmLyricEffects.value || widget.era.album ? _c.stop() : _c.repeat();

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
  void didUpdateWidget(EraBackground old) {
    super.didUpdateWidget(old);
    if (old.era.key != widget.era.key) _calm();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.era;
    final id = int.tryParse(widget.song?.id ?? '');
    if (e.album) {
      return Stack(fit: StackFit.expand, children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: e.colors),
          ),
        ),
        if (id != null)
          FutureBuilder<Uint8List?>(
            key: ValueKey(id),
            future: ArtworkCache.load(id),
            builder: (_, snap) => AnimatedSwitcher(
              duration: const Duration(milliseconds: 600),
              child: snap.data == null
                  ? const SizedBox.expand()
                  : ImageFiltered(
                      key: ValueKey(id),
                      imageFilter: ImageFilter.blur(sigmaX: 45, sigmaY: 45, tileMode: TileMode.decal),
                      child: Transform.scale(
                        scale: 1.3,
                        child: Image.memory(snap.data!, fit: BoxFit.cover, gaplessPlayback: true, width: double.infinity, height: double.infinity),
                      ),
                    ),
            ),
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x59000000), Color(0x8C000000), Color(0xD9000000)],
            ),
          ),
        ),
        RepaintBoundary(child: widget.child),
      ]);
    }
    return AnimatedContainer(
      duration: const Duration(milliseconds: 600),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: e.colors),
      ),
      child: Stack(fit: StackFit.expand, children: [
        RepaintBoundary(
          child: IgnorePointer(
            child: CustomPaint(painter: _MotifPainter(e.motif!, e.accent, _c)),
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
            if (EraMode.of(song) case final era?) _FontRow(era: era, title: song.title),
            tile(null, 'Automatic', auto == null ? 'No era found: normal player theme' : 'From album and year: ${auto.name}',
                auto?.colors ?? const [Colors.grey, Colors.black]),
            tile('off', 'None', 'Normal player theme for this album', const [Color(0xFF333333), Color(0xFF111111)]),
            for (final e in eras) tile(e.key, e.name, e.album ? 'Song cover · ${EraFonts.of(e)}' : _motifLabel(e.motif!), e.colors),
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


/// Title font for the era: the album's default first, then the others,
/// each previewed on the playing song's title.
class _FontRow extends StatelessWidget {
  final Era era;
  final String title;
  const _FontRow({required this.era, required this.title});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, String>>(
      valueListenable: EraFonts.picked,
      builder: (_, picked, __) {
        final current = EraFonts.of(era);
        final families = [if (era.font.isNotEmpty) era.font, for (final c in EraFonts.choices) if (c.family != era.font) c.family];
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Text('Title font for ${era.name}', style: const TextStyle(color: Colors.white70)),
          ),
          SizedBox(
            height: 76,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final f in families)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => EraFonts.set(era.key, f == era.font ? null : f),
                    child: Container(
                      width: 150,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: Colors.white.withValues(alpha: 0.06),
                        border: Border.all(color: f == current ? AppColors.accent : Colors.white12, width: f == current ? 2 : 1),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(
                          child: Builder(builder: (_) {
                            final c = EraFonts.choices.where((c) => c.family == f).firstOrNull;
                            final caps = c?.caps ?? (f == era.font && era.caps);
                            TextStyle st;
                            try {
                              st = GoogleFonts.getFont(f,
                                  fontSize: 17,
                                  fontWeight: c?.weight ?? era.weight,
                                  letterSpacing: c?.spacing ?? era.spacing,
                                  fontStyle: (c?.italic ?? false) ? FontStyle.italic : null);
                            } catch (_) {
                              st = const TextStyle(fontSize: 17);
                            }
                            return Text(caps ? title.toUpperCase() : title, maxLines: 1, overflow: TextOverflow.ellipsis, style: st);
                          }),
                        ),
                        Text(f == era.font ? '$f · album' : f,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.white54)),
                      ]),
                    ),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 8),
        ]);
      },
    );
  }
}
