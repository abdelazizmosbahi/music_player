import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/song_store.dart';
import '../../services/web_lyrics_sources.dart';
import '../era/era_mode.dart';

/// Item 30: per era, which songs and versions you have and which are
/// missing. Built from Bieberpedia album pages and the unreleased list,
/// cached offline. A checklist only: names, status and notes, no links.
class CollectionEra {
  final String key, name, look;
  final List<String> albums;
  final List<String> unreleased; // era names on "List of unreleased songs"
  const CollectionEra(this.key, this.name, this.look, this.albums, this.unreleased);
}

const collectionEras = [
  CollectionEra('prefame', 'Pre-fame', 'y00', [], ['Pre-fame']),
  CollectionEra('myworld', 'My World', 'myworld', ['My World', 'My World 2.0'], ['My Worlds']),
  CollectionEra('mistletoe', 'Under the Mistletoe', 'holiday', ['Under the Mistletoe'], ['Under the Mistletoe']),
  CollectionEra('believe', 'Believe', 'believe', ['Believe', 'Believe Acoustic'], ['Believe']),
  CollectionEra('journals', 'Journals', 'journals', ['Journals'], ['Journals']),
  CollectionEra('bizzle', 'Bizzle', 'journals', [], ['Bizzle']),
  CollectionEra('jbxcs', 'JBxCS', 'y10', [], ['JBxCS']),
  CollectionEra('purpose', 'Purpose', 'purpose', ['Purpose'], ['Purpose']),
  CollectionEra('changes', 'Changes', 'changes', ['Changes'], ['Changes']),
  CollectionEra('justice', 'Justice', 'justice', ['Justice'], ['Justice']),
  CollectionEra('postjustice', 'Post-Justice', 'y20', [], ['Post-Justice']),
  CollectionEra('swag', 'SWAG', 'swag', ['SWAG', 'SWAG II'], ['SWAG']),
];

class CollectionEntry {
  final String title, group;
  final String? version, feat, notes, status; // status: leaked / unleaked (unreleased only)
  const CollectionEntry(this.title, this.group, {this.version, this.feat, this.notes, this.status});
  String get id => '$group|$title|${version ?? ''}';
  bool get unreleased => status != null;
  Map<String, dynamic> toJson() =>
      {'t': title, 'g': group, 'v': version, 'f': feat, 'n': notes, 's': status};
  static CollectionEntry fromJson(Map m) => CollectionEntry(m['t'] as String, m['g'] as String,
      version: m['v'] as String?, feat: m['f'] as String?, notes: m['n'] as String?, status: m['s'] as String?);
}

class CollectionParser {
  static final _link = RegExp(r'\[\[([^\]|]+)(?:\|([^\]]+))?\]\]');

