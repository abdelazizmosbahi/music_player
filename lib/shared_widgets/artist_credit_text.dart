import 'package:flutter/material.dart';
import '../core/theme/app_colors.dart';
import '../data/models/artist_credits.dart';
import '../data/models/song.dart';

/// "Justin Bieber · feat. Poo Bear" — the featured artists are shown in the
/// accent color and italic so they stand apart from the main artist.
class ArtistCreditText extends StatelessWidget {
  final Song song;
  final TextStyle? style;
  final TextAlign textAlign;
  final int maxLines;

  const ArtistCreditText(this.song, {super.key, this.style, this.textAlign = TextAlign.start, this.maxLines = 1});

  static InlineSpan span(Song song, TextStyle? style) {
    final c = ArtistCredits.of(song);
    if (!c.hasFeatures) return TextSpan(text: song.artist, style: style);
    final base = style ?? const TextStyle();
    final featStyle = base.copyWith(
      color: AppColors.accent.withValues(alpha: 0.85),
      fontStyle: FontStyle.italic,
    );
    return TextSpan(style: style, children: [
      TextSpan(text: c.main),
      TextSpan(text: '  feat. ', style: featStyle.copyWith(fontWeight: FontWeight.w400)),
      TextSpan(text: _join(c.featured), style: featStyle.copyWith(fontWeight: FontWeight.w600)),
    ]);
  }

  static String _join(List<String> n) =>
      n.length <= 1 ? n.join() : '${n.sublist(0, n.length - 1).join(', ')} & ${n.last}';

  @override
  Widget build(BuildContext context) => Text.rich(
        span(song, style),
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        textAlign: textAlign,
      );
}
