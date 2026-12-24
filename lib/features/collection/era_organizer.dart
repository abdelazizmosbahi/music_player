import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/song_file_actions.dart';
import '../../services/task_queue.dart';
import '../../services/web_lyrics_sources.dart';
import '../instrumental/instrumental.dart';
import 'collection.dart';

/// One file to put where Bieberpedia says it belongs.
class OrganizeMove {
  final Song song;
  final String toFolder;
  /// New album tag ("Changes Era"), or null to keep it.
  final String? album;
  final String reason;
  final bool instrumental;
  const OrganizeMove(this.song, this.toFolder, this.album, this.reason, {this.instrumental = false});
}

/// Leaks in "<Era> Era" folders that Bieberpedia places in another era go
/// to that era's folder (album tag updated); an instrumental goes next to
/// its song. Files you lock are never moved. Nothing happens without your
/// OK: [plan] only lists, the screen moves what you keep ticked.
class EraOrganizer {
  static String _n(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'\s*era$'), '').replaceAll(RegExp(r'[^a-z0-9]+'), '');

  // ─── Locks (kept with the collection, so in BIEBS/collections.json) ───
  static Map<String, dynamic> get _locks =>
      Map<String, dynamic>.from(Collection.marks['locked_files'] as Map? ?? const {});

  static bool isLocked(Song s) => _locks.containsKey(s.filePath);

  static Future<void> setLocked(Song s, bool on) async {
    await Collection.marks.load();
    final m = _locks;
    on ? m[s.filePath] = 1 : m.remove(s.filePath);
    await Collection.marks.put('locked_files', m.isEmpty ? null : m);
  }

  /// The era a folder named "<Era> Era" stands for (null for any other folder).
  static CollectionEra? eraOfFolder(String name) {
    if (!name.toLowerCase().trim().endsWith(' era')) return null;
    final n = _n(name);
    for (final e in collectionEras) {
      if ({_n(e.name), e.key, for (final u in e.unreleased) _n(u), for (final a in e.albums) _n(a)}.contains(n)) return e;
    }
    return null;
  }

  static String _dir(String path) => path.substring(0, path.lastIndexOf('/'));

  /// [era]'s folder beside [parent]'s other era folders (made if missing).
  static String folderFor(String parent, CollectionEra era) {
    try {
      for (final d in Directory(parent).listSync().whereType<Directory>()) {
        if (eraOfFolder(d.path.split('/').last) == era) return d.path;
      }
    } catch (_) {}
    return '$parent/${era.name} Era';
  }

  static Future<List<OrganizeMove>> plan(List<Song> all, {void Function(String)? onStep}) async {
    await Collection.marks.load();
    // Which eras Bieberpedia puts each file in (sure matches and your picks).
    final erasOf = <String, Set<CollectionEra>>{};
    for (final era in collectionEras) {
      onStep?.call(era.name);
      final list = await Collection.cached(era) ?? (await Collection.fetch(era)).$1;
      if (list == null) continue;
      for (final f in Collection.match(list, all).values) {
        for (final s in f.sure) {
          (erasOf[s.filePath] ??= {}).add(era);
        }
      }
    }
    final moves = <OrganizeMove>[];
    final after = <String, OrganizeMove>{}; // song path → its move
    for (final s in all) {
      if (isLocked(s)) continue;
      final parts = s.filePath.split('/');
      if (parts.length < 3) continue;
      final here = eraOfFolder(parts[parts.length - 2]);
      if (here == null) continue; // only files already sorted by era
      final eras = erasOf[s.filePath];
      // No info, or more than one era: it stays as it is.
      if (eras == null || eras.length != 1) continue;
      final to = eras.single;
      if (to == here) {
        // Right folder, but the album tag names another era: only the tag.
        final tagEra = eraOfFolder(s.album);
        if (tagEra != null && tagEra != here) {
          moves.add(OrganizeMove(s, _dir(s.filePath), parts[parts.length - 2],
              'Bieberpedia: ${to.name} era · album says "${s.album}"'));
        }
        continue;
      }
      final folder = folderFor(parts.sublist(0, parts.length - 2).join('/'), to);
      // The album is the folder's own name, spelled as you wrote it.
      final m = OrganizeMove(s, folder, folder.split('/').last,
          'Bieberpedia: ${to.name} era · now in "${parts[parts.length - 2]}"');
      moves.add(m);
      after[s.filePath] = m;
    }
    // Instrumentals go to their song's folder (where it is going, if it moves).
    final byPath = {for (final s in all) s.filePath: s};
    final moving = {for (final m in moves) m.song.filePath};
    for (final e in Instrumentals.links(all).entries) {
      final song = byPath[e.key], ins = byPath[e.value];
      if (song == null || ins == null || isLocked(ins) || moving.contains(ins.filePath)) continue;
      if (!BieberpediaSource.isBieberSong(song)) continue;
      final folder = after[song.filePath]?.toFolder ?? _dir(song.filePath);
      if (_dir(ins.filePath) == folder) continue;
      final album = after[song.filePath]?.album ?? song.album;
      moves.add(OrganizeMove(ins, folder, album == ins.album ? null : album, 'Instrumental of ${song.title}',
          instrumental: true));
      moving.add(ins.filePath);
    }
    return moves;
  }
}

