import '../../services/song_store.dart';
import '../../services/app_features.dart';
import '../bp_versions/bp_versions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../services/web_lyrics_sources.dart';

/// Bieberpedia info for a song (null for non-Bieber songs / no page).
final bieberpediaInfoProvider =
    FutureProvider.family<BieberpediaInfo?, Song>((ref, song) {
  return BieberpediaSource.instance.infoFor(song);
});

/// Other artists: the song's "About" from Genius, kept per file (so it
/// shows offline after the first time). '' = Genius has none.
final geniusAboutProvider = FutureProvider.family<String?, Song>((ref, song) async {
  if (!AppFeatures.isOn(Feature.geniusAbout)) return null;
  await _about.load();
  final saved = _about[song.filePath];
  if (saved is String) return saved.isEmpty ? null : saved;
  final hit = await GeniusSource.bestHit(song.title, song.artist);
  if (hit == null) return null; // offline or not found: ask again next time
  final d = await GeniusSource.description(hit);
  await _about.put(song.filePath, d ?? '');
  return d;
});

final _about = SongStore('genius_about');

/// For Justin Bieber songs: the song's story from Bieberpedia over the cover;
/// for other artists, Genius's description.
/// Collapsed = short preview at the bottom; tap to read it all; tap again to
/// close. Nothing is drawn when there is no description.
class SongStoryOverlay extends ConsumerStatefulWidget {
  final Song song;
  const SongStoryOverlay({super.key, required this.song});

  @override
  ConsumerState<SongStoryOverlay> createState() => _SongStoryOverlayState();
}

class _SongStoryOverlayState extends ConsumerState<SongStoryOverlay> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant SongStoryOverlay old) {
    super.didUpdateWidget(old);
    if (old.song.id != widget.song.id) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final genius = !BieberpediaSource.isBieberSong(widget.song);
    final info = genius ? null : ref.watch(bieberpediaInfoProvider(widget.song)).valueOrNull;
    final multi = (info?.multi ?? false) && AppFeatures.isOn(Feature.bpVersions);
    final text = genius ? ref.watch(geniusAboutProvider(widget.song)).valueOrNull : info?.description ??
        (multi
            ? '${info!.versions.length} versions of this song on Bieberpedia: '
                '${info.versions.map((v) => v.name).join(', ')}. Choose the one that is your file.'
            : null);
    if (text == null || text.isEmpty) return const SizedBox.shrink();

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: GestureDetector(
        onTap: () => setState(() => _expanded = !_expanded),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          alignment: Alignment.bottomCenter,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: _expanded
                  ? [Colors.black.withValues(alpha: 0.82), Colors.black.withValues(alpha: 0.88)]
                  : [Colors.transparent, Colors.black.withValues(alpha: 0.85)],
              stops: _expanded ? const [0, 1] : const [0.45, 1],
            ),
          ),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_expanded)
                Expanded(
                  child: SingleChildScrollView(
                    child: Text(text, style: _style),
                  ),
                )
              else
                Text(text, style: _style, maxLines: 3, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(Icons.auto_stories_rounded, size: 13, color: Colors.white60),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      multi ? 'BIEBERPEDIA' : '${genius ? 'GENIUS' : 'BIEBERPEDIA'} · ${_expanded ? 'tap to close' : 'tap to read'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.labelSmall.copyWith(
                        color: Colors.white60,
                        letterSpacing: 0.8,
                        fontSize: 10,
                      ),
                    ),
                  ),
                  if (multi) ...[
                    const Spacer(),
                    // "Change version" on the story card.
                    GestureDetector(
                      onTap: () => showBpVersionPicker(context, widget.song),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          info!.chosen == null ? 'Choose version' : '${info.chosen} · change',
                          style: AppTextStyles.labelSmall.copyWith(color: Colors.white, fontSize: 10),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  TextStyle get _style => AppTextStyles.bodySmall.copyWith(
        color: Colors.white,
        height: 1.4,
        fontSize: 13,
      );
}
