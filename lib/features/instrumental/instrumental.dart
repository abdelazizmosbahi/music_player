import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/duration_formatter.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../services/song_store.dart';

/// Instrumentals linked to their songs. Found from the title or file name
/// ("Instrumental", an "ins" folder…), same title and closest length; you
/// can change or remove a link. While playing, one tap switches between the
/// song and its instrumental at the same moment (both play in step).
class Instrumentals {
  /// Song path → {instrumental path: 1} (a map, so it follows renames),
  /// 'none' (no instrumental), or 'notins' on a file wrongly seen as one.
  static final store = SongStore('instrumentals', mirror: SongStore.inBiebs('instrumentals.json'));

  static final _word = RegExp(r'instrumental|karaoke|\b(?:inst|ins)\b\.?(?=\s*[)\]])', caseSensitive: false);
  static final _folder = RegExp(r'/(?:ins|inst|instrumentals?)/', caseSensitive: false);

  static String _file(String path) => path.split('/').last;

  /// Looks like an instrumental (and you didn't say it isn't).
  static bool isInstrumental(Song s) {
    if (store[s.filePath] == 'notins') return false;
    return _word.hasMatch(s.title) ||
        _word.hasMatch(s.version) ||
        _word.hasMatch(_file(s.filePath)) ||
        _folder.hasMatch(s.filePath);
  }

  static final _noise = RegExp(
      r'\s*[(\[][^)\]]*(?:feat|ft\.|with |instrumental|karaoke|\binst?\b|official|audio|video|lyric|explicit|clean|remaster|hq)[^)\]]*[)\]]',
      caseSensitive: false);

