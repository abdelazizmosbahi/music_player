import '../instrumental/instrumental.dart';
import 'family_tree.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../services/lyrics_service.dart';
import '../../services/song_store.dart';

/// Version time machine (item 15): files that are versions of one song
/// (demo, leak, final…) are linked; the player can jump to another version
/// at the same moment, matched by lyric lines.
class Versions {
  static final store = SongStore('versions', mirror: SongStore.inBiebs('versions.json')); // path → {"g": group id}

  static String? _group(Song s) => (store[s.filePath] as Map?)?['g'] as String?;

  static List<Song> linked(Song s, List<Song> all) {
    final g = _group(s);
    if (g == null) return const [];
    return all.where((o) => o.filePath != s.filePath && _group(o) == g).toList();
  }

  /// "Song (Demo) [V2] feat. X" → "song".
  static String base(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'[\(\[].*?[\)\]]'), ' ')
      .replaceAll(RegExp(r'\s(feat|ft)\.?\s.*$'), '')
      .replaceAll(RegExp(r'\s-\s.*$'), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  /// Same base title, not linked yet. You confirm each one.
  static List<Song> suggestions(Song s, List<Song> all) {
    final b = base(s.title);
    if (b.length < 2) return const [];
    final g = _group(s);
    return all
        .where((o) => o.filePath != s.filePath && base(o.title) == b && (g == null || _group(o) != g))
        .toList();
  }

  static Future<void> link(Song a, Song b) async {
    await store.load();
    final ga = _group(a), gb = _group(b);
    final g = ga ?? gb ?? 'v${DateTime.now().microsecondsSinceEpoch}';
    // Merge b's group into a's.
    if (gb != null && gb != g) {
      for (final k in store.keys.toList()) {
        if ((store[k] as Map?)?['g'] == gb) await store.put(k, {'g': g});
      }
    }
    await store.put(a.filePath, {'g': g});
    await store.put(b.filePath, {'g': g});
  }

  static Future<void> unlink(Song s) => store.put(s.filePath, null);

  static String label(Song s) {
    final dot = s.filePath.lastIndexOf('.');
    final ext = dot < 0 ? '' : s.filePath.substring(dot + 1).toUpperCase();
    final extra = RegExp(r'[\(\[](.*?)[\)\]]')
        .allMatches(s.title)
        .map((m) => m[1]!)
        .where((t) => !RegExp(r'^(feat|ft|with)\b', caseSensitive: false).hasMatch(t))
        .join(' · ');
    return [if (s.version.isNotEmpty) s.version, if (extra.isNotEmpty) extra, if (s.album.isNotEmpty) s.album, ext]
        .join(' · ');
  }

  static String _norm(String t) =>
      t.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

  /// Where [pos] in [from] is in [to]: same lyric line (the same repeat of
  /// it), same distance into the line. A part [to] doesn't have → the next
  /// shared line, with a note. No timed lyrics on both → the same time.
  static Future<(Duration, String?)> mapPosition(Song from, Song to, Duration pos) async {
    final a = await LyricsService.savedOnly(from);
    final b = await LyricsService.savedOnly(to);
    Duration clampTo(Duration d) => d > to.duration ? to.duration - const Duration(seconds: 2) : d;
    if (a == null || b == null || !a.synced || !b.synced) {
      return (clampTo(pos), 'No timed lyrics on both, so it continues at the same time');
    }
    List<(int, String)> lines(LyricsData d) => [
          for (final l in d.lines)
            if (_norm(l.text).isNotEmpty) (l.timestamp.inMilliseconds, _norm(l.text)),
        ];
    final la = lines(a), lb = lines(b);
    var i = la.lastIndexWhere((l) => l.$1 <= pos.inMilliseconds);
    if (i < 0) return (clampTo(pos), null); // still in the intro
    // The n-th time this line is sung → the n-th time in the other version.
    int nth(List<(int, String)> ls, int upTo) => ls.take(upTo + 1).where((l) => l.$2 == ls[upTo].$2).length;
    int? find(String text, int n) {
      var seen = 0;
      for (var j = 0; j < lb.length; j++) {
        if (lb[j].$2 == text && ++seen == n) return j;
      }
      for (var j = 0; j < lb.length; j++) {
        if (lb[j].$2 == text) return j; // fewer repeats there: the first one
      }
      return null;
    }

    var j = find(la[i].$2, nth(la, i));
    if (j != null) {
      final into = pos.inMilliseconds - la[i].$1;
      return (clampTo(Duration(milliseconds: lb[j].$1 + into)), null);
    }
    for (var k = i + 1; k < la.length; k++) {
      j = find(la[k].$2, nth(la, k));
      if (j != null) {
        return (Duration(milliseconds: lb[j].$1), 'This part isn\'t in that version: jumped to the next part they share');
      }
    }
    return (clampTo(pos), 'No shared lyrics after this point, so it continues at the same time');
  }

  static Future<void> switchTo(BuildContext context, WidgetRef ref, Song to) async {
    final audio = ref.read(audioServiceProvider);
    final from = audio.currentSong;
    if (from == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final (at, note) = await mapPosition(from, to, audio.position);
    await audio.handler.swapCurrent(to, at);
    messenger.showSnackBar(SnackBar(
      content: Text(note ?? 'Now: ${label(to)}'),
      duration: const Duration(seconds: 3),
    ));
  }
}

/// Small "Versions" chip on the player when the song has linked versions.
class VersionSwitcher extends ConsumerWidget {
  final Song song;
  const VersionSwitcher({super.key, required this.song});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featureProvider(Feature.versions))) return const SizedBox.shrink();
    return ValueListenableBuilder<int>(
      valueListenable: Versions.store.changes,
      builder: (_, __, ___) {
        final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
        final others = [...Versions.linked(song, all), if (_instrumentalPair(song, all) case (final o, _)) o];
        if (others.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: ActionChip(
            avatar: const Icon(Icons.history_rounded, size: 18, color: AppColors.accent),
            label: Text('${others.length + 1} versions · switch at this moment'),
            onPressed: () => showVersionsSheet(context, ref, song),
          ),
        );
      },
    );
  }
}

