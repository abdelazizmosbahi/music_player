import 'dart:io';
import 'package:flutter/foundation.dart';

/// Short in-memory log of what playback was doing (position, buffering,
/// preload, auto-sync, effect changes), to find out why a song sometimes
/// jumps back a fraction of a second. Backward moves the user didn't cause
/// are flagged. "Mark glitch" (debug builds) saves the last lines.
class PlaybackLog {
  PlaybackLog._();
  static final List<String> _lines = [];
  static DateTime _userSeekAt = DateTime(0);

  static void add(String msg) {
    final t = DateTime.now().toIso8601String().substring(11, 23);
    _lines.add('$t $msg');
    if (_lines.length > 200) _lines.removeAt(0);
    if (msg.startsWith('JUMP') || msg.startsWith('instrumental')) debugPrint('[Playback] $msg');
  }

  /// Seeks made by the user (or a song change) aren't glitches.
  static void userSeek() => _userSeekAt = DateTime.now();
  static bool get recentUserSeek => DateTime.now().difference(_userSeekAt) < const Duration(milliseconds: 1500);

  /// Saves song, time and the last 30 lines to Documents/LocalWave/debug.
  static Future<String?> markGlitch(String song, Duration at) async {
    try {
      final f = File('/storage/emulated/0/Documents/LocalWave Player/debug/glitches.txt');
      await f.parent.create(recursive: true);
      final last = _lines.length > 30 ? _lines.sublist(_lines.length - 30) : _lines;
      await f.writeAsString(
        '=== ${DateTime.now()} · $song @ ${at.inMilliseconds / 1000}s\n${last.join('\n')}\n\n',
        mode: FileMode.append,
      );
      return f.path;
    } catch (_) {
      return null;
    }
  }
}
