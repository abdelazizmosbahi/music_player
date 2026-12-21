import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/models/lyric_line.dart';

/// "Calm effects": no camera movement, no beat pulse, slower fades.
final calmLyricEffects = ValueNotifier<bool>(false);

Future<void> loadCalmLyricEffects() async =>
    calmLyricEffects.value = (await SharedPreferences.getInstance()).getBool('calm_effects') ?? false;

Future<void> setCalmLyricEffects(bool on) async {
  calmLyricEffects.value = on;
  await (await SharedPreferences.getInstance()).setBool('calm_effects', on);
}

enum LyricTheme { love, heartbreak, party, faith, missing, confidence, night, calm }

/// The fixed set of animated scenes (all drawn by [ScenePainter]).
enum Scene {
  comingTogether('Coming together', Icons.favorite_rounded),
  rainOnGlass('Rain on glass', Icons.water_drop_rounded),
  partyLights('Party lights', Icons.celebration_rounded),
  sunrise('Sunrise', Icons.wb_twilight_rounded),
  driftingApart('Drifting apart', Icons.compare_arrows_rounded),
  spotlight('Spotlight', Icons.highlight_rounded),
  nightCity('Night city', Icons.location_city_rounded),
  calmWaves('Calm waves', Icons.waves_rounded);

  const Scene(this.label, this.icon);
  final String label;
  final IconData icon;

  static Scene forTheme(LyricTheme t) => switch (t) {
        LyricTheme.love => comingTogether,
        LyricTheme.heartbreak => rainOnGlass,
        LyricTheme.party => partyLights,
        LyricTheme.faith => sunrise,
        LyricTheme.missing => driftingApart,
        LyricTheme.confidence => spotlight,
        LyricTheme.night => nightCity,
        LyricTheme.calm => calmWaves,
      };
}

// ─── Meaning ─────────────────────────────────────────────────────────

/// Words and phrases per theme, with weights. Phrases count double.
const _themeWords = <LyricTheme, Map<String, double>>{
  LyricTheme.love: {
    'love': 1, 'lover': 1, 'loving': 1, 'heart': 0.6, 'kiss': 1, 'baby': 0.5, 'babe': 0.5, 'darling': 1,
    'hold you': 1.5, 'fall in love': 2.5, 'in love': 2, 'my girl': 1.2, 'my boy': 1.2, 'forever': 0.6,
    'together': 0.8, 'mine': 0.6, 'yours': 0.6, 'beautiful': 0.8, 'touch': 0.6, 'hold me': 1.5, 'need you': 1,
  },
  LyricTheme.heartbreak: {
    'broken': 1.2, 'cry': 1, 'crying': 1, 'tears': 1.2, 'hurt': 1, 'pain': 1, 'lie': 0.8, 'lies': 0.8,
    'goodbye': 1.2, 'over': 0.4, 'alone': 0.9, 'lonely': 1, 'cheat': 1.2, 'heartbreak': 2, 'broke my heart': 2.5,
    'let me go': 1.5, 'let you go': 1.5, 'sorry': 0.8, 'regret': 1, 'scars': 1, 'rain': 0.6, 'cold': 0.5,
  },
  LyricTheme.party: {
    'party': 1.5, 'dance': 1.2, 'dancing': 1.2, 'club': 1.2, 'drink': 1, 'shots': 1, 'tonight': 0.5,
    'lit': 1, 'turn up': 2, 'dance floor': 2, 'move your body': 2, 'jump': 0.8, 'bounce': 1, 'weekend': 0.8,
    'dj': 1.2, 'loud': 0.6, 'wild': 0.7, 'celebrate': 1.2, 'hands up': 2,
  },
  LyricTheme.faith: {
    'god': 1.5, 'lord': 1.5, 'pray': 1.5, 'prayer': 1.5, 'heaven': 1.2, 'angel': 1, 'angels': 1, 'jesus': 2,
    'faith': 1.5, 'blessed': 1.2, 'grace': 1.2, 'soul': 0.6, 'light': 0.5, 'hallelujah': 2, 'amen': 2,
    'believe': 0.8, 'hope': 0.8, 'rise': 0.5,
  },
  LyricTheme.missing: {
    'miss': 1.5, 'missing': 1.5, 'miss you': 2.5, 'gone': 1, 'away': 0.7, 'far': 0.8, 'distance': 1.2,
    'memories': 1.2, 'remember': 1, 'come back': 2, 'without you': 2, 'wish you were': 2.5, 'used to': 1,
    'leave': 0.8, 'left': 0.6, 'apart': 1.2, 'back then': 1.5,
  },
  LyricTheme.confidence: {
    'king': 1, 'queen': 1, 'boss': 1.2, 'money': 0.9, 'rich': 0.9, 'win': 1, 'winning': 1, 'top': 0.7,
    'crown': 1.2, 'best': 0.6, 'strong': 1, 'unstoppable': 2, 'nobody': 0.5, 'shine': 0.8, 'champion': 2,
    'on top': 1.5, 'made it': 1.5, 'grind': 1, 'hustle': 1, 'gold': 0.8, 'diamonds': 0.8, 'real': 0.4,
  },
  LyricTheme.night: {
    'night': 1, 'midnight': 1.5, 'moon': 1.2, 'stars': 1, 'dark': 0.9, 'city': 1, 'lights': 0.8, 'street': 0.8,
    'streets': 0.8, 'late': 0.7, 'drive': 0.8, 'all night': 1.5, 'neon': 1.5, '3 am': 2, 'sleep': 0.6, 'dream': 0.7,
  },
};

