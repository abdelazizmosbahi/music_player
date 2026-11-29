import 'package:flutter/material.dart';

/// Small colored tag shown next to a song title: OG, Demo, Edit, V2, …
class VersionBadge extends StatelessWidget {
  final String version;
  final double fontSize;
  const VersionBadge(this.version, {super.key, this.fontSize = 10});

  static Color colorFor(String v) {
    final l = v.toLowerCase();
    if (l.contains('og') || l.contains('original')) return const Color(0xFFFFC107); // gold
    if (l.contains('demo')) return const Color(0xFF42A5F5); // blue
    if (l.contains('edit')) return const Color(0xFFAB47BC); // purple
    if (l.contains('remix') || l.contains('mix')) return const Color(0xFFEC407A); // pink
    if (l.contains('live')) return const Color(0xFFEF5350); // red
    if (l.contains('acoustic') || l.contains('unplugged')) return const Color(0xFF8D6E63); // wood
    if (l.contains('sped') || l.contains('slow') || l.contains('reverb')) return const Color(0xFF26C6DA); // cyan
    if (l.contains('extended') || l.contains('leak') || l.contains('snippet')) return const Color(0xFFFF7043); // orange
    return const Color(0xFF9E9E9E); // numbers & others: grey
  }

  @override
  Widget build(BuildContext context) {
    final v = version.trim();
    if (v.isEmpty) return const SizedBox.shrink();
    final c = colorFor(v);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: fontSize * 0.55, vertical: fontSize * 0.12),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.16),
        border: Border.all(color: c.withValues(alpha: 0.85), width: 1),
        borderRadius: BorderRadius.circular(fontSize * 0.5),
      ),
      child: Text(
        v.toUpperCase(),
        maxLines: 1,
        style: TextStyle(
          color: c,
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
          height: 1.25,
        ),
      ),
    );
  }
}
