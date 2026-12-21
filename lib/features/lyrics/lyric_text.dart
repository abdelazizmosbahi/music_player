import '../../data/models/song_parts.dart';
import 'package:flutter/material.dart';

final _bgv = RegExp(r'\(([^)]*)\)');

/// True when the whole line is background vocals: "(yeah, yeah)".
bool isBackgroundLine(String text) {
  final t = text.trim();
  return t.startsWith('(') && t.endsWith(')') && _bgv.allMatches(t).length == 1;
}

/// Wraps / unwraps a whole line in parentheses (marks it as background vocals).
String toggleBackgroundLine(String text) {
  final t = text.trim();
  if (isBackgroundLine(t)) return t.substring(1, t.length - 1).trim();
  return '($t)';
}

/// Lyric text where (background vocals) are smaller, italic and dimmer.
class LyricText extends StatelessWidget {
  final String text;
  final TextAlign align;
  final int? maxLines;
  final TextOverflow? overflow;
  const LyricText(this.text, {super.key, this.align = TextAlign.start, this.maxLines, this.overflow});

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final display = text.isEmpty ? '♪' : lyricDisplay(text);
    if (!display.contains('(')) {
      return Text(display, textAlign: align, maxLines: maxLines, overflow: overflow);
    }
    final bgStyle = TextStyle(
      fontSize: (base.fontSize ?? 16) * 0.74,
      fontStyle: FontStyle.italic,
      fontWeight: FontWeight.w500,
      color: base.color?.withValues(alpha: (base.color!.a * 0.72).clamp(0.0, 1.0)),
    );
    final spans = <TextSpan>[];
    var last = 0;
    for (final m in _bgv.allMatches(display)) {
      if (m.start > last) spans.add(TextSpan(text: display.substring(last, m.start)));
      spans.add(TextSpan(text: m[0], style: bgStyle));
      last = m.end;
    }
    if (last < display.length) spans.add(TextSpan(text: display.substring(last)));
    return Text.rich(TextSpan(children: spans), textAlign: align, maxLines: maxLines, overflow: overflow);
  }
}