const _negators = {'not', 'dont', 'never', 'no', 'cant', 'wont', 'aint', 'didnt', 'doesnt', 'isnt', 'nobody', 'without'};

String _norm(String s) =>
    ' ${s.toLowerCase().replaceAll('’', "'").replaceAll("'", '').replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ').replaceAll(RegExp(r' +'), ' ').trim()} ';

/// Scores a text for each theme. "don't love you" counts as heartbreak,
/// not love; other negated words are simply ignored.
Map<LyricTheme, double> scoreText(String text) {
  final s = _norm(text);
  final words = s.trim().split(' ');
  final out = {for (final t in LyricTheme.values) t: 0.0};
  _themeWords.forEach((theme, table) {
    table.forEach((key, w) {
      final phrase = key.contains(' ');
      var from = 0;
      while (true) {
        final i = s.indexOf(' $key ', from);
        if (i < 0) break;
        from = i + key.length + 1;
        // Word position of the match, to look at the 3 words before it.
        final pos = s.substring(0, i + 1).trim().isEmpty ? 0 : s.substring(0, i + 1).trim().split(' ').length;
        final before = words.sublist(max(0, pos - 3), pos);
        final negated = before.any(_negators.contains);
        final weight = phrase ? w * 2 : w;
        if (!negated) {
          out[theme] = out[theme]! + weight;
        } else if (theme == LyricTheme.love) {
          out[LyricTheme.heartbreak] = out[LyricTheme.heartbreak]! + weight;
        }
      }
    });
  });
  return out;
}

/// One verse or chorus.
class LyricPart {
  final int firstLine;
  final int lastLine;
  final Duration start;
  final bool chorus;

  /// 0 for the first time a chorus comes, 1 the second time…
  final int repeat;
  final LyricTheme theme;
  final Scene scene;
  final bool manual;
  const LyricPart(this.firstLine, this.lastLine, this.start, this.chorus, this.repeat, this.theme, this.scene,
      {this.manual = false});

  LyricPart withScene(Scene s, {required bool manual}) =>
      LyricPart(firstLine, lastLine, start, chorus, repeat, theme, s, manual: manual);
}

/// Saved scene choices: "startMs=scene;startMs=scene".
Map<int, Scene> parseSceneChoices(String? v) => {
      for (final e in (v ?? '').split(';'))
        if (e.split('=') case [final ms, final name])
          if (int.tryParse(ms) case final t?)
            if (Scene.values.where((s) => s.name == name).firstOrNull case final sc?) t: sc,
    };

String sceneChoicesToText(Map<int, Scene> m) => m.entries.map((e) => '${e.key}=${e.value.name}').join(';');

