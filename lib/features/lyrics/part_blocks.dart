import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import '../../data/models/song_parts.dart';
import '../../providers/media_provider.dart';
import '../../services/audio_player_service.dart';
import '../../services/lyrics_service.dart';
import '../../services/web_lyrics_sources.dart';
import 'lyrics_save_helper.dart';
import '../../data/models/artist_credits.dart';
import '../../shared_widgets/artist_avatar.dart';

Color partColor(PartKind k) => switch (k) {
      PartKind.intro => const Color(0xFF7E8CA0),
      PartKind.verse => const Color(0xFF4FA3E0),
      PartKind.preChorus => const Color(0xFFB08CF0),
      PartKind.chorus => const Color(0xFF1DB954),
      PartKind.bridge => const Color(0xFFF0A04F),
      PartKind.drop => const Color(0xFFE0507A),
      PartKind.outro => const Color(0xFF7E8CA0),
    };

/// Loops one part: when playback passes its end, it goes back to its start.
class PartLoop {
  static final active = ValueNotifier<(String, int, int)?>(null); // (songId, startMs, endMs)
  static StreamSubscription<Duration>? _pos;
  static StreamSubscription<Song?>? _song;

  static void toggle(AudioPlayerService audio, Song song, int start, int end) {
    final a = active.value;
    stop();
    if (a != null && a.$1 == song.id && a.$2 == start) return;
    active.value = (song.id, start, end);
    _pos = audio.positionStream.listen((p) {
      final v = active.value;
      if (v != null && p.inMilliseconds >= v.$3) audio.seek(Duration(milliseconds: v.$2));
    });
    _song = audio.currentSongStream.listen((s) {
      if (s != null && s.id != song.id) stop();
    });
  }

  static void stop() {
    _pos?.cancel();
    _song?.cancel();
    _pos = _song = null;
    active.value = null;
  }
}

class _Block {
  final PartMark part;
  final int start, end;
  const _Block(this.part, this.start, this.end);
}

/// Colored part blocks above the seek bar (item 12). Needs timed lyrics
/// with parts; shows nothing otherwise.
class PartBlocks extends ConsumerStatefulWidget {
  final Song? song;
  final Duration duration;
  const PartBlocks({super.key, required this.song, required this.duration});
  @override
  ConsumerState<PartBlocks> createState() => _PartBlocksState();
}

class _PartBlocksState extends ConsumerState<PartBlocks> {
  String? _for;
  List<_Block> _blocks = const [];
  StreamSubscription<String>? _changed;

  @override
  void initState() {
    super.initState();
    // Reload when this song's lyrics are saved (e.g. parts just fetched).
    _changed = LyricsService.instance.changes.listen((id) {
      final s = widget.song;
      if (s != null && id == s.id) _load(s);
    });
  }

  @override
  void dispose() {
    _changed?.cancel();
    super.dispose();
  }

  Future<void> _load(Song s) async {
    _for = s.id;
    final d = await LyricsService.savedOnly(s);
    if (!mounted || _for != s.id) return;
    setState(() => _blocks = d == null ? const [] : blocksOf(d, widget.duration.inMilliseconds));
  }

