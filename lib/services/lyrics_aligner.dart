import '../data/models/lyric_line.dart';

/// A word heard in the song, with the time it starts.
class HeardWord {
  final String text;
  final Duration start;
  const HeardWord(this.text, this.start);
}

/// Aligns plain lyric lines to words transcribed from the actual audio file,
/// so the timing follows THIS recording (edits, extended versions, leaks).
class LyricsAligner {
  /// Returns timed lines, or null when too few lines could be anchored to
  /// something actually heard (then the result would be guesswork).
  static List<LyricLine>? align(
    List<LyricLine> lines,
    List<HeardWord> heard, {
    double minAnchoredRatio = 0.4,
  }) {
    // Lyric words, remembering which line each word belongs to.
    final lyricWords = <String>[];
    final lineOfWord = <int>[];
    for (var li = 0; li < lines.length; li++) {
      for (final w in _words(lines[li].text)) {
        lyricWords.add(w);
        lineOfWord.add(li);
      }
    }
    final heardWords = <String>[];
    final heardTimes = <Duration>[];
    for (final h in heard) {
      for (final w in _words(h.text)) {
        heardWords.add(w);
        heardTimes.add(h.start);
      }
    }
    if (lyricWords.isEmpty || heardWords.isEmpty) return null;

    // Weighted longest-common-subsequence: a monotonic alignment that
    // tolerates words the recognizer missed or misheard.
    final n = lyricWords.length, m = heardWords.length;
    final dp = List.generate(n + 1, (_) => List<double>.filled(m + 1, 0));
    for (var i = 1; i <= n; i++) {
      for (var j = 1; j <= m; j++) {
        final s = _similarity(lyricWords[i - 1], heardWords[j - 1]);
        var best = dp[i - 1][j] > dp[i][j - 1] ? dp[i - 1][j] : dp[i][j - 1];
        if (s > 0 && dp[i - 1][j - 1] + s > best) best = dp[i - 1][j - 1] + s;
        dp[i][j] = best;
      }
    }

    // Backtrack: the first matched word of each line gives its start time.
    final lineStart = List<Duration?>.filled(lines.length, null);
    final lineMatches = List<int>.filled(lines.length, 0);
    final lineStrong = List<int>.filled(lines.length, 0); // matched words of 4+ letters
    var i = n, j = m;
    while (i > 0 && j > 0) {
      final s = _similarity(lyricWords[i - 1], heardWords[j - 1]);
      if (s > 0 && (dp[i][j] - (dp[i - 1][j - 1] + s)).abs() < 1e-9) {
        final li = lineOfWord[i - 1];
        lineStart[li] = heardTimes[j - 1]; // walking backwards → ends on first word
        lineMatches[li]++;
        if (lyricWords[i - 1].length >= 4) lineStrong[li]++;
        i--;
        j--;
      } else if (dp[i - 1][j] >= dp[i][j - 1]) {
        i--;
      } else {
        j--;
      }
    }

    // Trust a line if a third of its words matched, or two distinctive ones.
    for (var li = 0; li < lines.length; li++) {
      final total = _words(lines[li].text).length;
      final enough = lineMatches[li] >= (total * 0.34).ceil() || lineStrong[li] >= 2;
      if (lineStart[li] != null && total >= 3 && !enough) {
        lineStart[li] = null;
      }
    }

    // Enforce increasing times (drop anchors that go backwards).
    Duration? last;
    for (var li = 0; li < lines.length; li++) {
      final t = lineStart[li];
      if (t == null) continue;
      if (last != null && t <= last) {
        lineStart[li] = null;
      } else {
        last = t;
      }
    }

    final anchored = lineStart.where((t) => t != null).length;
    final textLines = lines.where((l) => _words(l.text).isNotEmpty).length;
    if (textLines == 0 || anchored / textLines < minAnchoredRatio) return null;

    _interpolate(lines, lineStart);
    return [
      for (var li = 0; li < lines.length; li++)
        LyricLine(timestamp: lineStart[li]!, text: lines[li].text),
    ];
  }

  /// Fills un-anchored lines between anchors, spaced by word count.
  static void _interpolate(List<LyricLine> lines, List<Duration?> t) {
    final firstIdx = t.indexWhere((x) => x != null);
    // Before the first anchor: ~2.5s per line, never below zero.
    for (var li = firstIdx - 1; li >= 0; li--) {
      final next = t[li + 1]!;
      final guess = next - const Duration(milliseconds: 2500);
      t[li] = guess < Duration.zero ? Duration.zero : guess;
    }
    var li = firstIdx;
    while (li < lines.length) {
      var nextIdx = li + 1;
      while (nextIdx < lines.length && t[nextIdx] == null) {
        nextIdx++;
      }
      if (nextIdx >= lines.length) {
        // After the last anchor: ~2.5s per line.
        for (var k = li + 1; k < lines.length; k++) {
          t[k] = t[k - 1]! + const Duration(milliseconds: 2500);
        }
        break;
      }
      if (nextIdx > li + 1) {
        final start = t[li]!, end = t[nextIdx]!;
        final weights = [for (var k = li; k < nextIdx; k++) _words(lines[k].text).length + 1];
        final total = weights.fold<int>(0, (a, b) => a + b);
        var acc = 0;
        for (var k = li + 1; k < nextIdx; k++) {
          acc += weights[k - li - 1];
          t[k] = start + (end - start) * (acc / total);
        }
      }
      li = nextIdx;
    }
  }

  static final _nonWord = RegExp(r"[^\p{L}\p{N}']+", unicode: true);

  static List<String> _words(String s) => s
      .toLowerCase()
      .replaceAll('’', "'")
      .split(_nonWord)
      .map((w) => w.replaceAll("'", ''))
      .where((w) => w.isNotEmpty)
      .toList();

  /// 2 = same word, 1 = close (one typo / same stem), 0 = different.
  static double _similarity(String a, String b) {
    if (a == b) return 2;
    if (a.length >= 4 && b.length >= 4) {
      if (a.startsWith(b) || b.startsWith(a)) return 1;
      if ((a.length - b.length).abs() <= 1 && _editDistanceAtMost1(a, b)) return 1;
    }
    return 0;
  }

  static bool _editDistanceAtMost1(String a, String b) {
    if (a.length > b.length) return _editDistanceAtMost1(b, a);
    var i = 0, j = 0, edits = 0;
    while (i < a.length && j < b.length) {
      if (a[i] == b[j]) {
        i++;
        j++;
        continue;
      }
      if (++edits > 1) return false;
      if (a.length == b.length) i++;
      j++;
    }
    return edits + (b.length - j) + (a.length - i) <= 1;
  }
}