/// Splits synced lyrics into verses and choruses and picks a scene for each.
/// Computed once when the lyrics load.
List<LyricPart> planScenes(List<LyricLine> lines, {Map<int, Scene> choices = const {}, bool tracklist = false}) {
  if (lines.isEmpty) return const [];
  if (tracklist) {
    // A mix: one part (and a new scene) per entry; titles rarely say much,
    // so unclear entries take turns through the scenes.
    return [
      for (var i = 0; i < lines.length; i++)
        () {
          final score = scoreText(lines[i].text);
          final best = score.entries.reduce((a, b) => a.value >= b.value ? a : b);
          final theme = best.value >= 1 ? best.key : LyricTheme.calm;
          final auto = best.value >= 1 ? Scene.forTheme(theme) : Scene.values[i % Scene.values.length];
          final picked = choices[lines[i].timestamp.inMilliseconds];
          return LyricPart(i, i, lines[i].timestamp, false, 0, theme, picked ?? auto, manual: picked != null);
        }(),
    ];
  }
  // 1. Cut into parts: at section labels ([Chorus], Verse 2:), empty lines,
  //    long pauses, or every 8 lines at most.
  final cuts = <int>[0];
  for (var i = 1; i < lines.length; i++) {
    final t = lines[i].text.trim();
    final gap = lines[i].timestamp - lines[i - 1].timestamp;
    final label = RegExp(r'^[\[(]?(chorus|verse|bridge|hook|intro|outro|refrain|pre-chorus|refrão|couplet)',
            caseSensitive: false)
        .hasMatch(t);
    if (label || lines[i - 1].text.trim().isEmpty || gap > const Duration(seconds: 7) || i - cuts.last >= 8) {
      cuts.add(i);
    }
  }
  final ranges = <(int, int)>[
    for (var c = 0; c < cuts.length; c++) (cuts[c], (c + 1 < cuts.length ? cuts[c + 1] : lines.length) - 1),
  ];

  // 2. A chorus is a part whose lines mostly come back elsewhere.
  final count = <String, int>{};
  for (final l in lines) {
    final k = _norm(l.text).trim();
    if (k.isNotEmpty) count[k] = (count[k] ?? 0) + 1;
  }
  bool isChorus((int, int) r) {
    var rep = 0, n = 0;
    for (var i = r.$1; i <= r.$2; i++) {
      final k = _norm(lines[i].text).trim();
      if (k.isEmpty) continue;
      n++;
      if ((count[k] ?? 0) > 1) rep++;
    }
    return n > 0 && rep / n >= 0.6;
  }

  // 3. Theme per part; the whole song's mood breaks ties and fills gaps.
  final whole = scoreText(lines.map((l) => l.text).join(' '));
  final parts = <LyricPart>[];
  var choruses = 0;
  for (final r in ranges) {
    final text = [for (var i = r.$1; i <= r.$2; i++) lines[i].text].join(' ');
    final score = scoreText(text);
    for (final t in LyricTheme.values) {
      score[t] = score[t]! + (whole[t] ?? 0) * 0.15;
    }
    final best = score.entries.reduce((a, b) => a.value >= b.value ? a : b);
    final chorus = isChorus(r);
    // Unclear: a calm scene. Choruses with no clear theme get the spotlight.
    final theme = best.value >= 1.2 ? best.key : (chorus ? LyricTheme.confidence : LyricTheme.calm);
    final start = lines[r.$1].timestamp;
    final auto = Scene.forTheme(theme);
    final picked = choices[start.inMilliseconds];
    parts.add(LyricPart(r.$1, r.$2, start, chorus, chorus ? choruses++ : 0, theme, picked ?? auto,
        manual: picked != null));
  }
  // Neighbours with the same scene read as one longer scene: fine.
  return parts;
}

// ─── Drawing ─────────────────────────────────────────────────────────

class _Seeded {
  final List<Offset> points;
  final List<double> sizes;
  final List<double> phases;
  _Seeded(int n, int seed)
      : points = List.generate(n, (i) => Offset(Random(seed + i * 7).nextDouble(), Random(seed + i * 13).nextDouble())),
        sizes = List.generate(n, (i) => Random(seed + i * 17).nextDouble()),
        phases = List.generate(n, (i) => Random(seed + i * 19).nextDouble() * 2 * pi);
}

final _stars = _Seeded(60, 11);
final _drops = _Seeded(70, 23);
final _bokeh = _Seeded(14, 37);
final _buildings = _Seeded(18, 41);
final _confetti = _Seeded(40, 53);

/// Paints one scene. [t] is seconds, [beat] 0..1 from the music,
/// [energy] grows with each chorus. Colors come from the cover.
class ScenePainter extends CustomPainter {
  final Scene scene;
  final double t;
  final double beat;
  final double energy;
  final Color a;
  final Color b;
  final double opacity;
  ScenePainter({
    required this.scene,
    required this.t,
    required this.beat,
    required this.energy,
    required this.a,
    required this.b,
    this.opacity = 1,
  });

