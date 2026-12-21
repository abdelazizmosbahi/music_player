import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../shared_widgets/album_art_display.dart';

/// Cover area as 3 pages (previous · current · next): swipe left for the
/// next song, right for the previous one. A half swipe snaps back. When the
/// song changes by itself, the pages slide too.
class SwipeCover extends ConsumerStatefulWidget {
  final Song song;
  final double size;
  final Widget current; // the live cover / visualizer of [song]
  const SwipeCover({super.key, required this.song, required this.size, required this.current});

  @override
  ConsumerState<SwipeCover> createState() => _SwipeCoverState();
}

class _SwipeCoverState extends ConsumerState<SwipeCover> {
  final _pc = PageController(initialPage: 1);
  Song? _prev, _next;
  bool _swiped = false;

  void _neighbors() {
    final a = ref.read(audioServiceProvider);
    _prev = a.previousSong;
    _next = a.upNext;
  }

  @override
  void initState() {
    super.initState();
    _neighbors();
  }

  @override
  void didUpdateWidget(SwipeCover old) {
    super.didUpdateWidget(old);
    if (old.song.id == widget.song.id) return;
    final wasNext = _next?.id == widget.song.id;
    final wasPrev = _prev?.id == widget.song.id;
    _neighbors();
    if (_swiped) {
      _swiped = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _pc.hasClients ? _pc.jumpToPage(1) : null);
      return;
    }
    // Changed by itself (song ended, buttons, notification): slide too.
    if (!_pc.hasClients) return;
    if (wasNext || wasPrev) {
      _pc.jumpToPage(wasNext ? 0 : 2);
      _pc.animateToPage(1, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    } else {
      _pc.jumpToPage(1);
    }
  }

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  Future<void> _settled() async {
    final page = _pc.page?.round() ?? 1;
    if (page == 1) return;
    final audio = ref.read(audioServiceProvider);
    if ((page == 0 ? _prev : _next) == null) {
      _pc.animateToPage(1, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      return;
    }
    _swiped = true;
    HapticFeedback.lightImpact();
    final before = widget.song.id;
    if (page == 0) {
      await audio.skipToPrevious(force: true);
    } else {
      await audio.skipToNext();
    }
    // Mix / set files skip inside the same file: slide back to the cover.
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (mounted && ref.read(audioServiceProvider).currentSong?.id == before) {
      _swiped = false;
      _pc.animateToPage(1, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  Widget _neighbor(Song? s) {
    if (s == null) return const SizedBox.shrink();
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        AlbumArtDisplay(artPath: s.albumArtPath, title: s.title, size: widget.size * 0.9, borderRadius: 16),
        const SizedBox(height: 10),
        SizedBox(
          width: widget.size * 0.9,
          child: Text(s.title,
              maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: AppTextStyles.labelLarge),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollEndNotification>(
      onNotification: (_) {
        _settled();
        return false;
      },
      child: PageView(
        controller: _pc,
        children: [
          _neighbor(_prev),
          Center(child: widget.current),
          _neighbor(_next),
        ],
      ),
    );
  }
}
