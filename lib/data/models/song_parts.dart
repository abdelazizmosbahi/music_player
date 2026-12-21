/// Item 12: song parts ("[Chorus: Justin Bieber & *Tyga*]") and who sings
/// each line. Headers are kept out of the lyric lines (so nothing else ever
/// shows "[Chorus]") and written back into the lyrics when they are saved,
/// e.g. `[00:45.10][Chorus: Daniel Caesar]`.
enum PartKind { intro, verse, preChorus, chorus, bridge, drop, outro }

extension PartKindLabel on PartKind {
  String get label => switch (this) {
        PartKind.intro => 'Intro',
        PartKind.verse => 'Verse',
        PartKind.preChorus => 'Pre-chorus',
        PartKind.chorus => 'Chorus',
        PartKind.bridge => 'Bridge',
        PartKind.drop => 'Drop',
        PartKind.outro => 'Outro',
      };
}

/// One singer named in a header. [mark] says how the lines are marked for
/// them on shared headers: 0 plain, 1 *italic*, 2 **bold**.
class PartSinger {
  final String name;
  final int mark;
  const PartSinger(this.name, this.mark);
}

/// A part header that starts at lyric line [index].
class PartMark {
  final int index;
  final String label; // as written, without brackets: "Chorus: Justin Bieber & *Tyga*"
  const PartMark(this.index, this.label);

  static final _re = RegExp(
      r'^\[\s*((?:intro|verse|pre-?chorus|chorus|post-?chorus|hook|refrain|bridge|drop|outro|interlude|break(?:down)?)\b[^\]]*)\]$',
      caseSensitive: false);

  /// "[Chorus: X]" → "Chorus: X"; null for any other line.
  static String? headerOf(String line) => _re.firstMatch(line.trim())?.group(1)?.trim();

  PartKind get kind {
    final k = label.toLowerCase();
    if (k.startsWith('intro')) return PartKind.intro;
    if (k.startsWith('outro')) return PartKind.outro;
    if (k.startsWith('pre')) return PartKind.preChorus;
    if (k.startsWith('bridge') || k.startsWith('interlude') || k.startsWith('break')) return PartKind.bridge;
    if (k.startsWith('drop')) return PartKind.drop;
    if (k.startsWith('chorus') || k.startsWith('post') || k.startsWith('hook') || k.startsWith('refrain')) {
      return PartKind.chorus;
    }
    return PartKind.verse;
  }

  /// Singers after the colon; empty when the header doesn't say.
  List<PartSinger> get singers {
    final i = label.indexOf(':');
    if (i < 0) return const [];
    return [
      for (final raw in label.substring(i + 1).split(RegExp(r'\s*(?:&|,|\band\b|\s\+\s|\sx\s)\s*')))
        if (raw.trim().isNotEmpty) _singer(raw.trim()),
    ];
  }

  static PartSinger _singer(String s) {
    if (s.startsWith('**') && s.endsWith('**') && s.length > 4) return PartSinger(s.substring(2, s.length - 2).trim(), 2);
    if (s.startsWith('*') && s.endsWith('*') && s.length > 2) return PartSinger(s.substring(1, s.length - 1).trim(), 1);
    return PartSinger(s.replaceAll('*', '').trim(), 0);
  }

  PartMark at(int i) => PartMark(i, label);
}

/// Who sings one line, worked out from its header and text markings.
class LineSinger {
  /// Lead singer name, or null = not said (use the main style).
  final String? lead;

  /// Several singers on a shared line with no markings telling them apart.
  final List<String> together;
  const LineSinger(this.lead, [this.together = const []]);
  static const none = LineSinger(null);
}

class SongParts {
  /// Part kind for every line (null before the first header).
  static List<PartMark?> partOfLines(int count, List<PartMark> parts) {
    final out = List<PartMark?>.filled(count, null);
    final sorted = [...parts]..sort((a, b) => a.index.compareTo(b.index));
    for (var p = 0; p < sorted.length; p++) {
      final end = p + 1 < sorted.length ? sorted[p + 1].index : count;
      for (var i = sorted[p].index; i < end && i < count; i++) {
        out[i] = sorted[p];
      }
    }
    return out;
  }