  Paint _p(Color c, [double alpha = 1]) => Paint()..color = c.withValues(alpha: (c.a * alpha * opacity).clamp(0, 1));

  Color _shade(Color c, double l) {
    final h = HSLColor.fromColor(c);
    return h.withLightness(l.clamp(0.0, 1.0)).withSaturation(min(1.0, h.saturation + 0.1)).toColor();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    final dark = _shade(a, 0.08), mid = _shade(a, 0.22), glow = _shade(b, 0.6);
    void sky(List<Color> cols) => canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [for (final c in cols) c.withValues(alpha: opacity)],
          ).createShader(rect));

    switch (scene) {
      case Scene.nightCity:
        sky([const Color(0xFF05060F), dark, mid]);
        for (var i = 0; i < _stars.points.length; i++) {
          final p = _stars.points[i];
          final tw = 0.4 + 0.6 * (0.5 + 0.5 * sin(t * 2 + _stars.phases[i]));
          canvas.drawCircle(Offset(p.dx * w, p.dy * h * 0.55), 0.8 + _stars.sizes[i] * 1.4, _p(Colors.white, tw * 0.8));
        }
        var x = -20.0;
        for (var i = 0; i < _buildings.points.length && x < w; i++) {
          final bw = 40 + _buildings.sizes[i] * 50;
          final bh = h * (0.18 + _buildings.points[i].dy * 0.3);
          final r = Rect.fromLTWH(x, h - bh, bw, bh);
          canvas.drawRect(r, _p(Colors.black, 0.85));
          for (var wy = r.top + 10; wy < r.bottom - 8; wy += 16) {
            for (var wx = r.left + 6; wx < r.right - 8; wx += 12) {
              final on = sin(wx * 3.1 + wy * 1.7 + (t * 0.3).floorToDouble() * (i + 1)) > 0.35;
              if (on) canvas.drawRect(Rect.fromLTWH(wx, wy, 5, 7), _p(glow, 0.55 + beat * 0.3));
            }
          }
          x += bw + 4;
        }
      case Scene.rainOnGlass:
        sky([dark, _shade(a, 0.16), _shade(b, 0.12)]);
        for (var i = 0; i < _bokeh.points.length; i++) {
          final p = _bokeh.points[i];
          final c = Offset(p.dx * w + sin(t * 0.2 + i) * 12, p.dy * h);
          canvas.drawCircle(c, 30 + _bokeh.sizes[i] * 60,
              _p(i.isEven ? glow : _shade(a, 0.5), 0.10)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18));
        }
        final streak = Paint()
          ..strokeWidth = 1.4
          ..strokeCap = StrokeCap.round;
        for (var i = 0; i < _drops.points.length; i++) {
          final p = _drops.points[i];
          final speed = 0.25 + _drops.sizes[i] * 0.35;
          final y = ((p.dy + t * speed) % 1.1 - 0.05) * h;
          final len = 14 + _drops.sizes[i] * 26;
          streak.color = Colors.white.withValues(alpha: 0.25 * opacity);
          canvas.drawLine(Offset(p.dx * w, y), Offset(p.dx * w - 2, y + len), streak);
        }
      case Scene.driftingApart:
      case Scene.comingTogether:
        sky([dark, mid, _shade(b, 0.14)]);
        final together = scene == Scene.comingTogether;
        // Slow cycle: the two lights move apart (or come together).
        final k = (sin(t * 0.25) * 0.5 + 0.5);
        final gap = together ? 0.05 + 0.25 * (1 - k) : 0.12 + 0.3 * k;
        final cy = h * 0.42 + sin(t * 0.4) * 10;
        for (final s in [-1, 1]) {
          final c = Offset(w / 2 + s * gap * w, cy + s * sin(t * 0.6) * 8);
          final r = 34 + beat * 10 + energy * 6;
          canvas.drawCircle(c, r * 2.2, _p(s < 0 ? glow : _shade(a, 0.65), 0.18)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 30));
          canvas.drawCircle(c, r * 0.55, _p(Colors.white, 0.7)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
        }
        if (together && gap < 0.12) {
          canvas.drawCircle(Offset(w / 2, cy), 90 + beat * 30,
              _p(glow, 0.25 * (1 - gap / 0.12))..maskFilter = const MaskFilter.blur(BlurStyle.normal, 40));
        }
      case Scene.sunrise:
        sky([_shade(a, 0.12), _shade(b, 0.35), _shade(b, 0.55)]);
        final rise = (t * 0.02) % 1;
        final sun = Offset(w / 2, h * (0.78 - 0.18 * rise));
        final rays = Paint()..strokeWidth = 3;
        for (var i = 0; i < 14; i++) {
          final ang = pi + i * pi / 13 + sin(t * 0.1) * 0.05;
          rays.color = Colors.white.withValues(alpha: 0.06 * opacity);
          canvas.drawLine(sun, sun + Offset(cos(ang), sin(ang)) * h, rays);
        }
        canvas.drawCircle(sun, 120 + beat * 12, _p(const Color(0xFFFFE0A0), 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 40));
        canvas.drawCircle(sun, 52, _p(const Color(0xFFFFF4D6), 0.95));
        canvas.drawRect(Rect.fromLTWH(0, h * 0.8, w, h * 0.2), _p(_shade(a, 0.08), 0.95));
      case Scene.spotlight:
        sky([const Color(0xFF020203), dark, const Color(0xFF020203)]);
        for (var i = 0; i < 3; i++) {
          final sway = sin(t * (0.35 + i * 0.12) + i * 2) * 0.35;
          final top = Offset(w * (0.2 + i * 0.3), -20);
          final floor = Offset(w * (0.5 + sway), h * 0.92);
          final path = Path()
            ..moveTo(top.dx - 6, top.dy)
            ..lineTo(floor.dx - 110 - energy * 20, floor.dy)
            ..lineTo(floor.dx + 110 + energy * 20, floor.dy)
            ..lineTo(top.dx + 6, top.dy)
            ..close();
          canvas.drawPath(
              path,
              Paint()
                ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
                  Colors.white.withValues(alpha: (0.22 + beat * 0.15) * opacity),
                  (i == 1 ? glow : _shade(a, 0.6)).withValues(alpha: 0.05 * opacity),
                ]).createShader(path.getBounds()));
          canvas.drawOval(Rect.fromCenter(center: floor, width: 240, height: 30), _p(glow, 0.25 + beat * 0.2)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12));
        }
      case Scene.partyLights:
        sky([dark, _shade(b, 0.18), dark]);
        for (var i = 0; i < _bokeh.points.length; i++) {
          final p = _bokeh.points[i];
          final pulse = 0.5 + 0.5 * sin(t * 3 + _bokeh.phases[i]);
          final hue = (HSLColor.fromColor(a).hue + i * 40 + t * 20) % 360;
          canvas.drawCircle(Offset(p.dx * w, p.dy * h), 40 + pulse * 30 + beat * 40,
              _p(HSLColor.fromAHSL(1, hue, 0.8, 0.55).toColor(), 0.12 + beat * 0.15)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 26));
        }
        for (var i = 0; i < _confetti.points.length; i++) {
          final p = _confetti.points[i];
          final y = ((p.dy + t * (0.08 + _confetti.sizes[i] * 0.1)) % 1.0) * h;
          final x = p.dx * w + sin(t * 2 + _confetti.phases[i]) * 14;
          canvas.save();
          canvas.translate(x, y);
          canvas.rotate(t * 2 + _confetti.phases[i]);
          canvas.drawRect(const Rect.fromLTWH(-3, -5, 6, 10),
              _p(HSLColor.fromAHSL(1, (i * 47) % 360.0, 0.8, 0.6).toColor(), 0.7));
          canvas.restore();
        }
      case Scene.calmWaves:
        sky([dark, mid, _shade(b, 0.2)]);
        for (var layer = 0; layer < 4; layer++) {
          final path = Path()..moveTo(0, h);
          final base = h * (0.55 + layer * 0.1);
          for (var x = 0.0; x <= w; x += 8) {
            path.lineTo(x, base + sin(x / w * 2 * pi * (1 + layer * 0.4) + t * (0.3 + layer * 0.1)) * (14 + layer * 4));
          }
          path
            ..lineTo(w, h)
            ..close();
          canvas.drawPath(path, _p(layer.isEven ? glow : _shade(a, 0.4), 0.10 + layer * 0.05));
        }
    }
  }

  @override
  bool shouldRepaint(covariant ScenePainter old) => true;
}