/// Lists what [EraOrganizer] would move; you untick or lock, then move.
class EraOrganizerScreen extends ConsumerStatefulWidget {
  const EraOrganizerScreen({super.key});
  @override
  ConsumerState<EraOrganizerScreen> createState() => _EraOrganizerScreenState();
}

class _EraOrganizerScreenState extends ConsumerState<EraOrganizerScreen> {
  List<OrganizeMove>? _moves;
  final _off = <String>{};
  String _step = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
    final m = await EraOrganizer.plan(all, onStep: (s) {
      if (mounted) setState(() => _step = s);
    });
    if (mounted) setState(() => _moves = m);
  }

  static String _short(String p) => p.replaceFirst(RegExp(r'^/storage/emulated/0/'), '');

  Future<void> _lock(OrganizeMove m) async {
    await EraOrganizer.setLocked(m.song, true);
    if (!mounted) return;
    setState(() => _moves!.remove(m));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('"${m.song.title}" is locked: it stays where it is'),
      action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            await EraOrganizer.setLocked(m.song, false);
            _load();
          }),
    ));
  }

  Future<void> _run() async {
    final todo = [for (final m in _moves!) if (!_off.contains(m.song.filePath)) m];
    if (todo.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Move ${todo.length} file${todo.length == 1 ? '' : 's'}?'),
        content: const Text('Each file goes to its era folder and gets the era as its album. '
            'The original info is kept, so you can restore it from the song menu.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Move')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (!await ensureMusicFileAccess()) return;
    TaskQueue.instance.run<OrganizeMove>(
      'Organizing by era',
      todo,
      (m) async {
        var s = m.song;
        // The tag first: if anything stops halfway, the file is still where it was.
        if (m.album != null && m.album != s.album) {
          await saveSongEdits(ref, s, s.copyWith(album: m.album));
          s = s.copyWith(album: m.album);
        }
        if (m.toFolder != s.filePath.substring(0, s.filePath.lastIndexOf('/'))) {
          await Directory(m.toFolder).create(recursive: true);
          await moveSongFile(ref, s, m.toFolder);
        }
      },
      summary: (task) => '${task.done - task.failed} file${task.done - task.failed == 1 ? '' : 's'} moved to their era',
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final moves = _moves;
    final on = moves == null ? 0 : moves.where((m) => !_off.contains(m.song.filePath)).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Organize by era')),
      bottomNavigationBar: moves == null || moves.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(onPressed: on == 0 ? null : _run, child: Text('Move ($on)')),
              ),
            ),
      body: moves == null
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(color: AppColors.accent),
                const SizedBox(height: 12),
                Text(_step.isEmpty ? 'Checking your files…' : 'Checking $_step…'),
              ]),
            )
          : moves.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Everything is where Bieberpedia places it.', textAlign: TextAlign.center),
                  ),
                )
              : ListView(children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                        'Files in an era folder that Bieberpedia puts in another era, and instrumentals away from their song. '
                        'Untick what should stay; 🔒 locks a file so it is never moved.',
                        style: TextStyle(color: Colors.white60, fontSize: 12)),
                  ),
                  for (final m in moves)
                    CheckboxListTile(
                      value: !_off.contains(m.song.filePath),
                      onChanged: (v) => setState(() => v == true ? _off.remove(m.song.filePath) : _off.add(m.song.filePath)),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                      title: Text(m.song.title),
                      subtitle: Text(
                          '${m.reason}\n${_short(m.song.filePath)}'
                          '${m.toFolder == m.song.filePath.substring(0, m.song.filePath.lastIndexOf('/')) ? '\nStays in this folder' : '\n→ ${_short(m.toFolder)}'}'
                          '${m.album == null ? '' : '\nAlbum: ${m.song.album} → ${m.album}'}',
                          style: const TextStyle(fontSize: 11)),
                      secondary: IconButton(
                        tooltip: 'Lock: never move this file',
                        icon: const Icon(Icons.lock_open_rounded),
                        onPressed: () => _lock(m),
                      ),
                    ),
                  const SizedBox(height: 16),
                ]),
    );
  }
}
