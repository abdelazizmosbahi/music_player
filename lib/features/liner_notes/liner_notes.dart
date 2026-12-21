import '../bp_versions/bp_versions.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/lyrics_service.dart';
import '../../services/song_store.dart';
import '../../services/web_lyrics_sources.dart';

/// Item 21: small Bieberpedia fact cards at the line they are about. A fact
/// gets a time only when it quotes a timed lyric line; any other fact waits
/// until you pin it by hand. Times are never guessed.
class LinerFact {
  final String id, text, context, section;
  const LinerFact(this.id, this.text, this.context, this.section);
  Map<String, dynamic> toJson() => {'i': id, 't': text, 'c': context, 's': section};
  static LinerFact fromJson(Map m) =>
      LinerFact(m['i'] as String, m['t'] as String, m['c'] as String, m['s'] as String);
}

class TimedFact {
  final LinerFact fact;
  final int ms;
  final bool pinned;
  const TimedFact(this.fact, this.ms, this.pinned);
}

class LinerNotes {
  /// path → {"pins": {factId: ms}, "hidden": [factId]}. Backed up.
  static final store = SongStore('liner_notes');
  static const _sections = ['background', 'composition', 'recording', 'meaning', 'trivia'];

  static String norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r"[’']"), '').replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  static String _id(String text) {
    final n = norm(text);
    var h = 0;
    for (final c in n.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return '${h.toRadixString(36)}${n.length}';
  }

  /// Facts of one chunk of a page (a version tab, or the page outside tabs).
  static List<LinerFact> factsOf(String chunk) {
    final secs = BieberpediaSource.sectionsOf(chunk);
    final out = <LinerFact>[];
    for (final name in _sections) {
      final raw = secs.entries.where((e) => e.key.startsWith(name)).map((e) => e.value).join('\n');
      if (raw.trim().isEmpty) continue;
      final label = name[0].toUpperCase() + name.substring(1);
      if (name == 'trivia') {
        for (final l in raw.split('\n')) {
          if (!l.trimLeft().startsWith('*')) continue;
          final t = BieberpediaSource.plainText(l.replaceFirst(RegExp(r'^\s*\*+'), '')).replaceAll('\n', ' ').trim();
          if (t.length >= 25) out.add(LinerFact(_id(t), t, t, label));
        }
        continue;
      }
      final text = BieberpediaSource.plainText(raw);
      for (final para in text.split(RegExp(r'\n\s*\n'))) {
        final p = para.replaceAll('\n', ' ').trim();
        if (p.length < 40 || p.startsWith('*') || p.startsWith('|')) continue;
        for (final s in p.split(RegExp(r'(?<=[.!?]["”]?)\s+(?=["“A-Z])'))) {
          final t = s.trim();
          if (t.length >= 40) out.add(LinerFact(_id(t), t, p, label));
        }
      }
    }
    return out;
  }

  /// Wikitext → {"page": [...], "v": {versionName: [...]}}. Public for tests.
  static Map<String, dynamic> build(String wikitext) {
    final v = <String, List<LinerFact>>{};
    var outside = wikitext;
    final tab = RegExp(r'<tabber>([\s\S]*?)</tabber>').firstMatch(wikitext);
    if (tab != null) {
      for (final part in tab[1]!.split(RegExp(r'^\|-\|', multiLine: true))) {
        final head = RegExp(r'^\s*([^\n=]{1,60})=\s*\n').firstMatch(part);
        if (head == null) continue;
        v[head[1]!.trim()] = factsOf(part.substring(head.end));
      }
      outside = wikitext.substring(0, tab.start) + wikitext.substring(tab.end);
    }
    return {
      'page': [for (final f in factsOf(outside)) f.toJson()],
      'v': {for (final e in v.entries) e.key: [for (final f in e.value) f.toJson()]},
    };
  }

  static final Map<String, Map<String, dynamic>> _mem = {};

  static Future<Map<String, dynamic>?> _page(String page) async {
    if (_mem[page] != null) return _mem[page];
    final dir = await getApplicationDocumentsDirectory();
    final f = File('${dir.path}/bp_facts/${page.replaceAll(RegExp(r'[^\w]+'), '_')}.json');
    try {
      if (await f.exists()) return _mem[page] = (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>();
    } catch (_) {}
    final w = await BieberpediaSource.instance.wikitext(page);
    if (w == null) return null;
    final m = build(w);
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(m));
    } catch (_) {}
    return _mem[page] = m;
  }

  /// Facts for this file: the chosen version's own, then the page's.
  static Future<List<LinerFact>> factsFor(Song s) async {
    if (!BieberpediaSource.isBieberSong(s)) return const [];
    final info = await BieberpediaSource.instance.infoFor(s);
    if (info == null) return const [];
    final m = await _page(info.pageTitle);
    if (m == null) return const [];
    final mine = info.chosen == null ? const <dynamic>[] : ((m['v'] as Map?)?[info.chosen] as List? ?? const []);
    return [
      for (final j in mine) LinerFact.fromJson(j as Map),
      for (final j in (m['page'] as List? ?? const [])) LinerFact.fromJson(j as Map),
    ];
  }

  static Map<String, int> pins(Song s) =>
      ((store[s.filePath] as Map?)?['pins'] as Map? ?? const {}).map((k, v) => MapEntry(k as String, (v as num).toInt()));
  static Set<String> hidden(Song s) =>
      (((store[s.filePath] as Map?)?['hidden'] as List?) ?? const []).cast<String>().toSet();

  static Future<void> _save(Song s, Map<String, int> pins, Set<String> hidden) => store.put(
      s.filePath, pins.isEmpty && hidden.isEmpty ? null : {'pins': pins, 'hidden': hidden.toList()});

  static Future<void> pin(Song s, String id, int? ms) {
    final p = Map.of(pins(s));
    ms == null ? p.remove(id) : p[id] = ms;
    return _save(s, p, hidden(s));
  }

  static Future<void> setHidden(Song s, String id, bool hide) {
    final h = hidden(s);
    hide ? h.add(id) : h.remove(id);
    return _save(s, pins(s), h);
  }

  /// Line time for a fact that contains a timed lyric line word for word.
  static int? quotedAt(LinerFact f, List<(int, String)> lines) {
    final fact = ' ${norm(f.text)} ';
    for (final (ms, line) in lines) {
      if (line.split(' ').length < 4 || line.length < 15) continue;
      if (fact.contains(' $line ')) return ms;
    }
    return null;
  }

  static Future<List<TimedFact>> timeline(Song s) async {
    await store.load();
    final facts = await factsFor(s);
    if (facts.isEmpty) return const [];
    final lyr = await LyricsService.savedOnly(s);
    final lines = lyr == null || !lyr.synced
        ? const <(int, String)>[]
        : [for (final l in lyr.lines) (l.timestamp.inMilliseconds, norm(l.text))];
    final p = pins(s), h = hidden(s);
    final out = <TimedFact>[];
    for (final f in facts) {
      if (h.contains(f.id)) continue;
      final pinned = p[f.id];
      final at = pinned ?? quotedAt(f, lines);
      if (at != null) out.add(TimedFact(f, at, pinned != null));
    }
    out.sort((a, b) => a.ms.compareTo(b.ms));
    return out;
  }
}

