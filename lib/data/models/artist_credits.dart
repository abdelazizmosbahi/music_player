import 'song.dart';

/// Splits a song's credit into the main artist and featured artists.
///
///   "Justin Bieber ft. Poo Bear"          → main "Justin Bieber", feat ["Poo Bear"]
///   "Justin Bieber feat. Future & Gunna"   → feat ["Future", "Gunna"]
///   "Justin Bieber, Daniel Caesar"         → feat ["Daniel Caesar"]
///   title "Peaches (feat. Daniel Caesar)"  → feat ["Daniel Caesar"]
class ArtistCredits {
  final String main;
  final List<String> featured;
  const ArtistCredits(this.main, this.featured);

  bool get hasFeatures => featured.isNotEmpty;

  static final _featWord = RegExp(r'\s*[\(\[]?\s*\b(?:feat\.?|ft\.?|featuring|with)\s+', caseSensitive: false);
  // Only clear separators: "AC/DC", "Lil Nas X", "Simon and Garfunkel" stay whole.
  static final _sep = RegExp(r'\s*[,;&]\s*|\s+x\s+', caseSensitive: false);
  static final _titleFeat =
      RegExp(r'[\(\[]\s*(?:feat\.?|ft\.?|featuring|with)\s+([^\)\]]+)[\)\]]', caseSensitive: false);

  static final _cache = <String, ArtistCredits>{};

  static ArtistCredits of(Song s) => _cache.putIfAbsent('${s.artist}\u0000${s.title}', () => parse(s.artist, s.title));

  static ArtistCredits parse(String artist, [String title = '']) {
    var a = artist.trim();
    if (a.isEmpty || a == '<unknown>' || a.toLowerCase().startsWith('unknown')) {
      return const ArtistCredits('Unknown Artist', []);
    }
    final feats = <String>[];
    // "A ft. B" / "A (feat. B)"
    final m = _featWord.firstMatch(a);
    String before = a;
    if (m != null && m.start > 0) {
      before = a.substring(0, m.start);
      feats.addAll(_names(a.substring(m.end).replaceAll(RegExp(r'[\)\]]'), '')));
    }
    // "A, B & C" → A main, B and C featured
    final parts = _names(before);
    final main = parts.isEmpty ? before.trim() : parts.first;
    feats.insertAll(0, parts.skip(1));
    // Features written in the title
    for (final t in _titleFeat.allMatches(title)) {
      feats.addAll(_names(t.group(1)!));
    }
    final seen = <String>{main.toLowerCase()};
    final unique = [for (final f in feats) if (seen.add(f.toLowerCase())) f];
    return ArtistCredits(main, unique);
  }

  static List<String> _names(String s) =>
      s.split(_sep).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  /// True when [name] is the main artist.
  bool isMain(String name) => main.toLowerCase() == name.toLowerCase();

  /// True when [name] is one of the featured artists.
  bool isFeatured(String name) => featured.any((f) => f.toLowerCase() == name.toLowerCase());
}