  static final _bold = RegExp(r'\*\*([^*]+)\*\*');
  static final _italic = RegExp(r'(?<!\*)\*([^*]+)\*(?!\*)');

  /// Lead singer of a line. Plain text → the unmarked singer; *italic* or
  /// **bold** (most of the line) → the singer marked that way. Never guesses
  /// when the header names nobody.
  static LineSinger singerOf(String text, PartMark? part) {
    final singers = part?.singers ?? const <PartSinger>[];
    if (singers.isEmpty) return LineSinger.none;
    if (singers.length == 1) return LineSinger(singers.first.name);
    final lead = text.replaceAll(RegExp(r'\([^)]*\)'), '').trim();
    int markOf(String t) {
      final plainLen = t.replaceAll('*', '').trim().length;
      if (plainLen == 0) return -1;
      final b = _bold.allMatches(t).fold<int>(0, (a, m) => a + m[1]!.length);
      if (b >= plainLen * 0.6) return 2;
      final it = _italic.allMatches(t).fold<int>(0, (a, m) => a + m[1]!.length);
      if (it >= plainLen * 0.6) return 1;
      return 0;
    }

    final mark = markOf(lead);
    final hit = singers.where((s) => s.mark == mark).toList();
    if (hit.length == 1) return LineSinger(hit.first.name);
    // Shared header, no markings to tell them apart: everyone together.
    if (singers.every((s) => s.mark == 0)) return LineSinger(null, [for (final s in singers) s.name]);
    return LineSinger.none;
  }

  /// "(Tyga: yeah)" → ("Tyga", "yeah") when the name is one of [names].
  static (String?, String) backgroundOf(String inner, Iterable<String> names) {
    final i = inner.indexOf(':');
    if (i > 0) {
      final who = inner.substring(0, i).trim().replaceAll('*', '');
      for (final n in names) {
        if (n.toLowerCase() == who.toLowerCase()) return (n, inner.substring(i + 1).trim());
      }
    }
    final m = RegExp(r'^\*{1,2}(.+?)\*{1,2}$').firstMatch(inner.trim());
    return (null, m?[1] ?? inner);
  }

  /// Copies part headers from web lyrics (Genius / Bieberpedia text with
  /// "[Chorus: X]" lines) onto timed lines by matching line text. Returns
  /// null when too few lines match to trust it.
  static List<PartMark>? transfer(List<String> timedLines, String webText) {
    String n(String s) => s.toLowerCase().replaceAll(RegExp(r'\*|\([^)]*\)'), '').replaceAll(RegExp(r'[^a-z0-9]+'), '');
    final timed = [for (final t in timedLines) n(t)];
    final out = <PartMark>[];
    String? pending;
    var from = 0, matched = 0, total = 0;
    for (final raw in webText.replaceAll('\r', '').split('\n')) {
      final h = PartMark.headerOf(raw);
      if (h != null) {
        pending = h;
        continue;
      }
      final key = n(raw);
      if (key.isEmpty) continue;
      total++;
      var hit = -1;
      for (var i = from; i < timed.length && i < from + 12; i++) {
        if (timed[i] == key) {
          hit = i;
          break;
        }
      }
      if (hit < 0) continue;
      matched++;
      if (pending != null) {
        if (out.isEmpty || out.last.index != hit) out.add(PartMark(hit, pending));
        pending = null;
      }
      from = hit + 1;
    }
    if (out.isEmpty || total == 0 || matched / total < 0.5) return null;
    return out;
  }
}

/// Lyric text as shown: singer markings (*x*, **x**) removed.
String lyricDisplay(String s) =>
    s.contains('*') ? s.replaceAllMapped(RegExp(r'\*{1,3}([^*]+)\*{1,3}'), (m) => m[1]!) : s;
