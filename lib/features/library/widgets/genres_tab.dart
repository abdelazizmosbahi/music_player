import 'package:flutter/material.dart';
import '../../../core/utils/plural.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../data/models/song.dart';
import '../../../providers/media_provider.dart';
import '../../home/song_list_screen.dart';

class Genre {
  final String name;
  final List<Song> songs;
  const Genre(this.name, this.songs);
  bool get unknown => name == unknownName;
  static const unknownName = 'Unknown genre';
}

/// Songs grouped by genre (from the file's tags, or set in Edit song info).
/// "Hip-Hop", "hip hop" and "HIPHOP" end up together.
final genresProvider = FutureProvider<List<Genre>>((ref) async {
  final songs = await ref.watch(allSongsProvider.future);
  final groups = <String, List<Song>>{};
  final display = <String, String>{};
  for (final s in songs) {
    final raw = s.genre.trim();
    final name = raw.isEmpty || raw.toLowerCase() == '<unknown>' ? Genre.unknownName : raw;
    final key = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9؀-ۿ&]+'), '');
    display.putIfAbsent(key, () => name);
    groups.putIfAbsent(key, () => []).add(s);
  }
  final genres = [
    for (final e in groups.entries)
      Genre(display[e.key]!, e.value..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()))),
  ]..sort((a, b) {
      if (a.unknown) return 1;
      if (b.unknown) return -1;
      return b.songs.length.compareTo(a.songs.length); // biggest genres first
    });
  return genres;
});

Color genreColor(String name) {
  final hue = (name.toLowerCase().hashCode % 360).abs().toDouble();
  return HSLColor.fromAHSL(1, hue, 0.55, 0.42).toColor();
}

void openGenre(BuildContext context, Genre g) {
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => SongListScreen(
      alphabetical: true,
      title: g.name,
      icon: Icons.category_rounded,
      color: genreColor(g.name),
      load: (_) async => g.songs,
    ),
  ));
}

class GenresTab extends ConsumerWidget {
  const GenresTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(genresProvider);
    return async.when(
      data: (genres) {
        if (genres.isEmpty) {
          return Center(child: Text('No genres yet', style: AppTextStyles.bodyMediumSecondary));
        }
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 140),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            childAspectRatio: 1.7,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
          ),
          itemCount: genres.length,
          itemBuilder: (context, i) {
            final g = genres[i];
            final c = genreColor(g.name);
            return Material(
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              color: g.unknown ? const Color(0xFF2A2A2A) : c,
              child: InkWell(
                onTap: () => openGenre(context, g),
                child: Container(
                  decoration: g.unknown
                      ? null
                      : BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [c, Color.lerp(c, Colors.black, 0.45)!],
                          ),
                        ),
                  padding: const EdgeInsets.all(14),
                  child: Stack(
                    children: [
                      Positioned(
                        right: -8,
                        bottom: -10,
                        child: Transform.rotate(
                          angle: 0.35,
                          child: Icon(
                            g.unknown ? Icons.help_outline_rounded : Icons.graphic_eq_rounded,
                            size: 64,
                            color: Colors.white.withValues(alpha: 0.18),
                          ),
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(g.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.headingSmall.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                          const Spacer(),
                          Text(songCountLabel(g.songs.length),
                              style: AppTextStyles.bodySmall.copyWith(color: Colors.white70)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => Center(child: Text('Could not load genres', style: AppTextStyles.bodyMediumSecondary)),
    );
  }
}
