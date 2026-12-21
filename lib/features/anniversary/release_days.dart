import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../services/song_store.dart';
import '../../services/web_lyrics_sources.dart';
import '../now_playing/player_styles.dart';

/// Release-day anniversaries: full release dates only (from Bieberpedia or
/// typed in by you; the file's year alone isn't enough). On the day, Home
/// shows "Released 10 years ago today" with play and the song's story.
class ReleaseDays {
  static final store = SongStore('release_dates');
  static const _perRun = 40; // gentle on the wiki: the rest comes next time

  /// {"d": "2015-10-22", "src": "bieberpedia" | "manual"} or {"none": "<when checked>"}.
  static DateTime? dateOf(Song s) {
    final m = store[s.filePath];
    return m is Map ? DateTime.tryParse(m['d'] as String? ?? '') : null;
  }

  static bool isManual(Song s) => (store[s.filePath] as Map?)?['src'] == 'manual';

  static Future<void> setManual(Song s, DateTime? d) => store.put(
      s.filePath, d == null ? null : {'d': d.toIso8601String().substring(0, 10), 'src': 'manual'});

  /// Looks up dates for Bieber songs we haven't checked (or checked > 30 days ago).
  static Future<void> start() async {
    await Future<void>.delayed(const Duration(seconds: 20));
    if (!AppFeatures.isOn(Feature.releaseDays)) return;
    await store.load();
    final songs = await appContainer?.read(allSongsProvider.future) ?? const <Song>[];
    final now = DateTime.now();
    var done = 0;
    for (final s in songs) {
      if (done >= _perRun) break;
      if (!BieberpediaSource.isBieberSong(s)) continue;
      final e = store[s.filePath];
      if (e is Map) {
        if (e['d'] != null) continue;
        final checked = DateTime.tryParse(e['none'] as String? ?? '');
        if (checked != null && now.difference(checked).inDays < 30) continue;
      }
      done++;
      try {
        final info = await BieberpediaSource.instance.infoFor(s);
        final d = info?.released;
        await store.put(s.filePath,
            d != null ? {'d': d.toIso8601String().substring(0, 10), 'src': 'bieberpedia'} : {'none': now.toIso8601String()});
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 1200));
    }
  }

  /// Songs released on this day in an earlier year, oldest first.
  static List<(Song, int)> today(List<Song> songs, DateTime now) {
    final out = <(Song, int)>[];
    final seen = <String>{};
    for (final s in songs) {
      final d = dateOf(s);
      if (d == null || d.month != now.month || d.day != now.day || d.year >= now.year) continue;
      if (!seen.add('${s.title.toLowerCase()}|${d.year}')) continue; // one row per song, not per file
      out.add((s, now.year - d.year));
    }
    out.sort((a, b) => b.$2.compareTo(a.$2));
    return out;
  }
}

final anniversariesProvider = FutureProvider<List<(Song, int)>>((ref) async {
  void bump() => ref.invalidateSelf();
  ReleaseDays.store.changes.addListener(bump);
  ref.onDispose(() => ReleaseDays.store.changes.removeListener(bump));
  await ReleaseDays.store.load();
  final songs = await ref.watch(allSongsProvider.future);
  return ReleaseDays.today(songs, DateTime.now());
});

/// Home card: one row per song released on this day.
class AnniversaryCard extends ConsumerWidget {
  const AnniversaryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featureProvider(Feature.releaseDays))) return const SizedBox.shrink();
    final list = ref.watch(anniversariesProvider).valueOrNull ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [AppColors.accent.withValues(alpha: 0.25), AppColors.card]),
          borderRadius: BorderRadius.circular(18),
        ),
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Icon(Icons.cake_rounded, color: AppColors.accent),
            SizedBox(width: 8),
            Text('On this day', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          ]),
          const SizedBox(height: 10),
          for (final (s, years) in list.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                ClipRRect(borderRadius: BorderRadius.circular(8), child: PlayerArtwork(song: s, size: 52)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                    Text('Released $years year${years == 1 ? '' : 's'} ago today',
                        style: const TextStyle(color: Colors.white70, fontSize: 13)),
                  ]),
                ),
                if (BieberpediaSource.isBieberSong(s))
                  IconButton(
                    tooltip: 'Story',
                    onPressed: () => _story(context, s),
                    icon: const Icon(Icons.auto_stories_rounded),
                  ),
                IconButton.filled(
                  tooltip: 'Play',
                  onPressed: () => ref.read(audioServiceProvider).playSong(s, fromList: [for (final (x, _) in list) x]),
                  icon: const Icon(Icons.play_arrow_rounded),
                ),
              ]),
            ),
        ]),
      ),
    );
  }

  Future<void> _story(BuildContext context, Song s) async {
    final info = await BieberpediaSource.instance.infoFor(s);
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.title),
        content: SingleChildScrollView(child: Text(info?.description ?? 'No story found for this song.')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }
}

/// Song menu → Release date: shows it, and lets you type one in.
Future<void> editReleaseDate(BuildContext context, Song s) async {
  await ReleaseDays.store.load();
  if (!context.mounted) return;
  final cur = ReleaseDays.dateOf(s);
  final picked = await showDatePicker(
    context: context,
    initialDate: cur ?? DateTime(s.year > 1900 ? s.year : DateTime.now().year, 1, 1),
    firstDate: DateTime(1900),
    lastDate: DateTime.now(),
    helpText: 'Full release date of "${s.title}"',
  );
  if (picked != null) await ReleaseDays.setManual(s, picked);
}
