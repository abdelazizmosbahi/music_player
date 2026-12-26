import 'tracker_links.dart';
import '../../shared_widgets/song_file_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/web_lyrics_sources.dart';
import '../../shared_widgets/mini_player.dart';
import '../now_playing/now_playing_screen.dart';
import 'collection.dart';
import 'tracker.dart';

enum _Show { all, leakedHave, leakedMissing, unleaked }

/// The whole tracker, era by era, with what you have: files that are the
/// song (by original name, or title, version and length) and your own
/// ticks, kept in BIEBS/collections.json.
class TrackerScreen extends ConsumerStatefulWidget {
  const TrackerScreen({super.key});
  @override
  ConsumerState<TrackerScreen> createState() => _TrackerScreenState();
}

class _TrackerScreenState extends ConsumerState<TrackerScreen> {
  List<TrackerSong>? _songs;
  _Show _show = _Show.all;
  bool _searching = false;
  final _q = TextEditingController();

  // Tracker song id → files: sure ones, and maybes.
  Map<String, List<Song>> _sure = {}, _maybe = {};
  List<Song>? _matchedFor;

  static Map<String, dynamic> get _marks =>
      Map<String, dynamic>.from(Collection.marks['tracker_marks'] as Map? ?? const {});

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await Collection.marks.load();
    await Tracker.source.load();
    final s = await Tracker.load();
    if (mounted) setState(() => _songs = s);
  }

  void _match(List<Song> all) {
    if (identical(all, _matchedFor)) return;
    _matchedFor = all;
    final sure = <String, List<Song>>{}, maybe = <String, List<Song>>{};
    for (final s in all) {
      if (!BieberpediaSource.isBieberSong(s)) continue;
      final r = Tracker.forFile(s);
      if (r == null) continue;
      (r.sure ? sure : maybe).putIfAbsent(r.song.id, () => []).add(s);
    }
    _sure = sure;
    _maybe = maybe;
  }

  /// true = have, false = don't, null = not known.
  bool? _have(TrackerSong t) {
    final m = _marks[t.id];
    if (m == 1 || (m is Map && m.isNotEmpty)) return true;
    if (m == 0) return false;
    return _sure.containsKey(t.id) ? true : null;
  }

  /// The files that are this song: the ones you picked, else the ones found.
  List<Song> _files(TrackerSong t) {
    final m = _marks[t.id];
    if (m is Map) {
      final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
      return [for (final s in all) if (m.containsKey(s.filePath)) s];
    }
    return _sure[t.id] ?? const [];
  }

  /// [v]: 1 have, 0 don't, a map of file paths (picked by you), null automatic.
  Future<void> _mark(TrackerSong t, Object? v) async {
    await Collection.marks.load();
    final m = _marks;
    v == null ? m.remove(t.id) : m[t.id] = v;
    await Collection.marks.put('tracker_marks', m.isEmpty ? null : m);
    if (mounted) {
      refreshTrackerLinks(ref); // the verified badges and missing lists
      setState(() {});
    }
  }

  void _play(Song s, List<Song> queue) {
    ref.read(audioServiceProvider).playSong(s, fromList: queue);
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const NowPlayingScreen()));
  }

  /// Pick the file(s) that are this song (when the one found is wrong).
  Future<void> _locate(TrackerSong t) async {
    final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
    final picked = await Navigator.of(context).push<Set<String>>(MaterialPageRoute(
      builder: (_) => LocateSongScreen(
        entry: CollectionEntry(t.cleanTitle, t.era, version: t.version, notes: t.notes, status: t.isLeaked ? 'leaked' : 'unleaked'),
        songs: all,
        initial: {for (final s in _files(t)) s.filePath},
        suggested: [..._files(t), ...?_maybe[t.id]],
        versions: [t],
        onPlay: (ctx, s) => _play(s, [s]),
      ),
    ));
    if (picked == null) return;
    await _mark(t, picked.isEmpty ? 0 : {for (final p in picked) p: 1});
  }

  Future<void> _details(TrackerSong t) async {
    final mine = _files(t);
    final files = [...mine, ...?_maybe[t.id]?.where((s) => !mine.contains(s))];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TrackerVersions(versions: [t], title: t.section ?? 'Tracker'),
              const SizedBox(height: 12),
              Text(
                  _marks[t.id] is Map
                      ? 'You have it: the file${mine.length == 1 ? '' : 's'} you picked'
                      : _marks[t.id] == 1
                      ? 'Marked by you: you have it'
                      : _marks[t.id] == 0
                          ? 'Marked by you: you don\'t have it'
                          : _sure.containsKey(t.id)
                              ? 'Found in your library'
                              : _maybe.containsKey(t.id)
                                  ? 'Maybe one of these'
                                  : 'Not found in your library',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              for (final s in files)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: const Icon(Icons.play_circle_fill_rounded, color: AppColors.accent),
                  trailing: IconButton(
                    tooltip: 'Open file location',
                    icon: const Icon(Icons.folder_open_rounded, size: 20),
                    onPressed: () => openSongFolder(ctx, s.filePath),
                  ),
                  title: Text(s.title),
                  subtitle: Text(
                      '${s.filePath.replaceFirst(RegExp(r'^/storage/emulated/0/'), '')}\n'
                      '${s.duration.inMinutes}:${(s.duration.inSeconds % 60).toString().padLeft(2, '0')}'
                      '${mine.contains(s) ? '' : ' · maybe'}',
                      style: const TextStyle(fontSize: 11)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _play(s, files);
                  },
                ),
              const SizedBox(height: 10),
              Wrap(spacing: 10, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _locate(t);
                  },
                  icon: const Icon(Icons.my_location_rounded, size: 18),
                  label: Text(mine.isEmpty ? 'Locate file' : 'Change file'),
                ),
                if (_marks[t.id] != 1 && mine.isEmpty)
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _mark(t, 1);
                    },
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('I have it'),
                  ),
                if (_marks[t.id] != 0)
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _mark(t, 0);
                    },
                    icon: const Icon(Icons.remove_done_rounded, size: 18),
                    label: const Text('I don\'t have it yet'),
                  ),
                if (_marks.containsKey(t.id))
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _mark(t, null);
                    },
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    label: const Text('Back to automatic'),
                  ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  /// Change where the tracker comes from.
  Future<void> _editSource() async {
    final url = TextEditingController(text: Tracker.source['url'] as String? ?? '');
    var busy = false;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Tracker link'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                Tracker.source['url'] == null
                    ? 'Using the tracker built into the app (${Tracker.all.length} songs).'
                    : 'Using your link (${Tracker.source['count']} songs, fetched ${(Tracker.source['fetched'] as String? ?? '').split('T').first}).',
                style: const TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 8),
            const Text('If the tracker moves, paste its new Google Sheets link (the "Unreleased songs" tab, shared with anyone who has the link). '
                'Only titles, versions, lengths, dates and notes are read.',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
            const SizedBox(height: 10),
            TextField(
              controller: url,
              decoration: const InputDecoration(hintText: 'https://docs.google.com/spreadsheets/d/…', isDense: true),
              maxLines: 2,
              minLines: 1,
              onChanged: (_) => set(() {}),
            ),
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ],
            if (busy) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(color: AppColors.accent)),
          ]),
          actions: [
            if (Tracker.source['url'] != null)
              TextButton(
                onPressed: busy
                    ? null
                    : () async {
                        await Tracker.useBuiltIn();
                        if (d.mounted) Navigator.pop(d);
                      },
                child: const Text('Use built-in'),
              ),
            TextButton(onPressed: busy ? null : () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(
              onPressed: busy || url.text.trim().isEmpty
                  ? null
                  : () async {
                      set(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        final n = await Tracker.fetchFrom(url.text.trim());
                        if (!d.mounted) return;
                        Navigator.pop(d);
                        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Tracker updated: $n songs')));
                      } catch (e) {
                        set(() {
                          busy = false;
                          error = '$e';
                        });
                      }
                    },
              child: const Text('Fetch'),
            ),
          ],
        ),
      ),
    );
    url.dispose();
    _matchedFor = null;
    await _load();
  }

  // Every row is the same height, so the era rail can jump exactly.
  static const _row = 64.0;
  final _scroll = ScrollController();
  String? _railEra;

  Widget _list(Map<String, List<TrackerSong>> eras) {
    final items = <Object>[]; // era name (header) or song
    final at = <String, int>{};
    for (final e in eras.entries) {
      at[e.key] = items.length;
      items.add(e.key);
      items.addAll(e.value);
    }
    void jump(String era) {
      final i = at[era];
      if (i == null || !_scroll.hasClients) return;
      _scroll.jumpTo((i * _row).clamp(0, _scroll.position.maxScrollExtent));
      if (_railEra != era) setState(() => _railEra = era);
    }

    return Stack(children: [
      ListView.builder(
        controller: _scroll,
        itemExtent: _row,
        padding: const EdgeInsets.only(right: 40, bottom: 24),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final it = items[i];
          if (it is String) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 26, 16, 0),
              child: Text('${it.toUpperCase()} · ${eras[it]!.length}',
                  style: const TextStyle(color: AppColors.accent, letterSpacing: 1.2, fontSize: 12, fontWeight: FontWeight.w700)),
            );
          }
          return _tile(it as TrackerSong);
        },
      ),
      if (eras.length > 1)
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: 40,
          child: LayoutBuilder(builder: (_, box) {
            final names = eras.keys.toList();
            String pick(double y) => names[(y / box.maxHeight * names.length).floor().clamp(0, names.length - 1)];
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => jump(pick(d.localPosition.dy)),
              onVerticalDragUpdate: (d) => jump(pick(d.localPosition.dy)),
              onVerticalDragEnd: (_) => setState(() => _railEra = null),
              onTapUp: (_) => Future.delayed(const Duration(milliseconds: 600), () {
                if (mounted) setState(() => _railEra = null);
              }),
              child: Column(children: [
                for (final n in names)
                  Expanded(
                    child: Center(
                      child: Text(_short(n),
                          style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: _railEra == n ? AppColors.accent : Colors.white54)),
                    ),
                  ),
              ]),
            );
          }),
        ),
      // The era you are on, big, while you slide.
      if (_railEra != null)
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(14)),
            child: Text(_railEra!, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          ),
        ),
    ]);
  }

  /// "1 file · Leak updated/Justice Era": where your copy is.
  static String _where(List<Song> files) {
    if (files.isEmpty) return '';
    final p = files.first.filePath.split('/');
    final folder = p.length > 1 ? p[p.length - 2] : p.first;
    return files.length == 1 ? 'in $folder' : '${files.length} files · $folder';
  }

  /// "Before My World" → "BMW", "Post-Justice" → "PJ", "Swag" → "SWA".
  static String _short(String era) {
    final words = era.replaceAll('-', ' ').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    // A word in capitals is the name ("Rumoured EDM Album" → EDM).
    // All in capitals: the whole name ("JB X CS" → JBXCS).
    if (words.length > 1 && words.every((w) => w == w.toUpperCase())) return words.join().substring(0, words.join().length.clamp(0, 5));
    final caps = words.where((w) => w.length > 1 && w == w.toUpperCase() && RegExp(r'[A-Z]').hasMatch(w));
    if (caps.isNotEmpty && words.length > 1 && caps.length < words.length) return caps.first;
    if (words.length == 1) return words.single.substring(0, words.single.length.clamp(0, 3)).toUpperCase();
    return words.map((w) => RegExp(r'^\d').hasMatch(w) ? w : w[0]).join().toUpperCase();
  }

  Widget _tile(TrackerSong t) {
    final h = _have(t);
    final maybe = h == null && _maybe.containsKey(t.id);
    return ListTile(
      dense: true,
      leading: Icon(
          h == true
              ? Icons.check_circle_rounded
              : h == false
                  ? Icons.remove_circle_outline_rounded
                  : maybe
                      ? Icons.help_outline_rounded
                      : Icons.radio_button_unchecked_rounded,
          color: h == true ? AppColors.accent : Colors.white38),
      title: Text('${t.star ? '★ ' : ''}${t.title}', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
          [
            if (t.length != null) t.length!,
            t.isLeaked ? 'leaked ${t.leaked}' : 'not leaked',
            if (_marks[t.id] is Map) _where(_files(t))
            else if (_marks[t.id] == 1) 'marked by you'
            else if (_marks[t.id] == 0) 'marked: don\'t have'
            else if (_sure[t.id] != null) _where(_sure[t.id]!)
            else if (maybe) 'maybe: ${_maybe[t.id]!.first.title}',
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
      onTap: () => _details(t),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    final songs = _songs;
    if (songs != null) _match(all);
    final words = _q.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final eras = <String, List<TrackerSong>>{};
    var have = 0, leaked = 0, leakedHave = 0;
    for (final t in songs ?? const <TrackerSong>[]) {
      final h = _have(t) == true;
      if (h) have++;
      if (t.isLeaked) {
        leaked++;
        if (h) leakedHave++;
      }
      if (_show == _Show.leakedHave && !(t.isLeaked && h)) continue;
      if (_show == _Show.leakedMissing && (h || !t.isLeaked)) continue;
      if (_show == _Show.unleaked && t.isLeaked) continue;
      if (words.isNotEmpty && !words.every('${t.title} ${t.aka.join(' ')} ${t.og ?? ''}'.toLowerCase().contains)) continue;
      (eras[t.era] ??= []).add(t);
    }
    final total = songs?.length ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _q,
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Search the tracker', border: InputBorder.none),
                onChanged: (_) => setState(() {}),
              )
            : const Text('Tracker'),
        actions: [
          IconButton(
            tooltip: 'Search',
            icon: Icon(_searching ? Icons.search_off_rounded : Icons.search_rounded),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _q.clear();
            }),
          ),
          IconButton(tooltip: 'Tracker link', icon: const Icon(Icons.edit_rounded), onPressed: _editSource),
        ],
      ),
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
      body: songs == null
          ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('You have $have of $total · ${total == 0 ? 0 : (have * 100 / total).round()}%',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                    // Leaks are what you can get: tap for the ones you're missing.
                    InkWell(
                      onTap: () => setState(() => _show = _show == _Show.leakedMissing ? _Show.all : _Show.leakedMissing),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(children: [
                          Flexible(
                            child: Text('Leaked: you have $leakedHave of $leaked · ${leaked == 0 ? 0 : (leakedHave * 100 / leaked).round()}%',
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: AppColors.accent)),
                          ),
                          const SizedBox(width: 6),
                          Text(_show == _Show.leakedMissing ? 'show all' : '${leaked - leakedHave} missing ›',
                              style: const TextStyle(color: Colors.white60, fontSize: 12)),
                        ]),
                      ),
                    ),
                    Text(Tracker.source['url'] == null ? 'Built-in tracker' : 'From your link · ${(Tracker.source['fetched'] as String? ?? '').split('T').first}',
                        style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    const SizedBox(height: 6),
                    Wrap(children: [
                      for (final s in _Show.values)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(switch (s) {
                              _Show.all => 'All · $total',
                              _Show.leakedHave => 'Leaked, have · $leakedHave',
                              _Show.leakedMissing => 'Leaked, missing · ${leaked - leakedHave}',
                              _Show.unleaked => 'Not leaked yet · ${total - leaked}',
                            }),
                            selected: _show == s,
                            onSelected: (_) => setState(() => _show = s),
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                    ]),
                  ]),
              ),
              Expanded(child: _list(eras)),
            ]),
    );
  }
}