Future<void> showVersionsSheet(BuildContext context, WidgetRef ref, Song song) async {
  await Versions.store.load();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (ctx) => ValueListenableBuilder<int>(
      valueListenable: Versions.store.changes,
      builder: (_, __, ___) {
        final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
        final linked = Versions.linked(song, all);
        final pair = _instrumentalPair(song, all);
        // The instrumental has its own row: not a "maybe version".
        final sugg = Versions.suggestions(song, all).where((s) => s.filePath != pair?.$1.filePath).toList();
        final handler = ref.read(audioServiceProvider).handler;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 20, 16, 24), children: [
            Row(children: [
              const Expanded(child: Text('Versions', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
              if (AppFeatures.isOn(Feature.familyTree))
                TextButton.icon(
                  icon: const Icon(Icons.account_tree_rounded),
                  label: const Text('Family tree'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    showFamilyTree(context, song);
                  },
                ),
            ]),
            const SizedBox(height: 4),
            Text('Playing: ${Versions.label(song)}', style: const TextStyle(color: Colors.white60)),
            const SizedBox(height: 12),
            if (pair != null)
              ListTile(
                leading: Icon(pair.$2 ? Icons.mic_rounded : Icons.piano_rounded, color: AppColors.accent),
                title: Text(pair.$1.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(pair.$2 ? 'The song (vocals) · switches in step' : 'Instrumental · switches in step',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () {
                  Navigator.pop(ctx);
                  if (handler.currentSong?.filePath == song.filePath) {
                    // Same moment, same beat: the Vocals / Instrumental switch.
                    handler.setAlt(pair.$1, handler.altSongId.value != song.id);
                  } else {
                    ref.read(audioServiceProvider).playSong(pair.$1, fromList: [pair.$1]);
                  }
                },
              ),
            if (linked.isEmpty && pair == null)
              const Text('No linked versions yet.', style: TextStyle(color: Colors.white54)),
            for (final v in linked)
              ListTile(
                leading: const Icon(Icons.swap_horiz_rounded, color: AppColors.accent),
                title: Text(v.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(Versions.label(v), maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (AppFeatures.isOn(Feature.versionDiff))
                    IconButton(
                      tooltip: 'Spot the difference',
                      icon: const Icon(Icons.difference_rounded),
                      onPressed: () {
                        Navigator.pop(ctx);
                        compareVersions(context, song, v);
                      },
                    ),
                  IconButton(
                    tooltip: 'Unlink',
                    icon: const Icon(Icons.link_off_rounded),
                    onPressed: () => Versions.unlink(v),
                  ),
                ]),
                onTap: () {
                  Navigator.pop(ctx);
                  Versions.switchTo(context, ref, v);
                },
              ),
            if (sugg.isNotEmpty) ...[
              const Divider(height: 28),
              const Text('Maybe versions of this song', style: TextStyle(fontWeight: FontWeight.w600)),
              for (final v in sugg)
                ListTile(
                  title: Text(v.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${v.artist} · ${Versions.label(v)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: TextButton(onPressed: () => Versions.link(song, v), child: const Text('Link')),
                ),
            ],
          ]),
        );
      },
    ),
  );
}

/// The linked instrumental (or, for an instrumental, its song) when that
/// feature is on: (other, whether [song] is the instrumental).
(Song, bool)? _instrumentalPair(Song song, List<Song> all) =>
    AppFeatures.isOn(Feature.instrumentals) ? Instrumentals.pairOf(song, all) : null;

/// One difference between two versions' lyrics (item 16). Times are where
/// it sits in each file (-1 = that file has no timed lyrics there).
class LyricDiff {
  final String kind; // 'added' (only in B), 'removed' (only in A), 'changed'
  final String a, b;
  final int aMs, bMs;
  const LyricDiff(this.kind, this.a, this.b, this.aMs, this.bMs);
}

class VersionCompare {
  final Song a, b;
  final List<LyricDiff> diffs;
  const VersionCompare(this.a, this.b, this.diffs);

  /// The comparison you're looking at; marks show while A or B plays.
  static final active = ValueNotifier<VersionCompare?>(null);

  bool involves(Song s) => s.filePath == a.filePath || s.filePath == b.filePath;
  bool isB(Song s) => s.filePath == b.filePath;

  static Future<VersionCompare?> run(Song a, Song b) async {
    final la = await LyricsService.savedOnly(a);
    final lb = await LyricsService.savedOnly(b);
    if (la == null || lb == null) return null;
    List<(int, String, String)> lines(LyricsData d) => [
          for (final l in d.lines)
            if (Versions._norm(l.text).isNotEmpty)
              (d.synced ? l.timestamp.inMilliseconds : -1, Versions._norm(l.text), l.text.trim()),
        ];
    final x = lines(la), y = lines(lb);
    // LCS table on normalized lines.
    final n = x.length, m = y.length;
    final t = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        t[i][j] = x[i].$2 == y[j].$2 ? t[i + 1][j + 1] + 1 : (t[i + 1][j] >= t[i][j + 1] ? t[i + 1][j] : t[i][j + 1]);
      }
    }
    final out = <LyricDiff>[];
    var i = 0, j = 0;
    final onlyA = <(int, String, String)>[], onlyB = <(int, String, String)>[];
    void flush() {
      final aAt = i < n ? x[i].$1 : (n > 0 ? x[n - 1].$1 : -1);
      final bAt = j < m ? y[j].$1 : (m > 0 ? y[m - 1].$1 : -1);
      // One mark per differing part, not per line.
      String join(List<(int, String, String)> ls) => ls.map((l) => l.$3).join('\n');
      if (onlyA.isNotEmpty && onlyB.isNotEmpty) {
        out.add(LyricDiff('changed', join(onlyA), join(onlyB), onlyA.first.$1, onlyB.first.$1));
      } else if (onlyA.isNotEmpty) {
        out.add(LyricDiff('removed', join(onlyA), '', onlyA.first.$1, bAt));
      } else if (onlyB.isNotEmpty) {
        out.add(LyricDiff('added', '', join(onlyB), aAt, onlyB.first.$1));
      }
      onlyA.clear();
      onlyB.clear();
    }

    while (i < n || j < m) {
      if (i < n && j < m && x[i].$2 == y[j].$2) {
        flush();
        i++;
        j++;
      } else if (j >= m || (i < n && t[i + 1][j] >= t[i][j + 1])) {
        onlyA.add(x[i++]);
      } else {
        onlyB.add(y[j++]);
      }
    }
    flush();
    return VersionCompare(a, b, out);
  }
}