String _t(int ms) => '${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}';

/// The card over the cover, shown for 8 s from its time.
class LinerNoteCard extends ConsumerStatefulWidget {
  final Song song;
  const LinerNoteCard({super.key, required this.song});
  @override
  ConsumerState<LinerNoteCard> createState() => _LinerNoteCardState();
}

class _LinerNoteCardState extends ConsumerState<LinerNoteCard> {
  List<TimedFact> _list = const [];
  final _dismissed = <String>{};

  @override
  void initState() {
    super.initState();
    LinerNotes.store.changes.addListener(_reload);
    BieberpediaSource.choices.changes.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(LinerNoteCard old) {
    super.didUpdateWidget(old);
    if (old.song.id != widget.song.id) {
      _dismissed.clear();
      _list = const [];
      _reload();
    }
  }

  @override
  void dispose() {
    LinerNotes.store.changes.removeListener(_reload);
    BieberpediaSource.choices.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final song = widget.song;
    final l = await LinerNotes.timeline(song);
    if (mounted && song.id == widget.song.id) setState(() => _list = l);
  }

  void _more(TimedFact t) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Liner note · ${t.fact.section}', style: const TextStyle(color: AppColors.accent, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(t.pinned ? 'Pinned by you at ${_t(t.ms)}' : 'About the line at ${_t(t.ms)}',
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
            const SizedBox(height: 12),
            Text(t.fact.context, style: const TextStyle(height: 1.4)),
            const SizedBox(height: 6),
            const Text('From Bieberpedia', style: TextStyle(color: Colors.white38, fontSize: 12)),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () {
                  LinerNotes.setHidden(widget.song, t.fact.id, true);
                  Navigator.pop(ctx);
                },
                child: const Text('Never show this one'),
              ),
            ),
          ]),
        ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_list.isEmpty) return const SizedBox.shrink();
    final pos = ref.watch(playerPositionProvider).valueOrNull?.inMilliseconds ?? 0;
    final now = _list.where((t) => pos >= t.ms && pos < t.ms + 8000 && !_dismissed.contains(t.fact.id)).lastOrNull;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      child: now == null
          ? const SizedBox.shrink()
          : Dismissible(
              key: ValueKey(now.fact.id),
              // Up, so it never fights the cover's left/right swipe to skip.
              direction: DismissDirection.up,
              onDismissed: (_) => setState(() => _dismissed.add(now.fact.id)),
              child: GestureDetector(
                onTap: () => _more(now),
                child: Container(
                  margin: const EdgeInsets.all(10),
                  padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                  decoration: BoxDecoration(
                    color: const Color(0xF2161616),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.sticky_note_2_outlined, size: 16, color: AppColors.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(now.fact.text,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, height: 1.3, color: Colors.white)),
                    ),
                  ]),
                ),
              ),
            ),
    );
  }
}

