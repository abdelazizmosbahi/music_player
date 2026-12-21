import 'task_queue.dart';
import 'dart:async';
import 'dart:math';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/datasources/database_helper.dart';
import '../data/models/song.dart';
import 'native_bridge.dart';
import 'playback_log.dart';

enum LevelMode {
  off('Off', 'Songs play as they are'),
  songs('Match songs', 'Every song about as loud as the others'),
  album('Match per album', 'Albums keep their own quiet and loud songs');

  final String label;
  final String description;
  const LevelMode(this.label, this.description);
}

/// Same volume for every song: each song's loudness is measured once with
/// FFmpeg (EBU R128) and stored; playback then turns loud songs down and
/// quiet ones up (limited by their peaks so nothing distorts). The audio
/// files are never changed.
class LoudnessService {
  LoudnessService._();
  static final instance = LoudnessService._();

  static const _kMode = 'level_mode';
  static const _kTarget = 'level_target';

  LevelMode mode = LevelMode.songs;

  /// -14 LUFS (streaming level) or -18 (easier for quiet songs to reach).
  double target = -14;

  final Map<String, (double lufs, double peak)> _known = {};
  final Map<String, String> _albumOf = {}; // song id → album (lower case)

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    mode = LevelMode.values.asNameMap()[p.getString(_kMode)] ?? LevelMode.songs;
    target = p.getDouble(_kTarget) ?? -14;
    try {
      final db = await DatabaseHelper.instance.database;
      for (final r in await db.query('songs', columns: ['id', 'lufs', 'truePeak'], where: 'lufs IS NOT NULL')) {
        _known[r['id'] as String] = ((r['lufs'] as num).toDouble(), (r['truePeak'] as num? ?? 0).toDouble());
      }
    } catch (_) {}
  }

  Future<void> setMode(LevelMode m, {double? newTarget}) async {
    mode = m;
    if (newTarget != null) target = newTarget;
    final p = await SharedPreferences.getInstance();
    await p.setString(_kMode, m.name);
    await p.setDouble(_kTarget, target);
  }

  int get measured => _known.length;

  /// Gain in dB for [song] ([album]: the songs of its album, for album mode).
  /// Positive = boost (limited so the peak stays under -1 dBTP), negative =
  /// turn down. 0 when off or not measured yet.
  double gainDb(Song song) {
    if (mode == LevelMode.off) return 0;
    final m = _known[song.id];
    if (m == null) return 0;
    var lufs = m.$1;
    if (mode == LevelMode.album) {
      // One gain for the whole album: its average loudness.
      final key = song.album.trim().toLowerCase();
      final vals = [
        for (final e in _albumOf.entries)
          if (e.value == key && _known[e.key] != null) _known[e.key]!.$1,
      ];
      if (vals.isNotEmpty) lufs = vals.reduce((a, b) => a + b) / vals.length;
    }
    var g = target - lufs;
    if (g > 0) g = min(g, max(0, -1 - m.$2)); // keep the peak under -1 dBTP
    return g.clamp(-20.0, 12.0);
  }

  /// Volume factor (0–1) for turning down; boosts go through the enhancer.
  static double volumeFor(double db) => db < 0 ? pow(10, db / 20).toDouble() : 1.0;

  // ─── Measuring ───────────────────────────────────────────────
  final List<Song> _todo = [];
  bool _scanning = false;
  bool Function()? isPlaying;

  /// Measures songs not measured yet, newest first, one at a time. While
  /// music plays it only runs when the phone is charging (FFmpeg is heavy).
  void scan(List<Song> library) {
    for (final s in library) {
      _albumOf[s.id] = s.album.trim().toLowerCase();
    }
    final ids = {for (final s in _todo) s.id};
    final missing = library.where((s) => !_known.containsKey(s.id) && !ids.contains(s.id)).toList()
      ..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
    _todo.addAll(missing);
    if (!_scanning) unawaited(_loop());
  }

  Future<void> _loop() async {
    _scanning = true;
    try {
      while (_todo.isNotEmpty) {
        // Waits while music plays (unless charging) or a bar task runs.
        if (TaskQueue.instance.busy || (isPlaying?.call() ?? false) && !await NativeBridge.isCharging()) {
          await Future<void>.delayed(const Duration(seconds: 20)); // wait for a pause
          continue;
        }
        final s = _todo.removeAt(0);
        final r = await measure(s.filePath);
        if (r != null) await _store(s.id, r.$1, r.$2);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    } finally {
      _scanning = false;
    }
  }

  Future<void> _store(String id, double lufs, double peak) async {
    _known[id] = (lufs, peak);
    try {
      final db = await DatabaseHelper.instance.database;
      await db.update('songs', {'lufs': lufs, 'truePeak': peak}, where: 'id = ?', whereArgs: [id]);
    } catch (_) {}
  }

  /// Integrated loudness (LUFS) and true peak (dBTP) of a file.
  static Future<(double, double)?> measure(String path) async {
    try {
      final session = await FFmpegKit.executeWithArguments(
          ['-hide_banner', '-nostats', '-i', path, '-filter_complex', 'ebur128=peak=true:framelog=verbose', '-f', 'null', '-']);
      final out = await session.getAllLogsAsString() ?? '';
      final summary = out.substring(max(0, out.lastIndexOf('Summary:')));
      final i = RegExp(r'I:\s+(-?[\d.]+)\s+LUFS').firstMatch(summary);
      final p = RegExp(r'Peak:\s+(-?[\d.]+|-inf)\s+dBFS').firstMatch(summary);
      if (i == null) return null;
      final lufs = double.parse(i[1]!);
      final peak = p == null || p[1] == '-inf' ? -20.0 : double.parse(p[1]!);
      if (lufs < -70) return null; // silence
      PlaybackLog.add('loudness ${lufs.toStringAsFixed(1)} LUFS, peak ${peak.toStringAsFixed(1)} · ${path.split('/').last}');
      return (lufs, peak);
    } catch (_) {
      return null;
    }
  }
}
