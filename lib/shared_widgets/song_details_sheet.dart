import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text_styles.dart';
import '../core/utils/duration_formatter.dart';
import '../data/models/song.dart';

/// "Song info": where the file is on the phone, its size, format, length…
Future<void> showSongDetails(BuildContext context, Song song) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _SongDetails(song: song),
    );

/// Folder + file name of a song, shown with a copy button.
class SongFileLocation extends StatelessWidget {
  final String path;
  const SongFileLocation(this.path, {super.key});

  @override
  Widget build(BuildContext context) {
    final i = path.lastIndexOf('/');
    final folder = i > 0 ? path.substring(0, i).replaceFirst('/storage/emulated/0', 'Internal storage') : '';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          const Icon(Icons.folder_rounded, color: AppColors.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(folder, style: AppTextStyles.bodySmallSecondary),
                SelectableText(i >= 0 ? path.substring(i + 1) : path, style: AppTextStyles.bodyMedium),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy location',
            icon: const Icon(Icons.copy_rounded, size: 20),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: path));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('File location copied')));
            },
          ),
        ],
      ),
    );
  }
}

class _SongDetails extends StatelessWidget {
  final Song song;
  const _SongDetails({required this.song});

  static String _size(int b) =>
      b >= 1 << 20 ? '${(b / (1 << 20)).toStringAsFixed(1)} MB' : '${(b / 1024).toStringAsFixed(0)} KB';

  @override
  Widget build(BuildContext context) {
    final f = File(song.filePath);
    final bytes = f.existsSync() ? f.lengthSync() : 0;
    final secs = song.duration.inSeconds;
    final kbps = secs > 0 && bytes > 0 ? (bytes * 8 / secs / 1000).round() : 0;
    final ext = song.filePath.contains('.') ? song.filePath.split('.').last.toUpperCase() : '?';
    final d = song.dateAdded;
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 100, child: Text(k, style: AppTextStyles.bodySmallSecondary)),
              Expanded(child: Text(v.isEmpty ? '—' : v, style: AppTextStyles.bodyMedium)),
            ],
          ),
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: AppColors.textTertiary, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 12),
            Text('Song info', style: AppTextStyles.headingMedium),
            const SizedBox(height: 12),
            SongFileLocation(song.filePath),
            const SizedBox(height: 12),
            row('Title', song.title),
            row('Artist', song.artist),
            row('Album', song.album),
            if (song.genre.isNotEmpty) row('Genre', song.genre),
            if (song.year > 0) row('Year', '${song.year}'),
            row('Length', DurationFormatter.format(song.duration)),
            row('Format', '$ext${kbps > 0 ? ' · ~$kbps kbps' : ''}'),
            row('Size', bytes > 0 ? _size(bytes) : ''),
            row('Added', '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}'),
            row('Plays', '${song.playCount}'),
          ],
        ),
      ),
    );
  }
}
