import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/music_video_service.dart';

/// "Official video · Play with song" chip under the cover art.
/// Only shown when an official video was found for this song.
class MusicVideoChip extends ConsumerWidget {
  final Song song;
  const MusicVideoChip({super.key, required this.song});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final videoId = ref.watch(musicVideoIdProvider(song)).valueOrNull;
    if (videoId == null) return const SizedBox(height: 4);
    final choice = ref.watch(musicVideoChoiceProvider(song.id));
    final on = choice ?? false;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 2),
      child: Container(
        height: 32,
        padding: const EdgeInsets.only(left: 10, right: 0),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.30),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.smart_display_rounded, color: Color(0xFFFF3B30), size: 16),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                choice == null ? 'Play official video?' : 'Official video',
                style: AppTextStyles.bodySmall.copyWith(color: Colors.white, fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            SizedBox(
              width: 44,
              height: 28,
              child: FittedBox(child: Switch(
              value: on,
              activeThumbColor: Colors.white,
              activeTrackColor: const Color(0xFFFF3B30),
              onChanged: (v) {
                ref.read(musicVideoChoiceProvider(song.id).notifier).set(v);
                if (v) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('The video streams from YouTube (muted — your file plays the sound). '
                        'Uses about 5–25 MB per song.'),
                    duration: Duration(seconds: 4),
                  ));
                }
              },
            )),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              tooltip: 'Open in YouTube',
              icon: const Icon(Icons.open_in_new_rounded, color: Colors.white70, size: 16),
              onPressed: () => launchUrl(
                Uri.parse('https://www.youtube.com/watch?v=$videoId'),
                mode: LaunchMode.externalApplication,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// YouTube's official embedded player, muted, following the song.
/// Shown as-is (no overlays on top of it), per YouTube's terms.
class MusicVideoPlayer extends ConsumerStatefulWidget {
  final Song song;
  final String videoId;
  final double width;
  const MusicVideoPlayer({super.key, required this.song, required this.videoId, required this.width});

  @override
  ConsumerState<MusicVideoPlayer> createState() => _MusicVideoPlayerState();
}

class _MusicVideoPlayerState extends ConsumerState<MusicVideoPlayer> {
  late final YoutubePlayerController _controller;
  Timer? _syncTimer;

  /// True when the video is the same length as the file → keep it in sync.
  bool _sameVersion = false;

  @override
  void initState() {
    super.initState();
    final audio = ref.read(audioServiceProvider);
    _controller = YoutubePlayerController.fromVideoId(
      videoId: widget.videoId,
      autoPlay: true,
      startSeconds: audio.position.inMilliseconds / 1000,
      params: const YoutubePlayerParams(
        mute: true, // the local file is the sound
        showControls: false,
        showFullscreenButton: false,
        enableCaption: false,
        showVideoAnnotations: false,
        strictRelatedVideos: true,
        playsInline: true,
      ),
    );
    _syncTimer = Timer.periodic(const Duration(seconds: 2), (_) => _sync());
  }

  Future<void> _sync() async {
    if (!mounted) return;
    final audio = ref.read(audioServiceProvider);
    try {
      final videoSecs = await _controller.duration;
      final songSecs = audio.duration.inMilliseconds / 1000;
      _sameVersion = videoSecs > 0 && songSecs > 0 && (videoSecs - songSecs).abs() <= 3;

      final state = _controller.value.playerState;
      if (!audio.isPlaying) {
        if (state == PlayerState.playing) await _controller.pauseVideo();
        return;
      }
      if (state == PlayerState.ended && !_sameVersion) {
        // Different version (edit/extended): loop the video behind the song.
        await _controller.seekTo(seconds: 0, allowSeekAhead: true);
      }
      if (state != PlayerState.playing && state != PlayerState.buffering) {
        await _controller.playVideo();
      }
      if (_sameVersion) {
        final songPos = audio.position.inMilliseconds / 1000;
        final videoPos = await _controller.currentTime;
        if ((videoPos - songPos).abs() > 1.0) {
          await _controller.seekTo(seconds: songPos, allowSeekAhead: true);
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _controller.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // React instantly to play/pause instead of waiting for the next sync.
    ref.listen<AsyncValue<bool>>(isPlayingProvider, (_, next) {
      final playing = next.valueOrNull ?? false;
      playing ? _controller.playVideo() : _controller.pauseVideo();
    });

    return SizedBox(
      width: widget.width,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: YoutubePlayer(
          controller: _controller,
          aspectRatio: 16 / 9,
          backgroundColor: Colors.black,
        ),
      ),
    );
  }
}
