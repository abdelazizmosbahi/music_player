import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../services/web_lyrics_sources.dart';
import 'collection.dart';
import 'tracker.dart';

/// Which tracker song each of your files is: sure matches (OG file name,
/// credits, length…) and the files you picked yourself.
class TrackerLinks {
  final Map<String, TrackerSong> byPath;
  /// Tracker song ids you have (found or marked by you).
  final Set<String> have;
  const TrackerLinks(this.byPath, this.have);
  static const empty = TrackerLinks({}, {});

  /// Your tracker picks: id → 1 (have), 0 (don't), {path: 1} (these files).
  static Map<String, dynamic> get marks => Map<String, dynamic>.from(Collection.marks['tracker_marks'] as Map? ?? const {});

  static Future<TrackerLinks> compute(List<Song> all) async {
    await Collection.marks.load();
    await Tracker.load();
    final marks = TrackerLinks.marks;
    final byId = {for (final t in Tracker.all) t.id: t};
    final byPath = <String, TrackerSong>{};
    var n = 0;
    for (final s in all) {
      // Let the screen draw between batches: 1000+ files.
      if (++n % 150 == 0) await Future<void>.delayed(Duration.zero);
      if (!BieberpediaSource.isBieberSong(s)) continue;
      final r = Tracker.forFile(s);
      if (r == null || !r.sure) continue;
      final m = marks[r.song.id];
      if (m == 0 || m is Map) continue; // you said otherwise
      byPath[s.filePath] = r.song;
    }
    final have = <String>{for (final t in byPath.values) t.id};
    for (final e in marks.entries) {
      final t = byId[e.key];
      if (t == null) continue;
      if (e.value == 1) have.add(t.id);
      if (e.value is Map && (e.value as Map).isNotEmpty) {
        have.add(t.id);
        for (final p in (e.value as Map).keys) {
          byPath[p as String] = t;
        }
      }
    }
    return TrackerLinks(byPath, have);
  }
}

/// Recomputed with the library; call [refreshTrackerLinks] after a mark.
final trackerLinksProvider = FutureProvider<TrackerLinks>((ref) async {
  final all = await ref.watch(allSongsProvider.future);
  return TrackerLinks.compute(all);
});

void refreshTrackerLinks(WidgetRef ref) => ref.invalidate(trackerLinksProvider);

/// A small "verified" mark: this file is a song of the tracker.
class TrackerBadge extends ConsumerWidget {
  final Song song;
  final double size;
  const TrackerBadge(this.song, {super.key, this.size = 14});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featureProvider(Feature.trackerBadge))) return const SizedBox.shrink();
    final t = ref.watch(trackerLinksProvider.select((a) => a.valueOrNull?.byPath[song.filePath]));
    if (t == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 5),
      child: Tooltip(
        message: 'Verified: ${t.title} in the tracker (${t.era})',
        child: Icon(Icons.verified_rounded, size: size, color: AppColors.accent),
      ),
    );
  }
}

/// A leaked song of an era you don't have: from the tracker, or from
/// Bieberpedia when the tracker doesn't list it.
class MissingLeak {
  final String title;
  final String? detail;
  final TrackerSong? tracker;
  const MissingLeak(this.title, this.detail, this.tracker);
}

/// [era]'s leaked songs you don't have yet.
Future<List<MissingLeak>> missingLeaks(CollectionEra era, List<Song> all, TrackerLinks links) async {
  await Tracker.load();
  final eras = Tracker.eras[era.key] ?? const <String>[];
  final out = <MissingLeak>[];
  final marks = TrackerLinks.marks;
  for (final t in Tracker.all) {
    if (!eras.contains(t.era) || !t.isLeaked || links.have.contains(t.id)) continue;
    if (marks[t.id] == 1) continue;
    out.add(MissingLeak(t.cleanTitle, [
      if (t.version != null) t.version!,
      if (t.length != null) t.length!,
      'leaked ${t.leaked}',
    ].join(' · '), t));
  }
  // Bieberpedia's leaks the tracker doesn't know.
  final bp = await Collection.cached(era) ?? const <CollectionEntry>[];
  final leaked = [for (final e in bp) if (e.status == 'leaked' && e.demo == null) e];
  final found = Collection.match(leaked, all);
  for (final e in leaked) {
    if ((found[e.id]?.owned ?? false) || Collection.marks[e.id] == 'have') continue;
    if (Tracker.forEntry(e, era).isNotEmpty) continue;
    out.add(MissingLeak(e.title, [if (e.version != null) e.version!, if (e.feat != null) 'with ${e.feat}', 'Bieberpedia'].join(' · '), null));
  }
  out.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  return out;
}

final _missingProvider = FutureProvider.family<List<MissingLeak>, String>((ref, key) async {
  final era = collectionEras.firstWhere((e) => e.key == key);
  final all = await ref.watch(allSongsProvider.future);
  final links = await ref.watch(trackerLinksProvider.future);
  return missingLeaks(era, all, links);
});

/// Under an era album's songs: the leaks of that era you don't have,
/// faded, with what the tracker knows. (A sliver.)
class MissingLeaksSliver extends ConsumerWidget {
  final CollectionEra era;
  const MissingLeaksSliver({super.key, required this.era});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featureProvider(Feature.missingLeaks))) return const SliverToBoxAdapter();
    final list = ref.watch(_missingProvider(era.key)).valueOrNull;
    if (list == null || list.isEmpty) return const SliverToBoxAdapter();
    return SliverList.list(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 2),
        child: Text('LEAKED · NOT IN YOUR LIBRARY (${list.length})',
            style: const TextStyle(color: Colors.white54, letterSpacing: 1.4, fontSize: 12, fontWeight: FontWeight.w700)),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text('From the tracker and Bieberpedia', style: TextStyle(color: Colors.white38, fontSize: 11)),
      ),
      for (final m in list)
        Opacity(
          opacity: 0.55,
          child: ListTile(
            dense: true,
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.white24, style: BorderStyle.solid),
              ),
              child: const Icon(Icons.cloud_off_rounded, size: 18, color: Colors.white54),
            ),
            title: Text(m.title, style: const TextStyle(fontStyle: FontStyle.italic)),
            subtitle: m.detail == null ? null : Text(m.detail!, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: m.tracker == null
                ? null
                : () => showModalBottomSheet<void>(
                      context: context,
                      backgroundColor: AppColors.surface,
                      isScrollControlled: true,
                      builder: (_) => SafeArea(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                          child: SingleChildScrollView(child: TrackerVersions(versions: [m.tracker!], title: 'Tracker · not in your library')),
                        ),
                      ),
                    ),
          ),
        ),
    ]);
  }
}
