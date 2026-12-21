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
  static final store = SongStore('versions'); // path → {"g": group id}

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
    final extra = RegExp(r'[\(\[](.*?)[\)\]]').allMatches(s.title).map((m) => m[1]!).join(' · ');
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
        final others = Versions.linked(song, all);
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
        final sugg = Versions.suggestions(song, all);
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 20, 16, 24), children: [
            const Text('Versions', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Playing: ${Versions.label(song)}', style: const TextStyle(color: Colors.white60)),
            const SizedBox(height: 12),
            if (linked.isEmpty)
              const Text('No linked versions yet.', style: TextStyle(color: Colors.white54)),
            for (final v in linked)
              ListTile(
                leading: const Icon(Icons.swap_horiz_rounded, color: AppColors.accent),
                title: Text(v.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(Versions.label(v), maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  tooltip: 'Unlink',
                  icon: const Icon(Icons.link_off_rounded),
                  onPressed: () => Versions.unlink(v),
                ),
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