  /// Title reduced to what both versions share ([base]: no brackets at all).
  static String key(Song s, {bool base = false, bool file = false}) {
    var t = file ? '' : s.title.trim();
    if (t.isEmpty || t.toLowerCase() == '<unknown>') t = _file(s.filePath).replaceFirst(RegExp(r'\.\w+$'), '');
    t = t.replaceAll('_', ' ');
    final dash = t.indexOf(' - ');
    if (dash > 0) {
      final head = t.substring(0, dash).toLowerCase();
      final artist = s.artist.toLowerCase();
      if (head.contains('bieber') || (artist.length > 2 && !artist.startsWith('<') && head.contains(artist))) {
        t = t.substring(dash + 3);
      }
    }
    t = t.replaceFirst(RegExp(r'^(?:\d{1,3}[\s.\-]+|jb\s+)', caseSensitive: false), '');
    t = t.replaceAll(base ? RegExp(r'\s*[(\[][^)\]]*[)\]]') : _noise, '');
    t = t.replaceAll(RegExp(r'\b(?:official\s+)?(?:instrumental\w*|karaoke)\b.*$', caseSensitive: false), '');
    t = t.replaceAll(RegExp(r'\s+(?:feat|ft)\.?\s.*$', caseSensitive: false), '');
    if (file) t = t.replaceAll(RegExp(r'\s+-\s+.*$'), '');
    return t.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  static List<Song>? _cacheFor;
  static Map<String, String> _auto = const {};

  /// Song path → instrumental path, found automatically: same title (then
  /// same title without any brackets), closest length.
  static Map<String, String> auto(List<Song> all) {
    if (identical(_cacheFor, all)) return _auto;
    final ins = <Song>[];
    final full = <String, List<Song>>{}, bare = <String, List<Song>>{};
    for (final s in all) {
      if (isInstrumental(s)) {
        ins.add(s);
        continue;
      }
      final k = key(s), b = key(s, base: true);
      if (k.length >= 2) full.putIfAbsent(k, () => []).add(s);
      if (b.length >= 2) bare.putIfAbsent(b, () => []).add(s);
    }
    final out = <String, String>{};
    Song? best(Song i, Iterable<Song> vs) {
      Song? pick;
      var bestScore = 1 << 30;
      for (final v in vs) {
        if (out.containsKey(v.filePath)) continue;
        final gap = (v.duration - i.duration).inMilliseconds.abs();
        if (gap > 60000) continue;
        // Closest length wins; same artist or album breaks near-ties.
        var score = gap;
        if (v.artist == i.artist) score -= 1500;
        if (v.album == i.album && v.album.isNotEmpty) score -= 1000;
        if (score < bestScore) {
          bestScore = score;
          pick = v;
        }
      }
      return pick;
    }

    // Exact twins first (same length), so they never lose to a near one.
    ins.sort((a, b) => a.filePath.compareTo(b.filePath));
    for (final i in ins) {
      final fullKeys = {key(i), key(i, file: true)}..removeWhere((k) => k.length < 2);
      final bareKeys = {key(i, base: true), key(i, base: true, file: true)}..removeWhere((k) => k.length < 2);
      final v = best(i, [for (final k in fullKeys) ...?full[k]]) ?? best(i, [for (final k in bareKeys) ...?bare[k]]);
      if (v != null) out[v.filePath] = i.filePath;
    }
    _cacheFor = all;
    return _auto = out;
  }

  static Map<String, String> _links(List<Song> all) {
    final m = Map<String, String>.from(auto(all));
    final manual = <String>{};
    for (final k in store.keys) {
      final v = store[k];
      if (v == 'none') {
        m.remove(k);
      } else if (v is Map && v.isNotEmpty) {
        final p = v.keys.first as String;
        m[k] = p;
        manual.add(p);
      }
    }
    // An instrumental you linked by hand leaves its automatic song.
    m.removeWhere((k, p) => manual.contains(p) && !(store[k] is Map && (store[k] as Map).containsKey(p)));
    m.removeWhere((k, p) => store[p] == 'notins');
    return m;
  }

  /// Every link at once: song path → its instrumental's path.
  static Map<String, String> links(List<Song> all) => _links(all);

  static Song? _byPath(List<Song> all, String path) => all.where((s) => s.filePath == path).firstOrNull;

  /// The instrumental of [s] (null when none).
  static Song? instrumentalOf(Song s, List<Song> all) {
    final p = _links(all)[s.filePath];
    return p == null ? null : _byPath(all, p);
  }

  /// The song [ins] is the instrumental of (null when none).
  static Song? vocalOf(Song ins, List<Song> all) {
    for (final e in _links(all).entries) {
      if (e.value == ins.filePath) return _byPath(all, e.key);
    }
    return null;
  }

  /// The other version to switch to, and whether [s] is the instrumental.
  static (Song other, bool sIsIns)? pairOf(Song s, List<Song> all) {
    final i = instrumentalOf(s, all);
    if (i != null) return (i, false);
    final v = vocalOf(s, all);
    if (v != null) return (v, true);
    return null;
  }

  static Future<void> link(Song vocal, Song ins) async {
    // Take the instrumental away from any other song first.
    for (final k in store.keys.toList()) {
      final v = store[k];
      if (k != vocal.filePath && v is Map && v.containsKey(ins.filePath)) await store.put(k, 'none');
    }
    if (store[ins.filePath] == 'notins') await store.put(ins.filePath, null);
    await store.put(vocal.filePath, {ins.filePath: 1});
  }

  static Future<void> unlink(Song vocal) => store.put(vocal.filePath, 'none');
  static Future<void> notInstrumental(Song s, bool not) => store.put(s.filePath, not ? 'notins' : null);
}

/// Pick the instrumental of [song] (or, for an instrumental, its song) and link them.
Future<void> pickInstrumentalLink(BuildContext context, Song song, List<Song> all) async {
  final isIns = Instrumentals.isInstrumental(song);
  final chosen = await Navigator.push<Song>(
    context,
    MaterialPageRoute(builder: (_) => _PickSong(song: song, all: all, wantIns: !isIns)),
  );
  if (chosen == null) return;
  isIns ? await Instrumentals.link(chosen, song) : await Instrumentals.link(song, chosen);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(isIns ? 'Linked to "${chosen.title}"' : 'Instrumental linked: switch in the player')));
  }
}

/// Player: "Vocals | Instrumental" while the song has a linked version.
class InstrumentalSwitch extends ConsumerWidget {
  final Song song;
  const InstrumentalSwitch({super.key, required this.song});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featureProvider(Feature.instrumentals))) return const SizedBox.shrink();
    final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    return ValueListenableBuilder<int>(
      valueListenable: Instrumentals.store.changes,
      builder: (_, __, ___) {
        final pair = Instrumentals.pairOf(song, all);
        if (pair == null) return const SizedBox.shrink();
        final (other, isIns) = pair;
        final handler = ref.read(audioServiceProvider).handler;
        // Ready and in step before you tap.
        if (handler.currentSong?.id == song.id) {
          WidgetsBinding.instance.addPostFrameCallback((_) => handler.prepareAlt(other));
        }
        return StreamBuilder<String?>(
          stream: handler.altSongId,
          builder: (_, snap) {
            final switched = snap.data == song.id;
            final insHeard = isIns != switched; // hearing the instrumental now
            Widget seg(String label, IconData icon, bool selected, bool wantIns) => Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: selected ? null : () => handler.setAlt(other, wantIns != isIns),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: BoxDecoration(
                        color: selected ? Colors.white.withValues(alpha: 0.9) : Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(icon, size: 16, color: selected ? Colors.black : Colors.white70),
                        const SizedBox(width: 6),
                        Text(label,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: selected ? Colors.black : Colors.white70)),
                      ]),
                    ),
                  ),
                );
            return Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Container(
                width: 250,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Row(children: [
                  seg('Vocals', Icons.mic_rounded, !insHeard, false),
                  seg('Instrumental', Icons.piano_rounded, insHeard, true),
                ]),
              ),
            );
          },
        );
      },
    );
  }
}