  static String _clean(String s) => s
      .replaceAll(RegExp(r'<ref[^>]*/>|<ref[\s\S]*?</ref>'), '')
      .replaceAllMapped(_link, (m) => m[2] ?? m[1]!)
      .replaceAll(RegExp(r'\{\{[^{}]*\}\}'), '')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll(RegExp(r"'{2,}"), '')
      .replaceAll(RegExp(r'https?://\S+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String? _feat(String line) {
    final m = RegExp(r'\{\{(?:ft|w)\|([^}]+)\}\}').firstMatch(line);
    return m?[1]!.split('|').where((s) => !s.contains('=')).join(', ');
  }

  /// The "Track list" section of an album page → entries per group
  /// ("Purpose", "Purpose · Deluxe songs", ...). Skips videos, DVDs and
  /// "early / possible" tracklists.
  static List<CollectionEntry> album(String page, String w) {
    final head = RegExp(r'^==\s*Track ?list\s*==\s*$', multiLine: true, caseSensitive: false).firstMatch(w);
    if (head == null) return const [];
    final rest = w.substring(head.end);
    final next = RegExp(r'^==[^=]', multiLine: true).firstMatch(rest);
    final section = next == null ? rest : rest.substring(0, next.start);
    final out = <CollectionEntry>[];
    final seen = <String>{};
    var group = page;
    var skip = false;
    for (final raw in section.split('\n')) {
      final line = raw.trim();
      final sub = RegExp(r'^={3,}\s*(.*?)\s*={3,}$').firstMatch(line);
      if (sub != null) {
        final name = _clean(sub[1]!).replaceAll(RegExp(r':$'), '');
        skip = RegExp(r'early|possible|dvd|video|alternat', caseSensitive: false).hasMatch(name);
        group = '$page · $name';
        continue;
      }
      if (skip) continue;
      if (!(line.startsWith('#') || RegExp(r'^\|#\d+\s*=').hasMatch(line))) continue;
      if (RegExp(r'music video|lyric video|visualizer', caseSensitive: false).hasMatch(line)) continue;
      final m = _link.firstMatch(line);
      if (m == null) continue;
      var title = (m[2] ?? m[1]!).replaceAll('"', '').trim();
      // `[[X (Remix)|X" (Remix)]]` style labels: use the page name.
      if (m[2] != null && m[2]!.contains('"')) title = m[1]!.trim();
      title = title.replaceAll(RegExp(r'\s*\((song|album)\)$'), '');
      if (!seen.add(title.toLowerCase())) continue;
      out.add(CollectionEntry(title, group, feat: _feat(line)));
    }
    return out;
  }

  /// "List of unreleased songs" → era name → rows.
  static Map<String, List<CollectionEntry>> unreleased(String w) {
    final markers = RegExp(r'Category:([^|\]]+?) era').allMatches(w).toList();
    String eraAt(int pos) {
      String e = '';
      for (final m in markers) {
        if (m.start > pos) break;
        e = m[1]!;
      }
      return e;
    }

    final out = <String, List<CollectionEntry>>{};
    final lines = w.split('\n');
    var offset = 0;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final at = offset;
      offset += line.length + 1;
      if (!line.startsWith("|'''[[")) continue;
      final m = _link.firstMatch(line);
      if (m == null) continue;
      final title = (m[2] ?? m[1]!).trim();
      final v = RegExp(r'\[(V\d+)\]').firstMatch(line)?[1];
      String? notes, status;
      for (var j = i + 1; j < lines.length && j < i + 12; j++) {
        final l = lines[j];
        if (l.startsWith('|-') || l.startsWith('|}')) break;
        final st = RegExp(r'\|\s*(UNLEAKED|LEAKED)\s*$').firstMatch(l);
        if (st != null) {
          status = st[1]!.toLowerCase();
        } else if (notes == null && l.startsWith('|')) {
          notes = _clean(l.substring(1));
        } else if (notes != null && !l.startsWith('|') && !l.startsWith('!')) {
          notes = '$notes ${_clean(l)}'.trim();
        }
      }
      final era = eraAt(at);
      (out[era] ??= []).add(CollectionEntry(title, 'Unreleased',
          version: v, feat: _feat(line), notes: notes, status: status ?? 'unleaked'));
    }
    return out;
  }

  /// Title key that keeps "(Remix)" / "(Acoustic)" apart but drops "feat." parts.
  static String key(String t) => t
      .toLowerCase()
      .replaceAll(RegExp(r'[\(\[]\s*(feat|ft|with)\b[^\)\]]*[\)\]]'), '')
      .replaceAll(RegExp(r'\s(feat|ft)\.?\s.*$'), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '');
}

class Collection {
  /// entry id → 'have' (ticked by you) or 'hide'. Backed up.
  static final marks = SongStore('collection');
  static Map<String, List<CollectionEntry>>? _unreleased;