Color diffColor(String kind) => switch (kind) {
      'added' => const Color(0xFF4FC3F7),
      'removed' => const Color(0xFFFF8A65),
      _ => const Color(0xFFFFD54F),
    };

String diffLabel(String kind, {required bool fromB}) => switch (kind) {
      'changed' => 'Changed part',
      'added' => fromB ? 'Only in this version' : 'Only in the other version',
      _ => fromB ? 'Only in the other version' : 'Only in this version',
    };

/// Compare the playing song with a linked version and show the marks.
Future<void> compareVersions(BuildContext context, Song a, Song b) async {
  final messenger = ScaffoldMessenger.of(context);
  final c = await VersionCompare.run(a, b);
  if (c == null) {
    messenger.showSnackBar(const SnackBar(content: Text('Both versions need saved lyrics to compare')));
    return;
  }
  VersionCompare.active.value = c;
  messenger.showSnackBar(SnackBar(
    content: Text(c.diffs.isEmpty
        ? 'Same lyrics in both versions'
        : '${c.diffs.length} part${c.diffs.length == 1 ? '' : 's'} differ: marked above the seek bar, tap one to A/B'),
  ));
}

/// Thin strip of tappable marks above the seek bar.
class DiffMarks extends ConsumerWidget {
  final Song? song;
  final Duration duration;
  const DiffMarks({super.key, required this.song, required this.duration});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<VersionCompare?>(
      valueListenable: VersionCompare.active,
      builder: (_, c, __) {
        final s = song;
        if (c == null || s == null || !c.involves(s) || duration.inMilliseconds <= 0) return const SizedBox.shrink();
        final fromB = c.isB(s);
        return SizedBox(
          height: 22,
          child: LayoutBuilder(builder: (_, box) {
            final w = box.maxWidth - 24; // slider's inner track
            return Stack(children: [
              for (final d in c.diffs)
                if ((fromB ? d.bMs : d.aMs) >= 0)
                  Positioned(
                    left: 12 + w * ((fromB ? d.bMs : d.aMs) / duration.inMilliseconds).clamp(0.0, 1.0) - 9,
                    top: 0,
                    child: GestureDetector(
                      onTap: () => _abSheet(context, ref, c, d, fromB),
                      child: Container(
                        width: 18,
                        height: 22,
                        alignment: Alignment.center,
                        child: Container(
                          width: 5,
                          height: 14,
                          decoration: BoxDecoration(color: diffColor(d.kind), borderRadius: BorderRadius.circular(3)),
                        ),
                      ),
                    ),
                  ),
              Positioned(
                right: 0,
                top: 0,
                child: GestureDetector(
                  onTap: () => VersionCompare.active.value = null,
                  child: const Icon(Icons.close_rounded, size: 16, color: Colors.white38),
                ),
              ),
            ]);
          }),
        );
      },
    );
  }
}

