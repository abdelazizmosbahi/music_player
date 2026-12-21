import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/web_lyrics_sources.dart';
import 'versions.dart';

/// Item 22: a map of one song's demos, leaks, final and remixes. Your linked
/// files (item 15) are nodes you can play; versions Bieberpedia lists that
/// you don't have are greyed out.
class _Node {
  final String title, sub;
  final Song? song; // null = not in your library
  final int stage; // 0 early, 1 final, 2 later
  const _Node(this.title, this.sub, this.song, this.stage);
}

int _stage(String text) {
  final t = text.toLowerCase();
  if (RegExp(r'\b(demo|leak|leaked|original version|unreleased|snippet|reference|rough|early|v\d)\b').hasMatch(t)) return 0;
  if (RegExp(r'\b(remix|live|acous\w*|accoustic|sped|slowed|instrumental|edit|remaster|rework|mix|version|cover|piano)\b').hasMatch(t)) {
    return 2;
  }
  return 1;
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

Future<List<_Node>> _build(Song song, List<Song> all) async {
  final mine = [song, ...Versions.linked(song, all)];
  final nodes = <_Node>[
    for (final s in mine) _Node(s.title, Versions.label(s), s, _stage('${s.title} ${s.album} ${s.filePath.split('/').last}')),
  ];
  // Bieberpedia's list: a version you have (chosen for a file, or named in
  // its title/album/folder) is that file; the others are greyed.
  final info = await BieberpediaSource.instance.rawInfoFor(song);
  if (info != null && info.multi) {
    await BieberpediaSource.choices.load();
    final page = _norm(info.pageTitle);
    for (final v in info.versions) {
      final key = _norm(v.name).replaceAll(page, '').trim();
      final owned = mine.any((s) {
        final chosen = (BieberpediaSource.choices[s.filePath] as Map?)?['v'];
        if (chosen == v.name) return true;
        if (key.isEmpty) return false;
        return _norm('${s.title} ${s.album} ${s.filePath}').contains(key);
      });
      if (!owned) {
        nodes.add(_Node(v.name, [v.artists, if (v.date != null) v.date!].where((x) => x.isNotEmpty).join(' · '),
            null, _stage(v.name) == 1 && RegExp(r'\d').hasMatch(v.name) ? 0 : _stage(v.name)));
      }
    }
  }
  return nodes;
}

Future<void> showFamilyTree(BuildContext context, Song song) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => FamilyTreeScreen(song: song)));

class FamilyTreeScreen extends ConsumerWidget {
  final Song song;
  const FamilyTreeScreen({super.key, required this.song});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    final playing = ref.watch(currentSongProvider).valueOrNull;
    return Scaffold(
      appBar: AppBar(title: Text('${Versions.base(song.title).isEmpty ? song.title : song.title.split('(').first.trim()} · family')),
      body: FutureBuilder<List<_Node>>(
        future: _build(song, all),
        builder: (_, snap) {
          final nodes = snap.data;
          if (nodes == null) return const Center(child: CircularProgressIndicator());
          const stages = ['Early: demos & leaks', 'Final', 'Later: remixes, live, others'];
          final groups = [for (var i = 0; i < 3; i++) nodes.where((n) => n.stage == i).toList()];
          final shown = [for (var i = 0; i < 3; i++) if (groups[i].isNotEmpty) i];
          return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
            if (nodes.length == 1)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('Link other versions of this song (player menu > Versions) to grow its tree.',
                    style: TextStyle(color: Colors.white60)),
              ),
            for (var k = 0; k < shown.length; k++) ...[
              Text(stages[shown[k]].toUpperCase(),
                  style: const TextStyle(color: Colors.white54, fontSize: 12, letterSpacing: 1.2)),
              const SizedBox(height: 8),
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (final n in groups[shown[k]])
                  _NodeCard(node: n, now: n.song != null && n.song!.filePath == playing?.filePath),
              ]),
              if (k < shown.length - 1)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Center(child: Icon(Icons.south_rounded, color: Colors.white24, size: 30)),
                ),
            ],
          ]);
        },
      ),
    );
  }
}

class _NodeCard extends ConsumerWidget {
  final _Node node;
  final bool now;
  const _NodeCard({required this.node, required this.now});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owned = node.song != null;
    final w = (MediaQuery.of(context).size.width - 42) / 2;
    return Opacity(
      opacity: owned ? 1 : 0.42,
      child: Material(
        color: now ? AppColors.accent.withOpacity(0.18) : AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: owned ? () => ref.read(audioServiceProvider).playSong(node.song!) : null,
          child: Container(
            width: w,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: now ? AppColors.accent : Colors.white12, style: owned ? BorderStyle.solid : BorderStyle.none),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(owned ? (now ? Icons.graphic_eq_rounded : Icons.play_circle_fill_rounded) : Icons.help_outline_rounded,
                    size: 18, color: owned ? AppColors.accent : Colors.white54),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(node.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ]),
              const SizedBox(height: 4),
              Text(owned ? node.sub : (node.sub.isEmpty ? 'Not in your library' : '${node.sub}\nNot in your library'),
                  maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 12)),
            ]),
          ),
        ),
      ),
    );
  }
}