  static Future<File> _file(String name) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/bp_collection/$name.json');
  }

  static Future<List<CollectionEntry>?> cached(CollectionEra era) async {
    try {
      final f = await _file(era.key);
      if (!await f.exists()) return null;
      return [for (final m in jsonDecode(await f.readAsString()) as List) CollectionEntry.fromJson(m as Map)];
    } catch (_) {
      return null;
    }
  }

  /// Fresh from Bieberpedia; falls back to the cache when offline.
  static Future<(List<CollectionEntry>?, bool fresh)> fetch(CollectionEra era) async {
    final bp = BieberpediaSource.instance;
    final out = <CollectionEntry>[];
    var ok = true;
    for (final a in era.albums) {
      final w = await bp.wikitext(a);
      if (w == null) {
        ok = false;
        break;
      }
      out.addAll(CollectionParser.album(a, w));
    }
    if (ok && era.unreleased.isNotEmpty) {
      if (_unreleased == null) {
        final w = await bp.wikitext('List of unreleased songs');
        if (w != null) _unreleased = CollectionParser.unreleased(w);
      }
      if (_unreleased == null) {
        ok = false;
      } else {
        for (final e in era.unreleased) {
          out.addAll(_unreleased![e] ?? const []);
        }
      }
    }
    if (!ok) return (await cached(era), false);
    try {
      final f = await _file(era.key);
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode([for (final e in out) e.toJson()]));
    } catch (_) {}
    return (out, true);
  }

  /// Your files per entry title key.
  static Map<String, List<Song>> index(List<Song> all) {
    final m = <String, List<Song>>{};
    for (final s in all) {
      if (!BieberpediaSource.isBieberSong(s)) continue;
      (m[CollectionParser.key(BieberpediaSource.cleanTitle(s))] ??= []).add(s);
    }
    return m;
  }
}

class CollectionScreen extends ConsumerStatefulWidget {
  const CollectionScreen({super.key});
  @override
  ConsumerState<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends ConsumerState<CollectionScreen> {
  final _counts = <String, (int, int)>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await Collection.marks.load();
    final all = ref.read(allSongsProvider).valueOrNull ?? const <Song>[];
    final idx = Collection.index(all);
    for (final era in collectionEras) {
      final list = await Collection.cached(era);
      if (list == null || !mounted) continue;
      final shown = list.where((e) => Collection.marks[e.id] != 'hide').toList();
      final have = shown.where((e) => idx.containsKey(CollectionParser.key(e.title)) || Collection.marks[e.id] == 'have');
      setState(() => _counts[era.key] = (have.length, shown.length));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Collection')),
      body: ListView(children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Text('Songs and versions per era from Bieberpedia, checked against your files. A checklist only.',
              style: TextStyle(color: Colors.white60)),
        ),
        for (final era in collectionEras)
          ListTile(
            leading: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: eraByKey(era.look)?.colors ?? const [Colors.grey, Colors.black],
                ),
              ),
            ),
            title: Text(era.name),
            subtitle: Text(_counts[era.key] == null
                ? 'Tap to load'
                : 'You have ${_counts[era.key]!.$1} of ${_counts[era.key]!.$2}'),
            trailing: _counts[era.key] == null
                ? null
                : SizedBox(
                    width: 44,
                    child: LinearProgressIndicator(
                      value: _counts[era.key]!.$2 == 0 ? 0 : _counts[era.key]!.$1 / _counts[era.key]!.$2,
                      color: AppColors.accent,
                      backgroundColor: Colors.white12,
                    ),
                  ),
            onTap: () async {
              await Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => EraCollectionScreen(era: era)));
              _load();
            },
          ),
      ]),
    );
  }
}

enum _Filter { all, missing, have }

class EraCollectionScreen extends ConsumerStatefulWidget {
  final CollectionEra era;
  const EraCollectionScreen({super.key, required this.era});
  @override
  ConsumerState<EraCollectionScreen> createState() => _EraCollectionScreenState();
}