void _abSheet(BuildContext context, WidgetRef ref, VersionCompare c, LyricDiff d, bool fromB) {
  final other = fromB ? c.a : c.b;
  final hereMs = fromB ? d.bMs : d.aMs, otherMs = fromB ? d.aMs : d.bMs;
  final hereText = fromB ? d.b : d.a, otherText = fromB ? d.a : d.b;
  Duration back(int ms) => Duration(milliseconds: ms - 1500 < 0 ? 0 : ms - 1500);
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: diffColor(d.kind), shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Text(diffLabel(d.kind, fromB: fromB), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 14),
        Text('This version', style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 12)),
        Text(hereText.isEmpty ? '(nothing here)' : hereText,
            maxLines: 6, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
        const SizedBox(height: 10),
        Text(Versions.label(other), style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 12)),
        Text(otherText.isEmpty ? '(nothing here)' : otherText,
            maxLines: 6, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('A · here'),
              onPressed: hereMs < 0
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      ref.read(audioServiceProvider).seek(back(hereMs));
                    },
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton.icon(
              icon: const Icon(Icons.swap_horiz_rounded),
              label: const Text('B · other'),
              onPressed: otherMs < 0
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      ref.read(audioServiceProvider).handler.swapCurrent(other, back(otherMs));
                    },
            ),
          ),
        ]),
      ]),
    ),
  );
}
