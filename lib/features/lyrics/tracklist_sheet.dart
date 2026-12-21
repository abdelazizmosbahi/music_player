import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/duration_formatter.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import '../../services/lyrics_service.dart';
import '../../services/tracklist_service.dart';
import '../now_playing/tracklist_bar.dart';

/// Lyrics menu > "Treat as tracklist": on / off (overrides the automatic guess).
Future<void> setTreatAsTracklist(BuildContext context, Song song, LyricsData data, bool on) async {
  final r = await LyricsService.instance.save(song, data.withMeta('tracklist', on ? '1' : '0'), requestPermission: false);
  TracklistService.instance.reloadNow();
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(on ? 'Treated as a tracklist: skip goes entry by entry' : 'Treated as normal lyrics'
          '${r.error == null ? '' : ' (saved in the app only)'}'),
    ));
  }
}

Duration? _parseTime(String s) {
  final p = s.trim().split(':');
  if (p.length < 2 || p.length > 3) return null;
  final sec = double.tryParse(p.last);
  final nums = [for (final x in p.take(p.length - 1)) int.tryParse(x)];
  if (sec == null || nums.contains(null)) return null;
  final mins = p.length == 3 ? nums[0]! * 60 + nums[1]! : nums[0]!;
  return Duration(milliseconds: (mins * 60000 + sec * 1000).round());
}

String _fmtTime(Duration d) {
  final cs = (d.inMilliseconds % 1000) ~/ 10;
  return '${DurationFormatter.format(d)}.${cs.toString().padLeft(2, '0')}';
}

/// Tracklist sheet: tap to jump, loop one entry, edit names and times.
Future<void> showTracklistSheet(BuildContext context, Song song) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (c, scroll) => _TracklistSheet(song: song, scroll: scroll),
      ),
    );

class _TracklistSheet extends StatelessWidget {
  final Song song;
  final ScrollController scroll;
  const _TracklistSheet({required this.song, required this.scroll});

  Future<void> _edit(BuildContext context, TrackEntry e) async {
    final name = TextEditingController(text: e.raw);
    final time = TextEditingController(text: _fmtTime(e.start));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Edit entry'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Name (with / feat. for artists)')),
          TextField(
            controller: time,
            keyboardType: TextInputType.datetime,
            decoration: const InputDecoration(labelText: 'Start (mm:ss.xx or h:mm:ss)'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;
    final start = _parseTime(time.text);
    if (start == null || name.text.trim().isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("That time doesn't look right")));
      }
      return;
    }
    final data = TracklistService.instance.lyrics;
    await LyricsService.instance.save(song, editEntry(data, e.start, e.raw, start: start, text: name.text.trim()),
        requestPermission: false);
    TracklistService.instance.reloadNow();
  }

  @override
  Widget build(BuildContext context) {
    final svc = TracklistService.instance;
    return ValueListenableBuilder<Tracklist?>(
      valueListenable: svc.active,
      builder: (context, t, _) {
        if (t == null) return const Center(child: Text('No tracklist'));
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Row(children: [
              const Icon(Icons.queue_music_rounded),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Tracklist · ${t.length} songs',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
          Expanded(
            child: ValueListenableBuilder<int>(
              valueListenable: svc.entry,
              builder: (context, cur, _) => ValueListenableBuilder<int>(
                valueListenable: svc.loop,
                builder: (context, loop, _) => ListView.builder(
                  controller: scroll,
                  itemCount: t.length,
                  itemBuilder: (context, i) {
                    final e = t.entries[i];
                    return ListTile(
                      selected: i == cur,
                      selectedTileColor: entryColor(i).withValues(alpha: 0.12),
                      leading: CircleAvatar(
                        radius: 14,
                        backgroundColor: entryColor(i).withValues(alpha: i == cur ? 1 : 0.4),
                        child: Text('${i + 1}', style: const TextStyle(fontSize: 11, color: Colors.black)),
                      ),
                      title: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                          '${DurationFormatter.format(e.start)} · ${DurationFormatter.format(t.lengthOf(i))}'
                          '${e.artists.isEmpty ? '' : ' · ${e.artists.join(', ')}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      onTap: () => svc.jumpTo(i),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          tooltip: 'Loop this one',
                          onPressed: () {
                            svc.toggleLoop(i);
                            if (svc.loop.value == i && cur != i) svc.jumpTo(i);
                          },
                          icon: Icon(Icons.repeat_one_rounded,
                              color: loop == i ? AppColors.accent : AppColors.textTertiary),
                        ),
                        IconButton(
                          tooltip: 'Edit',
                          onPressed: () => _edit(context, e),
                          icon: const Icon(Icons.edit_rounded, size: 20, color: AppColors.textTertiary),
                        ),
                      ]),
                    );
                  },
                ),
              ),
            ),
          ),
        ]);
      },
    );
  }
}
