import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:path_provider/path_provider.dart';
import '../data/models/song.dart';

enum Problem {
  duplicate('Duplicates', 'The same recording more than once (compared by sound, not name)'),
  lowBitrate('Low quality', 'Lossy files under 128 kbps'),
  clipping('Distorted (clipping)', 'The sound hits the maximum many times'),
  silence('Long silence', 'More than 10 seconds of silence inside the song'),
  cutOff('Cut-off ending', 'The song stops suddenly instead of fading or ending');

  final String label;
  final String description;
  const Problem(this.label, this.description);
}

class Finding {
  final Song song;
  final Problem problem;
  final String detail;

  /// Duplicates: songs with the same sound share a group number.
  final int group;
  Finding(this.song, this.problem, this.detail, {this.group = 0});
}

/// Checks music files for problems. Only reports: it never changes or
/// deletes anything by itself.
class HealthCheck {
  static const _lossy = {'mp3', 'm4a', 'aac', 'ogg', 'opus', 'wma', 'amr'};

  /// Cheap checks, no decoding: bitrate from size ÷ length.
  static Finding? bitrate(Song s) {
    final ext = s.filePath.split('.').last.toLowerCase();
    if (!_lossy.contains(ext) || s.duration.inSeconds < 20) return null;
    try {
      final kbps = File(s.filePath).lengthSync() * 8 / s.duration.inMilliseconds;
      if (kbps < 120) return Finding(s, Problem.lowBitrate, '${kbps.round()} kbps');
    } catch (_) {}
    return null;
  }

  /// Pairs that could be the same recording: same length within 0.5 s.
  /// Different versions (Live, Remix… in the version field) are never paired.
  static List<(Song, Song)> pairs(List<Song> songs) {
    final sorted = [...songs.where((s) => s.duration.inSeconds >= 45)]
      ..sort((a, b) => a.duration.compareTo(b.duration));
    final out = <(Song, Song)>[];
    for (var i = 0; i < sorted.length; i++) {
      for (var j = i + 1; j < sorted.length; j++) {
        if ((sorted[j].duration - sorted[i].duration).inMilliseconds > 500) break;
        if (sorted[i].version.trim().toLowerCase() != sorted[j].version.trim().toLowerCase()) continue;
        out.add((sorted[i], sorted[j]));
      }
    }
    return out;
  }

  /// Loudness envelope of 10 s from 0:30 (one value per 50 ms): quick to
  /// get, and the same for different encodings of the same recording.
  static Future<Float64List?> envelope(Song s) async {
    final tmp = File('${(await getTemporaryDirectory()).path}/hc_${s.id.hashCode}.raw');
    try {
      await FFmpegKit.executeWithArguments([
        '-hide_banner', '-nostats', '-y', '-ss', '30', '-t', '10', '-i', s.filePath,
        '-ac', '1', '-ar', '2000', '-f', 's16le', tmp.path,
      ]);
      if (!tmp.existsSync()) return null;
      final b = tmp.readAsBytesSync();
      final pcm = b.buffer.asInt16List(0, b.length ~/ 2);
      const win = 100; // 50 ms at 2 kHz
      final out = Float64List(pcm.length ~/ win);
      for (var i = 0; i < out.length; i++) {
        var e = 0.0;
        for (var j = i * win; j < (i + 1) * win; j++) {
          e += pcm[j].abs();
        }
        out[i] = e / win;
      }
      return out;
    } catch (_) {
      return null;
    } finally {
      try {
        tmp.deleteSync();
      } catch (_) {}
    }
  }

  /// Correlation (−1…1) of two envelopes, also trying small time offsets
  /// (one file may start a little later).
  static double similarity(Float64List a, Float64List b) {
    var best = -1.0;
    for (var shift = -20; shift <= 20; shift++) {
      final n = min(a.length, b.length - shift) - max(0, -shift);
      if (n < 120) continue;
      double sa = 0, sb = 0, saa = 0, sbb = 0, sab = 0;
      for (var i = max(0, -shift); i < max(0, -shift) + n; i++) {
        final x = a[i], y = b[i + shift];
        sa += x;
        sb += y;
        saa += x * x;
        sbb += y * y;
        sab += x * y;
      }
      final cov = sab - sa * sb / n;
      final d = sqrt((saa - sa * sa / n) * (sbb - sb * sb / n));
      if (d > 0) best = max(best, cov / d);
    }
    return best;
  }

  /// Sound checks (decodes the whole song, ~1–3 s each): clipping, long
  /// silences, and a sudden ending.
  static Future<List<Finding>> sound(Song s) async {
    final out = <Finding>[];
    try {
      final session = await FFmpegKit.executeWithArguments([
        '-hide_banner', '-nostats', '-i', s.filePath,
        '-af', 'silencedetect=n=-50dB:d=10,astats=measure_overall=Peak_level+Peak_count:measure_perchannel=none',
        '-f', 'null', '-',
      ]);
      final log = await session.getAllLogsAsString() ?? '';
      final peak = double.tryParse(RegExp(r'Peak level dB:\s*(-?[\d.]+)').firstMatch(log)?[1] ?? '');
      final count = double.tryParse(RegExp(r'Peak count:\s*([\d.]+)').firstMatch(log)?[1] ?? '') ?? 0;
      if (peak != null && peak > -0.1 && count > 200) {
        out.add(Finding(s, Problem.clipping, '${count.round()} times at maximum'));
      }
      final len = s.duration.inMilliseconds / 1000;
      for (final m in RegExp(r'silence_end:\s*([\d.]+)\s*\|\s*silence_duration:\s*([\d.]+)').allMatches(log)) {
        final end = double.parse(m[1]!), dur = double.parse(m[2]!);
        final start = end - dur;
        if (start > 3 && end < len - 3) {
          out.add(Finding(s, Problem.silence, '${dur.round()} s of silence at ${_t(start)}'));
          break;
        }
      }
      // Sudden ending: still loud in the last half second.
      final tail = await FFmpegKit.executeWithArguments([
        '-hide_banner', '-nostats', '-sseof', '-0.5', '-i', s.filePath,
        '-af', 'astats=measure_overall=RMS_level:measure_perchannel=none', '-f', 'null', '-',
      ]);
      final tlog = await tail.getAllLogsAsString() ?? '';
      final rms = double.tryParse(RegExp(r'RMS level dB:\s*(-?[\d.]+)').firstMatch(tlog)?[1] ?? '');
      if (rms != null && rms > -18) out.add(Finding(s, Problem.cutOff, 'Still loud at the very end'));
    } catch (_) {}
    return out;
  }

  static String _t(double s) => '${s ~/ 60}:${(s % 60).floor().toString().padLeft(2, '0')}';
}
