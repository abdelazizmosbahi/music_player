import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:on_audio_query/on_audio_query.dart';
import '../../data/models/song.dart';
import '../player_theme/player_theme.dart' show CoverKey;
import '../../services/dynamic_color_service.dart';

/// Background color taken from the song's cover art (null if it has none).
/// Tuned for white lyrics on top: a rich, fairly dark version of the
/// cover's most characteristic color.
FutureProvider<Color?> coverColorProvider(Song song) => _coverColor(CoverKey(song));

final _coverColor = FutureProvider.family<Color?, CoverKey>((ref, key) async {
  final song = key.song;
  ImageProvider? image;
  if (song.albumArtPath != null && File(song.albumArtPath!).existsSync()) {
    image = FileImage(File(song.albumArtPath!));
  } else {
    final id = int.tryParse(song.id);
    if (id != null) {
      final bytes = await OnAudioQuery().queryArtwork(id, ArtworkType.AUDIO, size: 200, quality: 80);
      if (bytes != null && bytes.isNotEmpty) image = MemoryImage(bytes);
    }
  }
  if (image == null) return null;

  try {
    final palette = await DynamicColorService().extractColors(image, key: 'lyrics_${song.id}_${song.albumArtPath}');
    if (palette.vibrant == null && palette.dominant == Colors.grey) return null; // extraction failed
    final base = palette.vibrant ?? palette.darkVibrant ?? palette.muted ?? palette.dominant;
    return _forWhiteText(base);
  } catch (_) {
    return null;
  }
});

Color _forWhiteText(Color c) {
  final hsl = HSLColor.fromColor(c);
  // Keep grey/black covers grey; make colorful ones rich but not neon.
  final sat = hsl.saturation < 0.15 ? hsl.saturation : hsl.saturation.clamp(0.4, 0.75);
  final light = hsl.lightness.clamp(0.22, 0.36);
  return hsl.withSaturation(sat).withLightness(light).toColor();
}
