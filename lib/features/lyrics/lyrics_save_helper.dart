import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import '../../services/lyrics_service.dart';

/// Saves lyrics into the song file, explaining the "All files access"
/// permission first if it hasn't been granted. Shows a snackbar with the result.
Future<LyricsSaveResult?> saveLyricsWithFeedback(
  BuildContext context,
  Song song,
  LyricsData data,
) async {
  final service = LyricsService.instance;
  final messenger = ScaffoldMessenger.of(context);

  var requestPermission = false;
  if (!await service.hasFileWriteAccess()) {
    if (!context.mounted) return null;
    final choice = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Save lyrics into the song file?'),
        content: const Text(
          'To store lyrics inside your music files (so they are kept even if you '
          'reinstall the app), LocalWave needs "All files access".\n\n'
          'On the next screen, turn on "Allow access to manage all files", then come back.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Only in app'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.black,
            ),
            child: const Text('Allow'),
          ),
        ],
      ),
    );
    if (choice == null) return null; // dismissed
    requestPermission = choice;
  }

  final result = await service.save(song, data, requestPermission: requestPermission);

  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    content: Text(
      data.isEmpty
          ? (result.savedToFile ? 'Lyrics removed from song file' : 'Lyrics removed')
          : result.savedToFile
              ? 'Lyrics saved into the song file'
              : 'Saved in app only${result.error != null ? ' — ${result.error}' : ''}',
    ),
    duration: const Duration(seconds: 3),
  ));
  return result;
}

String lyricsSourceLabel(LyricsSource source, [String? provider]) {
  switch (source) {
    case LyricsSource.embedded:
      return 'Saved in song file';
    case LyricsSource.lrcFile:
      return 'From .lrc file';
    case LyricsSource.appStorage:
      return 'Saved in app only';
    case LyricsSource.online:
      return 'Found online (${provider ?? 'LRCLIB'}) · not saved';
    case LyricsSource.none:
      return '';
  }
}
