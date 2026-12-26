import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/song_store.dart';

/// A song and its instrumental rarely start at the same instant (other
/// silence before the first beat, another master). Playing both "at the
/// same position" then sounds like an echo when you switch. This finds,
/// once per pair, how far one is from the other by lining up their beats.
class AltAlign {
  static final _store = SongStore('alt_offsets', mirror: SongStore.inBiebs('instrumental_offsets.json'));
  static const _rate = 4000; // Hz, mono: enough for drums and attacks
  static const _frame = 8; // samples → 2 ms steps
  static const _maxLagMs = 3000;
  static final _running = <String, Future<int?>>{};

  static String _key(String a, String b) => '$a|$b';

  /// Milliseconds [b] is ahead of [a]: the moment at [a]'s t is at
  /// b's t + offset. Null while unknown (being measured, or no clear match).
  static int? known(String a, String b) {
    final v = _store[_key(a, b)];
    if (v is int) return v;
    final r = _store[_key(b, a)];
    return r is int ? -r : null;
  }

  static Future<int?> measure(String a, String b) async {
    await _store.load();
    final k = known(a, b);
    if (k != null) return k;
    return _running[_key(a, b)] ??= () async {
      try {
        final ea = await _envelope(a), eb = await _envelope(b);
        if (ea == null || eb == null) return null;
        final off = await compute(_bestLag, [ea, eb]);
        debugPrint("[AltAlign] ${b.split("/").last} vs ${a.split("/").last}: ${off ?? "unclear"} ms");
        if (off != null) await _store.put(_key(a, b), off);
        return off;
      } finally {
        _running.remove(_key(a, b));
      }
    }();
  }

  /// Onset strength every 2 ms over the first minute.
  static Future<Float32List?> _envelope(String path) async {
    final dir = await getTemporaryDirectory();
    final out = File('${dir.path}/align_${path.hashCode}.raw');
    try {
      final s = await FFmpegKit.executeWithArguments([
        '-hide_banner', '-nostats', '-y', '-t', '60', '-i', path,
        '-vn', '-ac', '1', '-ar', '$_rate', '-f', 's16le', out.path,
      ]);
      if (!ReturnCode.isSuccess(await s.getReturnCode()) || !out.existsSync()) return null;
      final bytes = await out.readAsBytes();
      final pcm = bytes.buffer.asInt16List(0, bytes.length ~/ 2);
      final n = pcm.length ~/ _frame;
      final env = Float32List(n);
      var prev = 0.0;
      for (var i = 0; i < n; i++) {
        var e = 0.0;
        for (var j = 0; j < _frame; j++) {
          final x = pcm[i * _frame + j].toDouble();
          e += x * x;
        }
        final l = math.log(1 + e / _frame);
        env[i] = math.max(0, l - prev); // rises only: attacks
        prev = l;
      }
      return env;
    } catch (_) {
      return null;
    } finally {
      try {
        if (out.existsSync()) out.deleteSync();
      } catch (_) {}
    }
  }

  /// The lag (ms) with the strongest match, if it stands out clearly.
  static int? _bestLag(List<Float32List> e) {
    final a = e[0], b = e[1];
    final max = _maxLagMs ~/ 2; // frames of 2 ms
    final n = math.min(a.length, b.length) - max;
    if (n < 2000) return null; // under ~4 s to compare
    double score(int lag) {
      var s = 0.0;
      for (var i = max; i < n; i++) {
        s += a[i] * b[i + lag];
      }
      return s;
    }

    var best = 0, bestS = -1.0, sum = 0.0;
    for (var lag = -max; lag <= max; lag++) {
      final s = score(lag);
      sum += s;
      if (s > bestS) {
        bestS = s;
        best = lag;
      }
    }
    final mean = sum / (2 * max + 1);
    if (mean <= 0 || bestS < mean * 1.5) return null; // no clear match: keep them as they are
    return best * 2;
  }
}
