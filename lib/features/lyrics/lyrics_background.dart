import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/song.dart';
import '../../services/dynamic_color_service.dart';
import '../player_theme/player_theme.dart';
import 'cover_color.dart';
import '../../shared_widgets/album_art_placeholder.dart' show ArtworkCache, CustomCovers;

/// Call after a song's cover changes: drops every cached copy of the old
/// cover (bytes, colors, decoded images) so all screens show the new one.
void refreshCoverArt(WidgetRef ref, Song song, {String? oldArtPath}) {
  ref.invalidate(coverBytesProvider(song));
  ref.invalidate(coverColorProvider(song));
  ref.invalidate(coverToneProvider(song));
  _forgetCover(song, oldArtPath);
}

/// Same as [refreshCoverArt], from background work (no screen needed).
void refreshCoverArtIn(ProviderContainer c, Song song, {String? oldArtPath}) {
  c.invalidate(coverBytesProvider(song));
  c.invalidate(coverColorProvider(song));
  c.invalidate(coverToneProvider(song));
  _forgetCover(song, oldArtPath);
}

void _forgetCover(Song song, String? oldArtPath) {
  if (oldArtPath != null) FileImage(File(oldArtPath)).evict();
  final id = int.tryParse(song.id);
  if (id != null) {
    CustomCovers.set(id, song.albumArtPath);
    ArtworkCache.forget(id);
  }
  PaintingBinding.instance.imageCache
    ..clear()
    ..clearLiveImages();
}

/// Brightness of the cover (0 dark … 1 bright) and a color taken from it.
class CoverTone {
  final double luminance;
  final Color accent;
  const CoverTone(this.luminance, this.accent);

  /// Darkening layer: stronger on bright covers so white text stays readable.
  double get scrim => (0.42 + luminance * 0.4).clamp(0.42, 0.78);

  /// Upcoming lyric lines: a light tint of the cover's own color.
  Color get upcoming {
    final h = HSLColor.fromColor(accent);
    return h.withLightness(0.78).withSaturation((h.saturation * 0.8).clamp(0.0, 0.7)).toColor().withValues(alpha: 0.6);
  }
}

FutureProvider<CoverTone?> coverToneProvider(Song song) => _coverTone(CoverKey(song));

final _coverTone = FutureProvider.family<CoverTone?, CoverKey>((ref, key) async {
  final song = key.song;
  final bytes = await ref.watch(coverBytesProvider(song).future);
  if (bytes == null) return null;
  final p = await DynamicColorService().extractColors(MemoryImage(bytes), key: 'tone_${song.id}_${song.albumArtPath}');
  final lum = p.dominant.computeLuminance();
  return CoverTone(lum, p.vibrant ?? p.lightVibrant ?? p.muted ?? p.dominant);
});

/// Lyrics background: the cover art, heavily blurred and darkened just enough
/// to read. Falls back to the player theme when the song has no cover.
class LyricsBackground extends ConsumerWidget {
  final Song? song;
  final Widget child;
  const LyricsBackground({super.key, required this.song, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = song;
    final bytes = s == null ? null : ref.watch(coverBytesProvider(s)).valueOrNull;
    if (s == null || bytes == null) {
      return PlayerBackground(song: song, strong: true, child: child);
    }
    final tone = ref.watch(coverToneProvider(s)).valueOrNull;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        // Painted once into its own layer (the blur is the expensive part).
        RepaintBoundary(
          // Cheap blur: decode the cover tiny (48 px) and let upscaling do most
          // of the blurring; a light blur on top smooths the pixels. A big
          // blur on the full-size cover was slow during page transitions.
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 10, sigmaY: 10, tileMode: TileMode.clamp),
            child: Transform.scale(
              scale: 1.15,
              child: Image.memory(
                bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                cacheWidth: 48,
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 400),
          color: Colors.black.withValues(alpha: tone?.scrim ?? 0.55),
        ),
        RepaintBoundary(child: child),
      ],
    );
  }
}
