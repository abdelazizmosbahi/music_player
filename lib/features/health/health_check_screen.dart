import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/health_check.dart';
import '../../services/song_file_actions.dart';
import '../../services/task_queue.dart';

/// Results of the last check (kept while the app runs, even if you leave).
class HealthResults extends ChangeNotifier {
  static final instance = HealthResults();
  final List<Finding> findings = [];
  bool running = false;
  DateTime? checkedAt;

  void add(Iterable<Finding> f) {
    findings.addAll(f);
    notifyListeners();
  }

  void remove(Song s) {
    findings.removeWhere((f) => f.song.id == s.id);
    notifyListeners();
  }
}

/// Settings > Library > "Check my music files": finds duplicates, low
/// quality, clipping, long silences and cut-off endings. Only shows them;
/// removing a file is always your choice (and asks first).
class HealthCheckScreen extends ConsumerStatefulWidget {
  const HealthCheckScreen({super.key});

  @override
  ConsumerState<HealthCheckScreen> createState() => _HealthCheckScreenState();
}

class _HealthCheckScreenState extends ConsumerState<HealthCheckScreen> {
  bool _sound = false;
  final _r = HealthResults.instance;

  Future<void> _start() async {
    final songs = await ref.read(allSongsProvider.future);
    _r
      ..findings.clear()
      ..running = true
      ..checkedAt = DateTime.now();
    setState(() {});
    final q = TaskQueue.instance;
    // 1. Quality from size ÷ length (instant).
    _r.add(songs.map(HealthCheck.bitrate).whereType<Finding>());
    // 2. Duplicates: a quick sound fingerprint of each song, then songs of
    //    the same length (±0.5 s) are compared by sound, not by name.
    final pairs = HealthCheck.pairs(songs);
    final need = {for (final p in pairs) ...[p.$1, p.$2]}.toList();
    final env = <String, Float64List?>{};
    q.run('Looking for duplicates', need, (Song s) async => env[s.id] = await HealthCheck.envelope(s),
        summary: (t) => 'Duplicate check done', onEnd: (t) {
      if (t.cancelled) {
        _r.running = false;
        _r.add(const []);
        return;
      }
      // Union of matching pairs → groups.
      final groupOf = <String, int>{};
      final members = <int, List<Song>>{};
      var next = 0;
      for (final (a, b) in pairs) {
        final ea = env[a.id], eb = env[b.id];
        if (ea == null || eb == null || HealthCheck.similarity(ea, eb) < 0.97) continue;
        final g = groupOf[a.id] ?? groupOf[b.id] ?? ++next;
        for (final s in [a, b]) {
          if (groupOf[s.id] == null) {
            groupOf[s.id] = g;
            (members[g] ??= []).add(s);
          }
        }
      }
      _r.add([
        for (final e in members.entries)
          for (final s in e.value) Finding(s, Problem.duplicate, s.filePath.split('/').last, group: e.key),
      ]);
      if (!_sound) _r.running = false;
      _r.add(const []);
    });
    // 3. Optional: listen to each song (slow).
    if (_sound) {
      q.run('Checking the sound', songs, (Song s) async => _r.add(await HealthCheck.sound(s)),
          summary: (t) => 'File check done', onEnd: (_) {
        _r.running = false;
        _r.add(const []);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Check my music files')),
      body: ListenableBuilder(
        listenable: _r,
        builder: (context, _) {
          final by = <Problem, List<Finding>>{};
          for (final f in _r.findings) {
            (by[f.problem] ??= []).add(f);
          }
          return ListView(children: [
            const TaskProgressBar(),
            SwitchListTile(
              value: _sound,
              onChanged: _r.running ? null : (v) => setState(() => _sound = v),
              title: const Text('Also listen for sound problems'),
              subtitle: const Text('Clipping, long silences, cut-off endings. Slow: a few seconds per song'),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                onPressed: _r.running ? null : _start,
                icon: const Icon(Icons.health_and_safety_rounded),
                label: Text(_r.running ? 'Checking…' : 'Start check'),
              ),
            ),
            if (_r.checkedAt != null && !_r.running && _r.findings.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No problems found.', textAlign: TextAlign.center),
              ),
            for (final p in Problem.values)
              if (by[p] != null)
                ExpansionTile(
                  title: Text('${p.label} (${p == Problem.duplicate ? '${by[p]!.map((f) => f.group).toSet().length} groups' : by[p]!.length})'),
                  subtitle: Text(p.description, style: AppTextStyles.bodySmallSecondary),
                  children: [
                    for (final f in by[p]!..sort((a, b) => a.group.compareTo(b.group)))
                      ListTile(
                        dense: true,
                        leading: p == Problem.duplicate
                            ? CircleAvatar(radius: 12, child: Text('${f.group}', style: const TextStyle(fontSize: 11)))
                            : null,
                        title: Text(f.song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${f.song.artist} · ${f.detail}',
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppColors.textTertiary)),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            tooltip: 'Listen',
                            icon: const Icon(Icons.play_arrow_rounded),
                            onPressed: () => ref.read(audioServiceProvider).playSong(f.song),
                          ),
                          IconButton(
                            tooltip: 'Delete…',
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () async {
                              if (await confirmAndDeleteSongs(context, ref, [f.song]) > 0) _r.remove(f.song);
                            },
                          ),
                        ]),
                      ),
                  ],
                ),
          ]);
        },
      ),
    );
  }
}