  static List<_Block> blocksOf(LyricsData d, int total) {
    if (!d.synced || d.parts.isEmpty || d.lines.isEmpty) return const [];
    final parts = [...d.parts]..sort((a, b) => a.index.compareTo(b.index));
    return [
      for (var i = 0; i < parts.length; i++)
        _Block(
          parts[i],
          d.lines[parts[i].index.clamp(0, d.lines.length - 1)].timestamp.inMilliseconds,
          i + 1 < parts.length ? d.lines[parts[i + 1].index.clamp(0, d.lines.length - 1)].timestamp.inMilliseconds : total,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.song;
    final total = widget.duration.inMilliseconds;
    if (s == null || total <= 0) return const SizedBox.shrink();
    if (_for != s.id) {
      _blocks = const [];
      _load(s);
    }
    if (_blocks.isEmpty) return const SizedBox.shrink();
    final audio = ref.read(audioServiceProvider);
    return ValueListenableBuilder<(String, int, int)?>(
      valueListenable: PartLoop.active,
      builder: (_, loop, __) => SizedBox(
        height: 14,
        child: LayoutBuilder(builder: (_, box) {
          final w = box.maxWidth - 24; // slider's inner track
          return Stack(children: [
            for (final b in _blocks)
              Positioned(
                left: 12 + w * (b.start / total).clamp(0.0, 1.0),
                width: (w * ((b.end - b.start) / total).clamp(0.0, 1.0) - 2).clamp(2.0, double.infinity),
                top: 0,
                height: 14,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => audio.seek(Duration(milliseconds: b.start)),
                  onLongPress: () {
                    PartLoop.toggle(audio, s, b.start, b.end);
                    final on = PartLoop.active.value != null;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      duration: const Duration(seconds: 2),
                      content: Text(on ? 'Looping ${b.part.kind.label}. Long-press again to stop' : 'Loop off'),
                    ));
                    if (on) audio.seek(Duration(milliseconds: b.start));
                  },
                  child: Center(
                    child: Container(
                      height: loop != null && loop.$1 == s.id && loop.$2 == b.start ? 9 : 5,
                      decoration: BoxDecoration(
                        color: partColor(b.part.kind).withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
              ),
          ]);
        }),
      ),
    );
  }
}

/// Lyrics menu > "Get song parts from the web": copies "[Chorus: X]"
/// headers from Bieberpedia / Genius onto these timed lyrics by matching
/// line text. Parts you set by hand are only replaced if you say so.
Future<void> getPartsFromWeb(BuildContext context, Song song, LyricsData data) async {
  final messenger = ScaffoldMessenger.of(context);
  if (data.meta['parts'] == 'manual') {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Replace your parts?'),
        content: const Text('You marked the parts of this song by hand. Replace them with the ones from the web?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep mine')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Replace')),
        ],
      ),
    );
    if (ok != true) return;
  }
  messenger.showSnackBar(const SnackBar(content: Text('Looking for song parts…')));
  String? web;
  if (BieberpediaSource.isBieberSong(song)) {
    final info = await BieberpediaSource.instance.infoFor(song);
    web = info?.markedLyrics ?? info?.lyrics;
  }
  web ??= await GeniusSource.findLyrics(LyricsService.cleanTitle(song.title, song.filePath), song.artist);
  final parts = web == null ? null : SongParts.transfer([for (final l in data.lines) l.text], web);
  messenger.hideCurrentSnackBar();
  if (parts == null) {
    messenger.showSnackBar(const SnackBar(
        content: Text('No song parts found that match these lyrics. You can mark them in Sync lyrics.')));
    return;
  }
  if (!context.mounted) return;
  await saveLyricsWithFeedback(context, song, data.copyWith(parts: parts).withMeta('parts', 'web'));
  messenger.showSnackBar(SnackBar(content: Text('Added ${parts.length} song parts')));
}

/// Picks a song part and who sings it; returns a header label such as
/// "Chorus: Justin Bieber & Tyga", "" to remove the part, or null.
Future<String?> pickPartLabel(BuildContext context, Song song, {PartMark? current}) {
  final credits = ArtistCredits.of(song);
  final names = [credits.main, ...credits.featured].where((n) => n.trim().isNotEmpty).toList();
  var kind = current?.kind ?? PartKind.verse;
  final picked = <String>{for (final s in current?.singers ?? const <PartSinger>[]) s.name};
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF1E1E1E),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Song part', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final k in PartKind.values)
                ChoiceChip(
                  label: Text(k.label),
                  selected: kind == k,
                  showCheckmark: false,
                  selectedColor: partColor(k).withValues(alpha: 0.5),
                  onSelected: (_) => set(() => kind = k),
                ),
            ]),
            if (names.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text('Who sings it (pick 2+ for together)', style: TextStyle(color: Colors.white70)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final n in names)
                  FilterChip(
                    avatar: ArtistAvatar(name: n, size: 24),
                    label: Text(n),
                    selected: picked.contains(n),
                    showCheckmark: false,
                    onSelected: (on) => set(() => on ? picked.add(n) : picked.remove(n)),
                  ),
              ]),
            ],
            const SizedBox(height: 12),
            Row(children: [
              if (current != null)
                TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Remove part')),
              const Spacer(),
              FilledButton(
                onPressed: () {
                  // Same kind keeps its name ("Verse 2"), only singers change.
                  final base = current != null && current.kind == kind ? current.label.split(':').first.trim() : kind.label;
                  Navigator.pop(ctx, picked.isEmpty ? base : '$base: ${[for (final n in names) if (picked.contains(n)) n].join(' & ')}');
                },
                child: const Text('Set part'),
              ),
            ]),
          ]),
        ),
      ),
    ),
  );
}