/// Player menu > Liner notes: every fact, where it shows, pin / hide.
Future<void> showLinerNotesSheet(BuildContext context, WidgetRef ref, Song song) async {
  await LinerNotes.store.load();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (_) => _LinerSheet(song: song),
  );
}

class _LinerSheet extends ConsumerStatefulWidget {
  final Song song;
  const _LinerSheet({required this.song});
  @override
  ConsumerState<_LinerSheet> createState() => _LinerSheetState();
}

class _LinerSheetState extends ConsumerState<_LinerSheet> {
  List<LinerFact>? _facts;
  Map<String, int> _quoted = const {};
  int _unchosen = 0; // versions on the page when none is chosen yet

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final f = await LinerNotes.factsFor(widget.song);
    final info = await BieberpediaSource.instance.infoFor(widget.song);
    final unchosen = info != null && info.multi && info.chosen == null ? info.versions.length : 0;
    final lyr = await LyricsService.savedOnly(widget.song);
    final lines = lyr == null || !lyr.synced
        ? const <(int, String)>[]
        : [for (final l in lyr.lines) (l.timestamp.inMilliseconds, LinerNotes.norm(l.text))];
    final q = <String, int>{};
    for (final x in f) {
      final at = LinerNotes.quotedAt(x, lines);
      if (at != null) q[x.id] = at;
    }
    if (mounted) setState(() {
      _facts = f;
      _quoted = q;
      _unchosen = unchosen;
    });
  }

  @override
  Widget build(BuildContext context) {
    final facts = _facts;
    final pins = LinerNotes.pins(widget.song);
    final hidden = LinerNotes.hidden(widget.song);
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.75,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 18, 20, 2),
          child: Text('Liner notes', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Facts show at the line they quote. Others wait until you pin them where they belong.',
              style: TextStyle(color: Colors.white60, fontSize: 13)),
        ),
        if (_unchosen > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
            child: Row(children: [
              Expanded(
                child: Text('$_unchosen versions on Bieberpedia. Choose yours to see its own notes.',
                    style: const TextStyle(color: Colors.white70, fontSize: 13)),
              ),
              TextButton(
                onPressed: () async {
                  await showBpVersionPicker(context, widget.song);
                  if (mounted) {
                    setState(() => _facts = null);
                    _load();
                  }
                },
                child: const Text('Choose'),
              ),
            ]),
          ),
        Expanded(
          child: facts == null
              ? const Center(child: CircularProgressIndicator())
              : facts.isEmpty
                  ? const Center(
                      child: Text('No Bieberpedia facts for this song', style: TextStyle(color: Colors.white60)))
                  : ListView(children: [
                      for (final f in facts)
                        Builder(builder: (_) {
                          final pin = pins[f.id];
                          final q = _quoted[f.id];
                          final off = hidden.contains(f.id);
                          final where = off
                              ? 'Hidden'
                              : pin != null
                                  ? 'Pinned at ${_t(pin)}'
                                  : q != null
                                      ? 'At its line, ${_t(q)}'
                                      : 'Not placed';
                          return ListTile(
                            title: Text(f.text,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 14, color: off ? Colors.white38 : null)),
                            subtitle: Text('${f.section} · $where'),
                            trailing: PopupMenuButton<String>(
                              onSelected: (v) async {
                                final s = widget.song;
                                if (v.startsWith('pin:')) {
                                  await LinerNotes.pin(s, f.id, int.parse(v.substring(4)));
                                } else if (v == 'unpin') {
                                  await LinerNotes.pin(s, f.id, null);
                                } else {
                                  await LinerNotes.setHidden(s, f.id, !off);
                                }
                                if (mounted) setState(() {});
                              },
                              itemBuilder: (_) {
                                final now = ref.read(audioServiceProvider).position.inMilliseconds;
                                return [
                                PopupMenuItem(value: 'pin:$now', child: Text('Pin at ${_t(now)} (now)')),
                                if (pin != null) const PopupMenuItem(value: 'unpin', child: Text('Unpin')),
                                PopupMenuItem(value: 'hide', child: Text(off ? 'Show again' : 'Hide')),
                              ];
                              },
                            ),
                          );
                        }),
                    ]),
        ),
      ]),
    );
  }
}