/// Song info: the linked instrumental (or song), with change / remove.
class InstrumentalInfo extends ConsumerWidget {
  final Song song;
  const InstrumentalInfo({super.key, required this.song});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!AppFeatures.isOn(Feature.instrumentals)) return const SizedBox.shrink();
    final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    return ValueListenableBuilder<int>(
      valueListenable: Instrumentals.store.changes,
      builder: (_, __, ___) {
        final isIns = Instrumentals.isInstrumental(song);
        final other = isIns ? Instrumentals.vocalOf(song, all) : Instrumentals.instrumentalOf(song, all);
        final label = isIns ? 'Song' : 'Instrumental';
        Future<void> pick() => pickInstrumentalLink(context, song, all);

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            SizedBox(width: 100, child: Text(label, style: const TextStyle(color: Colors.white54, fontSize: 13))),
            Expanded(
              child: Text(
                  other == null
                      ? 'Not linked'
                      : '${other.title}${other.version.isEmpty ? '' : ' (${other.version})'} · ${DurationFormatter.format(other.duration)}',
                  style: TextStyle(color: other == null ? Colors.white38 : Colors.white, fontSize: 14)),
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.edit_rounded, size: 20, color: AppColors.accent),
              onSelected: (v) async {
                switch (v) {
                  case 'pick':
                    await pick();
                  case 'remove':
                    if (isIns) {
                      if (other != null) await Instrumentals.unlink(other);
                    } else {
                      await Instrumentals.unlink(song);
                    }
                  case 'notins':
                    await Instrumentals.notInstrumental(song, true);
                  case 'isins':
                    await Instrumentals.notInstrumental(song, false);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'pick', child: Text(other == null ? 'Link ${label.toLowerCase()}…' : 'Change…')),
                if (other != null) const PopupMenuItem(value: 'remove', child: Text('Remove link')),
                if (isIns) const PopupMenuItem(value: 'notins', child: Text('This is not an instrumental')),
                if (!isIns && Instrumentals.store[song.filePath] == 'notins')
                  const PopupMenuItem(value: 'isins', child: Text('This is an instrumental')),
              ],
            ),
          ]),
        );
      },
    );
  }
}

/// Search your songs to link: same title first.
class _PickSong extends StatefulWidget {
  final Song song;
  final List<Song> all;
  final bool wantIns;
  const _PickSong({required this.song, required this.all, required this.wantIns});

  @override
  State<_PickSong> createState() => _PickSongState();
}

class _PickSongState extends State<_PickSong> {
  late final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = Instrumentals.key(widget.song);
    final q = _q.text.trim().toLowerCase();
    final list = widget.all.where((s) {
      if (s.filePath == widget.song.filePath) return false;
      if (q.isEmpty) return Instrumentals.key(s) == k || Instrumentals.isInstrumental(s) == widget.wantIns && Instrumentals.key(s).contains(k);
      return '${s.title} ${s.artist} ${s.filePath.split('/').last}'.toLowerCase().contains(q);
    }).toList()
      ..sort((a, b) {
        int rank(Song s) => (Instrumentals.key(s) == k ? 0 : 2) + (Instrumentals.isInstrumental(s) == widget.wantIns ? 0 : 1);
        final r = rank(a) - rank(b);
        return r != 0
            ? r
            : (a.duration - widget.song.duration).inSeconds.abs() - (b.duration - widget.song.duration).inSeconds.abs();
      });
    return Scaffold(
      appBar: AppBar(title: Text(widget.wantIns ? 'Pick the instrumental' : 'Pick the song')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            controller: _q,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search your songs'),
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? const Center(child: Text('No match: search by name', style: TextStyle(color: Colors.white54)))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final s = list[i];
                    return ListTile(
                      leading: Icon(Instrumentals.isInstrumental(s) ? Icons.piano_rounded : Icons.mic_rounded),
                      title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${s.artist} · ${DurationFormatter.format(s.duration)}\n${s.filePath.split('/').last}',
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      isThreeLine: true,
                      onTap: () => Navigator.pop(context, s),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
