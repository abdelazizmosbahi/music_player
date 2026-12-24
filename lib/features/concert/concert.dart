import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/native_bridge.dart';
import '../../services/song_store.dart';
import '../era/era_mode.dart';
import '../transitions/pair_transitions.dart';
import '../versions/versions.dart';

/// Item 33: build your own concert. A show is a setlist of your files (with
/// the version you want of each), plus your own intro, interludes and
/// encore, played as one continuous show with a stage screen.
enum Part { song, intro, interlude, encore }

extension on Part {
  String get label => switch (this) {
        Part.song => 'Song',
        Part.intro => 'Intro',
        Part.interlude => 'Interlude',
        Part.encore => 'Encore',
      };
  IconData get icon => switch (this) {
        Part.song => Icons.music_note_rounded,
        Part.intro => Icons.flag_rounded,
        Part.interlude => Icons.more_horiz_rounded,
        Part.encore => Icons.replay_rounded,
      };
}

class ShowItem {
  String path;
  Part part;
  ShowItem(this.path, this.part);
  Map<String, dynamic> toJson() => {'p': path, 'k': part.name};
  static ShowItem fromJson(Map m) =>
      ShowItem(m['p'] as String, Part.values.firstWhere((p) => p.name == m['k'], orElse: () => Part.song));
}

class Show {
  final String id;
  String name;
  final List<ShowItem> items;
  Show(this.id, this.name, this.items);
  Map<String, dynamic> toJson() => {'name': name, 'items': [for (final i in items) i.toJson()]};
}

class Concerts {
  /// id → {name, items:[{p, k}]}. Backed up with the other stores.
  static final store = SongStore('concerts');

  static Future<List<Show>> all() async {
    await store.load();
    final out = <Show>[];
    for (final k in store.keys) {
      final m = store[k];
      if (m is! Map) continue;
      out.add(Show(k, m['name'] as String? ?? 'Show',
          [for (final i in (m['items'] as List? ?? const [])) ShowItem.fromJson(i as Map)]));
    }
    out.sort((a, b) => b.id.compareTo(a.id));
    return out;
  }

  static Future<void> save(Show s) => store.put(s.id, s.toJson());
  static Future<void> remove(Show s) => store.put(s.id, null);
}

/// Shows list.
class ConcertsScreen extends ConsumerStatefulWidget {
  const ConcertsScreen({super.key});
  @override
  ConsumerState<ConcertsScreen> createState() => _ConcertsScreenState();
}

class _ConcertsScreenState extends ConsumerState<ConcertsScreen> {
  late Future<List<Show>> _shows = Concerts.all();
  void _reload() => setState(() => _shows = Concerts.all());