class _EraCollectionScreenState extends ConsumerState<EraCollectionScreen> {
  List<CollectionEntry>? _list;
  bool _loading = true, _offline = false, _showHidden = false;
  _Filter _filter = _Filter.all;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    await Collection.marks.load();
    final c = await Collection.cached(widget.era);
    if (!mounted) return;
    setState(() => _list = c);
    await _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final (list, fresh) = await Collection.fetch(widget.era);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _list = list ?? _list;
      _offline = !fresh;
    });
  }

  Future<void> _details(CollectionEntry e, List<Song> files) async {
    final mark = Collection.marks[e.id];
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${e.title}${e.version == null ? '' : ' · ${e.version}'}',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text([e.group, if (e.feat != null) 'with ${e.feat}', if (e.status != null) _status(e.status!)].join(' · '),
                style: const TextStyle(color: Colors.white60)),
            if (e.notes != null && e.notes!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(e.notes!, style: const TextStyle(color: Colors.white70, height: 1.35)),
            ],
            const SizedBox(height: 14),
            Text(files.isEmpty ? 'No file with this name in your library' : 'Your files',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            for (final f in files.take(5))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('• ${f.title}  (${f.album})',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60)),
              ),
            const SizedBox(height: 14),
            Wrap(spacing: 10, children: [
              if (files.isEmpty)
                FilledButton.tonal(
                  onPressed: () {
                    Collection.marks.put(e.id, mark == 'have' ? null : 'have');
                    Navigator.pop(ctx);
                  },
                  child: Text(mark == 'have' ? 'Unmark' : 'I have it'),
                ),
              OutlinedButton(
                onPressed: () {
                  Collection.marks.put(e.id, mark == 'hide' ? null : 'hide');
                  Navigator.pop(ctx);
                },
                child: Text(mark == 'hide' ? 'Show again' : 'Hide from list'),
              ),
            ]),
          ]),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  static String _status(String s) => s == 'leaked' ? 'Leaked' : 'Not leaked';

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    final idx = Collection.index(all);
    final list = _list ?? const <CollectionEntry>[];
    final groups = <String, List<CollectionEntry>>{};
    var have = 0, total = 0;
    for (final e in list) {
      final mark = Collection.marks[e.id];
      if (mark == 'hide' && !_showHidden) continue;
      final owned = idx.containsKey(CollectionParser.key(e.title)) || mark == 'have';
      if (mark != 'hide') {
        total++;
        if (owned) have++;
      }
      if (_filter == _Filter.missing && owned) continue;
      if (_filter == _Filter.have && !owned) continue;
      (groups[e.group] ??= []).add(e);
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.era.name),
        actions: [
          IconButton(
            tooltip: _showHidden ? 'Hide hidden entries' : 'Show hidden entries',
            icon: Icon(_showHidden ? Icons.visibility_rounded : Icons.visibility_off_rounded),
            onPressed: () => setState(() => _showHidden = !_showHidden),
          ),
          IconButton(tooltip: 'Refresh from Bieberpedia', icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
        ],
      ),
      body: Column(children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2, color: AppColors.accent),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Row(children: [
            Expanded(
              child: Text('You have $have of $total',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            for (final f in _Filter.values)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: ChoiceChip(
                  label: Text(switch (f) { _Filter.all => 'All', _Filter.missing => 'Missing', _Filter.have => 'Have' }),
                  selected: _filter == f,
                  onSelected: (_) => setState(() => _filter = f),
                  visualDensity: VisualDensity.compact,
                  showCheckmark: false,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                ),
              ),
          ]),
        ),
        if (_offline && !_loading)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(list.isEmpty ? 'Offline and nothing saved yet. Connect once to build this list.' : 'Offline: showing the saved list',
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ),
        Expanded(
          child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            for (final g in groups.entries) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
                child: Text(g.key.toUpperCase(),
                    style: const TextStyle(color: AppColors.accent, letterSpacing: 1.5, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
              for (final e in g.value)
                Builder(builder: (_) {
                  final files = idx[CollectionParser.key(e.title)] ?? const <Song>[];
                  final mark = Collection.marks[e.id];
                  final owned = files.isNotEmpty || mark == 'have';
                  return ListTile(
                    dense: true,
                    leading: Icon(owned ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        color: owned ? AppColors.accent : Colors.white38),
                    title: Text('${e.title}${e.version == null ? '' : '  ${e.version}'}',
                        style: TextStyle(color: mark == 'hide' ? Colors.white38 : null)),
                    subtitle: Text(
                      [
                        if (e.feat != null) 'with ${e.feat}',
                        if (e.status != null) _status(e.status!),
                        if (files.isNotEmpty) '${files.length} file${files.length == 1 ? '' : 's'}',
                        if (mark == 'have' && files.isEmpty) 'Marked by you',
                        if (mark == 'hide') 'Hidden',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => _details(e, files),
                  );
                }),
            ],
          ]),
        ),
      ]),
    );
  }
}
