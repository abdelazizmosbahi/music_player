import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/duration_formatter.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../services/audio_handler.dart';
import '../../services/song_store.dart';

/// "Your moments": the parts of songs you go back to.
///
/// Every time you seek back (or jump back with a lyric line), the spot you
/// land on gets a point, in 5-second bins. Long-pressing the seek bar marks
/// the current spot by hand (worth more). Only on the phone; nothing is
/// sent anywhere.
class Moments {
  static const binMs = 5000;
  static const _manualWeight = 3;
  static final store = SongStore('moments');

  /// > 0 while recording is paused (lyrics sync screen, moments reel…).
  static int paused = 0;

  static void start(LocalWaveAudioHandler h) {
    unawaited(store.load());
    h.onUserSeek = (song, from, to) {
      if (paused > 0 || song == null || !AppFeatures.isOn(Feature.moments)) return;
      // Seeking back to a spot (not restarting the song) = replaying it.
      if (to.inMilliseconds < 1000 || to >= from - const Duration(milliseconds: 1500)) return;
      unawaited(_add(song.filePath, to.inMilliseconds ~/ binMs, 1));
    };
  }

  static Future<void> _add(String path, int bin, int n) async {
    await store.load();
    final m = Map<String, dynamic>.from((store[path] as Map?) ?? const {});
    final bins = Map<String, dynamic>.from((m['b'] as Map?) ?? const {});
    bins['$bin'] = ((bins['$bin'] as int?) ?? 0) + n;
    m['b'] = bins;
    await store.put(path, m);
  }

  /// Long-press: mark where the song is now.
  static Future<void> mark(Song s, Duration at) => _add(s.filePath, at.inMilliseconds ~/ binMs, _manualWeight);

  static Future<void> clear([String? path]) async {
    await store.load();
    if (path != null) return store.put(path, null);
    for (final k in store.keys.toList()) {
      await store.put(k, null);
    }
  }

  /// Points per bin for one song.
  static Map<int, int> binsOf(String path) {
    final b = (store[path] as Map?)?['b'] as Map?;
    if (b == null) return const {};
    return {for (final e in b.entries) int.parse(e.key as String): e.value as int};
  }

  /// The song's moments: runs of bins you came back to at least twice.
  static List<Moment> of(String path, {int minPoints = 2}) {
    final bins = binsOf(path);
    final hot = bins.keys.where((k) => bins[k]! >= minPoints).toList()..sort();
    final out = <Moment>[];
    for (var i = 0; i < hot.length;) {
      var j = i;
      while (j + 1 < hot.length && hot[j + 1] - hot[j] <= 1) {
        j++;
      }
      var score = 0;
      for (var k = i; k <= j; k++) {
        score += bins[hot[k]]!;
      }
      final startMs = math.max(0, hot[i] * binMs - 2000);
      final lenMs = ((j - i + 1) * binMs + 6000).clamp(12000, 30000);
      out.add(Moment(path, Duration(milliseconds: startMs), Duration(milliseconds: lenMs), score));
      i = j + 1;
    }
    return out;
  }

  /// Best moments across the library, for the reel.
  static List<Moment> top({int count = 12}) {
    final all = [for (final p in store.keys) ...of(p)]..sort((a, b) => b.score.compareTo(a.score));
    return all.take(count).toList();
  }
}

class Moment {
  final String path;
  final Duration start;
  final Duration length;
  final int score;
  const Moment(this.path, this.start, this.length, this.score);
}

/// A reel of your moments, one after another, fading in and out.
class MomentsReel {
  static final running = ValueNotifier<bool>(false);
  static int _token = 0;

  static Future<void> play(BuildContext context, List<Moment> moments) async {
    final audio = appContainer?.read(audioServiceProvider);
    final songs = appContainer?.read(allSongsProvider).valueOrNull ?? const <Song>[];
    if (audio == null) return;
    final byPath = {for (final s in songs) s.filePath: s};
    final reel = [for (final m in moments) if (byPath[m.path] != null) (m, byPath[m.path]!)];
    if (reel.isEmpty) return;
    final token = ++_token;
    running.value = true;
    Moments.paused++;
    final h = audio.handler;
    try {
      // Each song once in the queue; moments of the same song follow each other.
      final list = <Song>[];
      for (final r in reel) {
        if (!list.any((s) => s.filePath == r.$2.filePath)) list.add(r.$2);
      }
      reel.sort((a, b) => list.indexWhere((s) => s.filePath == a.$2.filePath)
          .compareTo(list.indexWhere((s) => s.filePath == b.$2.filePath)));
      for (var i = 0; i < reel.length; i++) {
        final (m, song) = reel[i];
        if (token != _token) return;
        await h.setFade(0);
        if (i == 0) {
          await audio.playSong(song, fromList: list);
        } else if (audio.currentSong?.filePath != song.filePath) {
          final qi = list.indexWhere((s) => s.filePath == song.filePath);
          await h.skipToQueueItem(qi);
        }
        // Wait until it's loaded, then jump to the moment.
        for (var w = 0; w < 30 && (audio.currentSong?.filePath != song.filePath || audio.duration == Duration.zero); w++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await h.seekQuiet(m.start);
        if (!audio.isPlaying) await audio.play();
        await h.fadeLevel(0, 1, const Duration(milliseconds: 900));
        final end = DateTime.now().add(m.length - const Duration(milliseconds: 1800));
        while (DateTime.now().isBefore(end)) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          // You took over (other song, paused): the reel stops.
          if (token != _token || audio.currentSong?.filePath != song.filePath || !audio.isPlaying) return;
        }
        await h.fadeLevel(1, 0, const Duration(milliseconds: 900));
      }
      await audio.pause();
    } finally {
      if (token == _token) {
        running.value = false;
        Moments.paused--;
        await h.setFade(1);
      }
    }
  }