  Future<void> _edit(Show s) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ShowEditor(show: s)));
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Your concerts')),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.accent,
        foregroundColor: Colors.black,
        icon: const Icon(Icons.add_rounded),
        label: const Text('New show'),
        onPressed: () => _edit(Show('s${DateTime.now().millisecondsSinceEpoch}', 'My show', [])),
      ),
      body: FutureBuilder<List<Show>>(
        future: _shows,
        builder: (_, snap) {
          final shows = snap.data;
          if (shows == null) return const Center(child: CircularProgressIndicator());
          if (shows.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text('Pick a setlist, the version of each song, an intro, interludes and an encore. '
                    'It plays as one show with a stage screen.',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)),
              ),
            );
          }
          return ListView(padding: const EdgeInsets.only(bottom: 90), children: [
            for (final s in shows)
              ListTile(
                leading: const Icon(Icons.stadium_rounded, color: AppColors.accent),
                title: Text(s.name),
                subtitle: Text('${s.items.length} on the setlist'),
                onTap: () => _edit(s),
                trailing: IconButton(
                  icon: const Icon(Icons.play_circle_fill_rounded, size: 34, color: AppColors.accent),
                  onPressed: () => playShow(context, ref, s),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

/// Starts the show: one queue in setlist order, missing files skipped.
Future<void> playShow(BuildContext context, WidgetRef ref, Show show) async {
  final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
  final byPath = {for (final s in all) s.filePath: s};
  final songs = <Song>[];
  final missing = <String>[];
  for (final i in show.items) {
    final s = byPath[i.path];
    s == null ? missing.add(i.path.split('/').last) : songs.add(s);
  }
  final messenger = ScaffoldMessenger.of(context);
  if (missing.isNotEmpty) {
    messenger.showSnackBar(SnackBar(
      duration: const Duration(seconds: 5),
      content: Text('Skipped ${missing.length} missing file${missing.length == 1 ? '' : 's'}: ${missing.join(', ')}'),
    ));
  }
  if (songs.isEmpty) return;
  await ref.read(audioServiceProvider).playSong(songs.first, fromList: songs);
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StageScreen(show: show)));
}

class ShowEditor extends ConsumerStatefulWidget {
  final Show show;
  const ShowEditor({super.key, required this.show});
  @override
  ConsumerState<ShowEditor> createState() => _ShowEditorState();
}

class _ShowEditorState extends ConsumerState<ShowEditor> {
  late final _name = TextEditingController(text: widget.show.name);
  List<ShowItem> get _items => widget.show.items;

  @override
  void initState() {
    super.initState();
    Versions.store.load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    widget.show.name = _name.text.trim().isEmpty ? 'My show' : _name.text.trim();
    await Concerts.save(widget.show);
  }

  Song? _song(String path, List<Song> all) => all.where((s) => s.filePath == path).firstOrNull;

  Future<void> _addSongs(List<Song> all) async {
    final picked = await showModalBottomSheet<List<Song>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (_) => _SongPicker(all: all),
    );
    if (picked == null || picked.isEmpty) return;
    setState(() => _items.addAll(picked.map((s) => ShowItem(s.filePath, Part.song))));
    await _save();
  }

  Future<void> _pickVersion(ShowItem item, Song song, List<Song> all) async {
    final options = [song, ...Versions.linked(song, all)];
    final chosen = await showModalBottomSheet<Song>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (ctx) => ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 16), children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Which version?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ),
        for (final o in options)
          ListTile(
            title: Text(o.title),
            subtitle: Text(Versions.label(o)),
            trailing: o.filePath == item.path ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
            onTap: () => Navigator.pop(ctx, o),
          ),
      ]),
    );
    if (chosen == null) return;
    setState(() => item.path = chosen.filePath);
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _name,
          onChanged: (_) => _save(),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          decoration: const InputDecoration(border: InputBorder.none, hintText: 'Show name'),
        ),
        actions: [
          IconButton(
            tooltip: 'Delete show',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () async {
              final nav = Navigator.of(context);
              await Concerts.remove(widget.show);
              nav.pop();
            },
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
          child: Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.playlist_add_rounded),
                label: const Text('Add songs'),
                onPressed: () => _addSongs(all),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Play show'),
                onPressed: _items.isEmpty
                    ? null
                    : () async {
                        await _save();
                        if (context.mounted) await playShow(context, ref, widget.show);
                      },
              ),
            ),
          ]),
        ),
      ),
      body: _items.isEmpty
          ? const Center(child: Text('Add songs to build the setlist', style: TextStyle(color: Colors.white60)))
          : ReorderableListView.builder(
              itemCount: _items.length,
              onReorder: (a, b) {
                setState(() {
                  final it = _items.removeAt(a);
                  _items.insert(b > a ? b - 1 : b, it);
                });
                _save();
              },
              itemBuilder: (_, i) {
                final it = _items[i];
                final s = _song(it.path, all);
                final next = i + 1 < _items.length ? _song(_items[i + 1].path, all) : null;
                final hasVersions = s != null && Versions.linked(s, all).isNotEmpty;
                return ListTile(
                  key: ObjectKey(it),
                  leading: Icon(it.part.icon, color: it.part == Part.song ? Colors.white70 : AppColors.accent),
                  title: Text(s?.title ?? it.path.split('/').last,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: s == null ? Colors.white38 : null)),
                  subtitle: Text(
                    s == null ? 'Missing file: will be skipped' : '${it.part.label} · ${Versions.label(s)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'version' && s != null) return _pickVersion(it, s, all);
                      if (v == 'trans' && s != null && next != null) return showPairTransitionSheetFor(context, s, next);
                      if (v == 'remove') {
                        setState(() => _items.removeAt(i));
                        return _save();
                      }
                      final p = Part.values.firstWhere((p) => p.name == v);
                      setState(() => it.part = p);
                      await _save();
                    },
                    itemBuilder: (_) => [
                      for (final p in Part.values)
                        CheckedPopupMenuItem(value: p.name, checked: it.part == p, child: Text(p.label)),
                      const PopupMenuDivider(),
                      if (hasVersions) const PopupMenuItem(value: 'version', child: Text('Pick version')),
                      if (s != null && next != null)
                        const PopupMenuItem(value: 'trans', child: Text('Transition into next')),
                      const PopupMenuItem(value: 'remove', child: Text('Remove')),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _SongPicker extends StatefulWidget {
  final List<Song> all;
  const _SongPicker({required this.all});
  @override
  State<_SongPicker> createState() => _SongPickerState();
}

class _SongPickerState extends State<_SongPicker> {
  String _q = '';
  final _picked = <Song>[];

  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final list = (q.isEmpty
            ? widget.all
            : widget.all.where((s) => '${s.title} ${s.artist} ${s.album}'.toLowerCase().contains(q)))
        .take(150)
        .toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.85,
      child: Column(children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 8 + MediaQuery.of(context).viewInsets.bottom * 0),
          child: TextField(
            autofocus: true,
            onChanged: (v) => setState(() => _q = v),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search your songs'),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: list.length,
            itemBuilder: (_, i) {
              final s = list[i];
              final on = _picked.contains(s);
              return CheckboxListTile(
                value: on,
                activeColor: AppColors.accent,
                title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${s.artist} · ${Versions.label(s)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                onChanged: (_) => setState(() => on ? _picked.remove(s) : _picked.add(s)),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _picked.isEmpty ? null : () => Navigator.pop(context, _picked),
                child: Text(_picked.isEmpty ? 'Pick songs' : 'Add ${_picked.length}'),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// The stage: follows each song's album era (item 19), shows where you are
/// in the show and what comes next.
class StageScreen extends ConsumerStatefulWidget {
  final Show show;
  const StageScreen({super.key, required this.show});
  @override
  ConsumerState<StageScreen> createState() => _StageScreenState();
}

class _StageScreenState extends ConsumerState<StageScreen> {
  @override
  void initState() {
    super.initState();
    NativeBridge.setKeepScreenOn(true);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    NativeBridge.setKeepScreenOn(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final song = ref.watch(currentSongProvider).valueOrNull;
    final playing = ref.watch(isPlayingProvider).valueOrNull ?? false;
    final audio = ref.watch(audioServiceProvider);
    final items = widget.show.items;
    final at = song == null ? -1 : items.indexWhere((i) => i.path == song.filePath);
    final part = at < 0 ? Part.song : items[at].part;
    final songsBefore = at < 0 ? 0 : items.take(at + 1).where((i) => i.part == Part.song).length;
    final songCount = items.where((i) => i.part == Part.song).length;
    final era = EraMode.of(song) ?? eraByKey('y10')!;
    final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    final nextItem = at >= 0 && at + 1 < items.length ? items[at + 1] : null;
    final nextSong = nextItem == null ? null : all.where((s) => s.filePath == nextItem.path).firstOrNull;
    final label = switch (part) {
      Part.song => 'SONG $songsBefore OF $songCount',
      Part.intro => 'INTRO',
      Part.interlude => 'INTERLUDE',
      Part.encore => 'ENCORE',
    };
    return Scaffold(
      body: EraBackground(
        song: song,
        era: era,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
            child: Column(children: [
              Row(children: [
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                  onPressed: () => Navigator.pop(context),
                ),
                Expanded(
                  child: Text(widget.show.name.toUpperCase(),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white60, letterSpacing: 3, fontSize: 13)),
                ),
                const SizedBox(width: 48),
              ]),
              const Spacer(),
              Text(label, style: TextStyle(color: era.accent, letterSpacing: 4, fontWeight: FontWeight.w700)),
              const SizedBox(height: 18),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 600),
                child: Text(
                  era.text(song?.title ?? ''),
                  key: ValueKey(song?.filePath),
                  textAlign: TextAlign.center,
                  style: era.style(const TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: Colors.white, height: 1.1)),
                ),
              ),
              const SizedBox(height: 10),
              Text(song?.artist ?? '', style: const TextStyle(color: Colors.white70, fontSize: 18)),
              const Spacer(),
              if (nextSong != null)
                Text('Next: ${nextItem!.part == Part.song ? '' : '${nextItem.part.label} · '}${nextSong.title}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54))
              else if (at >= 0)
                const Text('Last one of the show', style: TextStyle(color: Colors.white54)),
              const SizedBox(height: 18),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                IconButton(
                    iconSize: 40,
                    icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
                    onPressed: audio.skipToPrevious),
                IconButton(
                  iconSize: 72,
                  icon: Icon(playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded,
                      color: Colors.white),
                  onPressed: () => playing ? audio.pause() : audio.play(),
                ),
                IconButton(
                    iconSize: 40,
                    icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
                    onPressed: audio.skipToNext),
              ]),
              const SizedBox(height: 10),
              // Setlist progress.
              Row(children: [
                for (var i = 0; i < items.length; i++)
                  Expanded(
                    child: Container(
                      height: 4,
                      margin: const EdgeInsets.symmetric(horizontal: 1.5),
                      decoration: BoxDecoration(
                        color: i < at
                            ? Colors.white70
                            : i == at
                                ? era.accent
                                : Colors.white12,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
