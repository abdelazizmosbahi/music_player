import '../era/era_mode.dart';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../lyrics/cover_color.dart';

/// Look of the Now Playing, lyrics and lock-screen player backgrounds.
enum PlayerTheme {
  coverColor('Cover color', 'Color taken from the album art'),
  blurredCover('Blurred cover', 'The album art, blurred behind everything'),
  gradient('Gradient', 'Colorful gradient per song'),
  dark('Dark', 'Plain dark grey'),
  amoled('AMOLED black', 'Pure black — saves battery on OLED screens');

  const PlayerTheme(this.label, this.description);
  final String label;
  final String description;

  /// Very dark themes need light (not black) "upcoming lyric" text.
  bool get isVeryDark => this == dark || this == amoled || this == blurredCover;
}

class PlayerThemeNotifier extends StateNotifier<PlayerTheme> {
  PlayerThemeNotifier() : super(PlayerTheme.coverColor) {
    _load();
  }
  static const _key = 'player_theme';

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final name = p.getString(_key);
      state = PlayerTheme.values.firstWhere((t) => t.name == name, orElse: () => PlayerTheme.coverColor);
    } catch (_) {}
  }

  Future<void> set(PlayerTheme t) async {
    state = t;
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, t.name);
  }
}

final playerThemeProvider =
    StateNotifierProvider<PlayerThemeNotifier, PlayerTheme>((ref) => PlayerThemeNotifier());

/// Cache key for anything derived from a song's cover. Song equality is by
/// id only, which kept serving the OLD cover after "Edit song info" changed
/// it; this key also includes the cover path, so a new cover = a new entry.
class CoverKey {
  final Song song;
  const CoverKey(this.song);

  @override
  bool operator ==(Object other) =>
      other is CoverKey && other.song.id == song.id && other.song.albumArtPath == song.albumArtPath;

  @override
  int get hashCode => Object.hash(song.id, song.albumArtPath);
}

/// Raw cover-art bytes for a song (null when it has none).
FutureProvider<Uint8List?> coverBytesProvider(Song song) => _coverBytes(CoverKey(song));

final _coverBytes = FutureProvider.family<Uint8List?, CoverKey>((ref, key) async {
  final song = key.song;
  if (song.albumArtPath != null) {
    final f = File(song.albumArtPath!);
    if (f.existsSync()) return f.readAsBytes();
  }
  final id = int.tryParse(song.id);
  if (id == null) return null;
  final bytes = await OnAudioQuery().queryArtwork(id, ArtworkType.AUDIO, size: 600, quality: 90);
  return (bytes == null || bytes.isEmpty) ? null : bytes;
});

Color _titleColor(String title, {double l = 0.30}) =>
    HSLColor.fromAHSL(1, (title.hashCode % 360).abs().toDouble(), 0.45, l).toColor();

/// Solid color matching the theme (used where a single color is needed).
Color playerBaseColor(WidgetRef ref, PlayerTheme theme, Song? song) {
  switch (theme) {
    case PlayerTheme.amoled:
      return Colors.black;
    case PlayerTheme.dark:
      return AppColors.background;
    case PlayerTheme.gradient:
      return _titleColor(song?.title ?? '');
    case PlayerTheme.blurredCover:
    case PlayerTheme.coverColor:
      final c = song == null ? null : ref.watch(coverColorProvider(song)).valueOrNull;
      return c ?? _titleColor(song?.title ?? '');
  }
}

/// Paints the themed background behind [child].
class PlayerBackground extends ConsumerWidget {
  final Song? song;
  final Widget child;

  /// Lyrics/lock screen: a stronger, flatter color so text stays readable.
  final bool strong;

  const PlayerBackground({super.key, required this.song, required this.child, this.strong = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Era mode (item 19): the album's era look replaces the theme.
    return ValueListenableBuilder<Map<String, String>>(
      valueListenable: EraMode.overrides,
      builder: (_, __, ___) {
        final era = EraMode.of(song);
        if (era != null) return EraBackground(era: era, song: song, child: child);
        return _themed(ref);
      },
    );
  }

  Widget _themed(WidgetRef ref) {
    final theme = ref.watch(playerThemeProvider);
    final base = playerBaseColor(ref, theme, song);

    Decoration decoration;
    switch (theme) {
      case PlayerTheme.amoled:
        decoration = const BoxDecoration(color: Colors.black);
      case PlayerTheme.dark:
        decoration = const BoxDecoration(color: AppColors.background);
      case PlayerTheme.gradient:
        decoration = BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              _titleColor(song?.title ?? '', l: 0.34),
              _titleColor('${song?.title ?? ''}~', l: 0.16),
            ],
          ),
        );
      case PlayerTheme.coverColor:
        decoration = strong
            ? BoxDecoration(color: base)
            : BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [base, Color.lerp(base, Colors.black, 0.75)!],
                  stops: const [0.0, 0.85],
                ),
              );
      case PlayerTheme.blurredCover:
        decoration = BoxDecoration(color: Color.lerp(base, Colors.black, 0.6));
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 600),
      decoration: decoration,
      child: theme == PlayerTheme.blurredCover && song != null
          ? Stack(
              fit: StackFit.expand,
              children: [
                // Own layer: the expensive blur is painted once, not every animation frame.
                RepaintBoundary(child: _BlurredCover(song: song!)),
                RepaintBoundary(child: child),
              ],
            )
          : RepaintBoundary(child: child),
    );
  }
}

class _BlurredCover extends ConsumerWidget {
  final Song song;
  const _BlurredCover({required this.song});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(coverBytesProvider(song)).valueOrNull;
    if (bytes == null) return const SizedBox.shrink();
    return Stack(
      fit: StackFit.expand,
      children: [
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 10, sigmaY: 10, tileMode: TileMode.clamp),
          child: Image.memory(bytes,
              fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: 48, filterQuality: FilterQuality.medium),
        ),
        // Darken so white text stays readable on any cover.
        Container(color: Colors.black.withValues(alpha: 0.55)),
      ],
    );
  }
}
