import 'dart:io';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter/material.dart';
import '../core/theme/app_colors.dart';
import '../data/datasources/database_helper.dart';
import '../data/models/song.dart';
import '../providers/media_provider.dart';
import 'lyrics_service.dart';
import 'native_bridge.dart';
import 'task_queue.dart';

enum ConvertFormat {
  mp3_192('MP3 192 kbps', 'mp3', 192, lossless: false),
  mp3_320('MP3 320 kbps', 'mp3', 320, lossless: false),
  aac192('M4A / AAC 192 kbps', 'm4a', 192, lossless: false),
  aac256('M4A / AAC 256 kbps', 'm4a', 256, lossless: false),
  flac('FLAC (lossless)', 'flac', 0, lossless: true),
  wav('WAV (uncompressed)', 'wav', 0, lossless: true),
  alac('ALAC (Apple lossless)', 'm4a', 0, lossless: true);

  final String label;
  final String ext;
  final int kbps;
  final bool lossless;
  const ConvertFormat(this.label, this.ext, this.kbps, {required this.lossless});

  /// Rough size of the result.
  int estimateBytes(Song s) {
    final secs = s.duration.inMilliseconds / 1000;
    final k = switch (this) {
      ConvertFormat.wav => 1411,
      ConvertFormat.flac || ConvertFormat.alac => 1100,
      _ => kbps,
    };
    return (k * 1000 / 8 * secs).round();
  }

  List<String> codecArgs() => switch (this) {
        ConvertFormat.mp3_192 || ConvertFormat.mp3_320 => ['-c:a', 'libmp3lame', '-b:a', '${kbps}k', '-id3v2_version', '3'],
        ConvertFormat.aac192 || ConvertFormat.aac256 => ['-c:a', 'aac', '-b:a', '${kbps}k'],
        ConvertFormat.flac => ['-c:a', 'flac'],
        ConvertFormat.wav => ['-c:a', 'pcm_s16le'],
        ConvertFormat.alac => ['-c:a', 'alac'],
      };

  bool get keepsCover => this != ConvertFormat.wav;
}

const _lossy = {'mp3', 'm4a', 'aac', 'ogg', 'opus', 'wma', 'amr'};

String _fmtSize(int b) => b > 1 << 20 ? '${(b / (1 << 20)).toStringAsFixed(1)} MB' : '${(b / 1024).round()} KB';

/// Song menu / selection > "Convert into…": makes a copy in another format
/// next to the original (never replacing it), with tags, cover, lyrics
/// and loudness.
Future<void> showConvertSheet(BuildContext context, List<Song> songs) async {
  if (songs.isEmpty) return;
  final fmt = await showModalBottomSheet<ConvertFormat>(
    context: context,
    backgroundColor: AppColors.card,
    builder: (c) {
      final fromLossy = songs.any((s) => _lossy.contains(s.filePath.split('.').last.toLowerCase()));
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(songs.length == 1 ? 'Convert "${songs.single.title}" into…' : 'Convert ${songs.length} songs into…',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            for (final f in ConvertFormat.values)
              ListTile(
                leading: Icon(f.lossless ? Icons.high_quality_rounded : Icons.music_note_rounded),
                title: Text(f.label),
                subtitle: Text('About ${_fmtSize(songs.fold<int>(0, (a, s) => a + f.estimateBytes(s)))}'
                    '${f.lossless && fromLossy ? ' · won\'t sound better than the original' : ''}'
                    '${f.keepsCover ? '' : ' · no cover inside the file'}'),
                onTap: () => Navigator.pop(c, f),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Text(
                'A copy is made next to the original, which is never changed or replaced. Converting an MP3 or '
                'other compressed file to FLAC or WAV (or to a higher MP3 bitrate) makes it bigger but does not '
                'improve the quality.',
                style: TextStyle(color: AppColors.textTertiary, fontSize: 12),
              ),
            ),
          ]),
        ),
      );
    },
  );
  if (fmt == null) return;
  TaskQueue.instance.run<Song>(
    'Converting to ${fmt.label.split(' (').first}',
    songs,
    (s) => convertSong(s, fmt),
    summary: (t) => t.failed == 0 && !t.cancelled
        ? 'Converted ${t.done} song${t.done == 1 ? '' : 's'}'
        : 'Converted ${t.done - t.failed} of ${t.total}${t.firstError == null ? '' : ' (${t.firstError})'}',
    onEnd: (_) => rescanInBackground(),
  );
}

/// Converts one song. Throws a readable message on failure.
Future<void> convertSong(Song s, ConvertFormat f) async {
  final src = File(s.filePath);
  final dot = s.filePath.lastIndexOf('.');
  final base = dot > 0 ? s.filePath.substring(0, dot) : s.filePath;
  // Never touch the original: the copy always gets a new, unused name.
  var out = File('$base.${f.ext}');
  var n = 2;
  while (out.existsSync() || out.path.toLowerCase() == src.path.toLowerCase()) {
    out = File('$base ($n).${f.ext}');
    n++;
  }
  final origSize = src.lengthSync();
  final session = await FFmpegKit.executeWithArguments([
    '-hide_banner', '-nostats', '-y', '-i', s.filePath,
    '-map', '0:a:0', if (f.keepsCover) ...['-map', '0:v?', '-c:v', 'copy', '-disposition:v', 'attached_pic'],
    '-map_metadata', '0',
    ...f.codecArgs(),
    out.path,
  ]);
  if (!ReturnCode.isSuccess(await session.getReturnCode())) {
    try {
      if (out.existsSync()) out.deleteSync();
    } catch (_) {}
    throw "couldn't convert ${s.title}";
  }
  if (!src.existsSync() || src.lengthSync() != origSize) {
    throw 'the original of ${s.title} changed — please check it';
  }
  await NativeBridge.scanFile(out.path);

  // Once Android has indexed it: loudness and lyrics come along.
  await Future<void>.delayed(const Duration(seconds: 2));
  await rescanInBackground();
  final db = await DatabaseHelper.instance.database;
  final row = (await db.query('songs', where: 'filePath = ?', whereArgs: [out.path])).firstOrNull;
  if (row == null) return;
  final orig = (await db.query('songs', columns: ['lufs', 'truePeak'], where: 'id = ?', whereArgs: [s.id])).firstOrNull;
  if (orig?['lufs'] != null) {
    await db.update('songs', {'lufs': orig!['lufs'], 'truePeak': orig['truePeak']},
        where: 'id = ?', whereArgs: [row['id']]);
  }
  try {
    final lyrics = await LyricsService.instance.getLyrics(s, allowOnline: false);
    if (!lyrics.isEmpty) await LyricsService.instance.save(Song.fromMap(row), lyrics, requestPermission: false);
  } catch (_) {}
}