  static Future<void> stop() async {
    if (!running.value) return;
    _token++;
    running.value = false;
    Moments.paused--;
    final audio = appContainer?.read(audioServiceProvider);
    await audio?.handler.setFade(1);
  }
}

/// Soft glow on the seek bar where your moments are.
class MomentsGlow extends StatelessWidget {
  final Song? song;
  final Duration duration;
  const MomentsGlow({super.key, required this.song, required this.duration});

  @override
  Widget build(BuildContext context) {
    final s = song;
    if (s == null || duration.inMilliseconds <= 0 || !AppFeatures.isOn(Feature.moments)) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<int>(
      valueListenable: Moments.store.changes,
      builder: (_, __, ___) {
        final bins = Moments.binsOf(s.filePath);
        if (bins.isEmpty) return const SizedBox.shrink();
        return IgnorePointer(
          child: CustomPaint(painter: _GlowPainter(bins, duration.inMilliseconds), size: const Size(double.infinity, 28)),
        );
      },
    );
  }
}

class _GlowPainter extends CustomPainter {
  final Map<int, int> bins;
  final int durationMs;
  _GlowPainter(this.bins, this.durationMs);

  @override
  void paint(Canvas canvas, Size size) {
    final maxPts = bins.values.fold<int>(1, math.max);
    // The slider's track is inset by the thumb overlay radius.
    const inset = 14.0;
    final w = size.width - inset * 2;
    for (final e in bins.entries) {
      if (e.value < 1) continue;
      final a = (e.value / maxPts).clamp(0.25, 1.0);
      final x0 = inset + w * (e.key * Moments.binMs / durationMs).clamp(0.0, 1.0);
      final x1 = inset + w * (((e.key + 1) * Moments.binMs) / durationMs).clamp(0.0, 1.0);
      final r = Rect.fromLTRB(x0, size.height / 2 - 5, math.max(x1, x0 + 3), size.height / 2 + 5);
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(5)),
        Paint()
          ..color = AppColors.accent.withValues(alpha: 0.55 * a)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
    }
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.bins != bins || old.durationMs != durationMs;
}

/// Long-press on the seek bar: mark this moment.
Future<void> markMomentNow(BuildContext context, Song song, Duration at) async {
  if (!AppFeatures.isOn(Feature.moments)) return;
  await HapticFeedback.mediumImpact();
  await Moments.mark(song, at);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('Moment marked at ${DurationFormatter.format(at)}'), duration: const Duration(seconds: 2)),
  );
}

/// Song menu → Your moments.
Future<void> showMomentsSheet(BuildContext context, Song song) async {
  await Moments.store.load();
  if (!context.mounted) return;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    builder: (ctx) => ValueListenableBuilder<int>(
      valueListenable: Moments.store.changes,
      builder: (_, __, ___) {
        final mine = Moments.of(song.filePath, minPoints: 1);
        final top = Moments.top();
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.auto_awesome_rounded, color: AppColors.accent),
                const SizedBox(width: 10),
                Expanded(child: Text('Your moments', style: AppTextStyles.headingSmall)),
              ]),
              const SizedBox(height: 6),
              Text(
                'The parts you go back to glow on the seek bar. Long-press the seek bar to mark one yourself. '
                'Kept only on your phone.',
                style: AppTextStyles.bodySmallSecondary,
              ),
              const SizedBox(height: 12),
              if (mine.isEmpty)
                Text('No moments in this song yet.', style: AppTextStyles.bodyMediumSecondary)
              else
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final m in mine)
                    ActionChip(
                      avatar: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(DurationFormatter.format(m.start)),
                      onPressed: () {
                        Navigator.pop(ctx);
                        appContainer?.read(audioServiceProvider).seek(m.start);
                      },
                    ),
                ]),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: top.isEmpty
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          unawaited(MomentsReel.play(context, top));
                        },
                  icon: const Icon(Icons.movie_filter_rounded),
                  label: Text(top.isEmpty ? 'Play my moments (none yet)' : 'Play my moments (${top.length})'),
                ),
              ),
              Row(children: [
                if (mine.isNotEmpty)
                  TextButton(onPressed: () => Moments.clear(song.filePath), child: const Text('Clear this song')),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: ctx,
                      builder: (d) => AlertDialog(
                        title: const Text('Clear all moments?'),
                        content: const Text('Every song forgets which parts you went back to.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
                          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Clear')),
                        ],
                      ),
                    );
                    if (ok == true) await Moments.clear();
                  },
                  child: const Text('Clear history'),
                ),
              ]),
            ]),
          ),
        );
      },
    ),
  );
}
