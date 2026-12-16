import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/playlist.dart';
import '../../shared_widgets/album_art_placeholder.dart';

/// A playlist's own picked cover image (null = automatic mosaic).
final playlistCoverProvider = FutureProvider.family<String?, String>((ref, playlistId) async {
  final p = await SharedPreferences.getInstance();
  final path = p.getString('playlist_cover_$playlistId');
  return path != null && File(path).existsSync() ? path : null;
});

/// Lets the user pick an image as the playlist's cover.
Future<bool> pickPlaylistCover(WidgetRef ref, String playlistId) async {
  final res = await FilePicker.platform.pickFiles(type: FileType.image, compressionQuality: 0);
  final src = res?.files.single.path;
  if (src == null) return false;
  final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/playlist_covers');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final ext = src.split('.').last;
  final dest = '${dir.path}/${playlistId}_${DateTime.now().millisecondsSinceEpoch}.$ext';
  await File(src).copy(dest);
  final prefs = await SharedPreferences.getInstance();
  final old = prefs.getString('playlist_cover_$playlistId');
  if (old != null) {
    try {
      File(old).deleteSync();
    } catch (_) {}
  }
  await prefs.setString('playlist_cover_$playlistId', dest);
  ref.invalidate(playlistCoverProvider(playlistId));
  return true;
}

/// Back to the automatic cover (mosaic of the first songs).
Future<void> resetPlaylistCover(WidgetRef ref, String playlistId) async {
  final prefs = await SharedPreferences.getInstance();
  final old = prefs.getString('playlist_cover_$playlistId');
  if (old != null) {
    try {
      File(old).deleteSync();
    } catch (_) {}
  }
  await prefs.remove('playlist_cover_$playlistId');
  ref.invalidate(playlistCoverProvider(playlistId));
}

/// Playlist cover: the picked image, or a 2×2 mosaic of the FIRST songs'
/// covers (1 song → its cover; empty → icon). Doesn't jump to the last song added.
class PlaylistCover extends ConsumerWidget {
  final Playlist playlist;
  final double size;
  final double radius;
  const PlaylistCover({super.key, required this.playlist, this.size = 56, this.radius = 8});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final custom = ref.watch(playlistCoverProvider(playlist.id)).valueOrNull;
    final br = BorderRadius.circular(radius);
    if (custom != null) {
      return ClipRRect(
        borderRadius: br,
        child: Image.file(File(custom),
            width: size,
            height: size,
            fit: BoxFit.cover,
            cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round()),
      );
    }
    final ids = playlist.songIds.map(int.tryParse).whereType<int>().take(4).toList();
    if (ids.isEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: AppColors.card, borderRadius: br),
        child: Icon(Icons.queue_music_rounded, color: AppColors.textTertiary, size: size * 0.5),
      );
    }
    if (ids.length < 4) {
      return AlbumArtPlaceholder(size: size, songId: ids.first, title: playlist.name, borderRadius: br);
    }
    final half = size / 2;
    return ClipRRect(
      borderRadius: br,
      child: SizedBox(
        width: size,
        height: size,
        child: Wrap(
          children: [
            for (final id in ids)
              AlbumArtPlaceholder(size: half, songId: id, borderRadius: BorderRadius.zero),
          ],
        ),
      ),
    );
  }
}
