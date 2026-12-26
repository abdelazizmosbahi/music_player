import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/utils/duration_formatter.dart';
import '../../shared_widgets/album_art_display.dart';
import '../stems/stems.dart';
import '../stems/stems_player.dart';

/// The lock screen while stems play: the same ring as the stems page
/// (tap a part to mute it, hold to hear it alone), presets, repeat, seek,
/// and ⏮ ⏭ for each part alone in turn.
class LockStemsView extends StatelessWidget {
  const LockStemsView({super.key});

  @override
  Widget build(BuildContext context) {
    final p = StemsPlayer.instance;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final song = p.song;
        final stems = p.stems;
        final w = MediaQuery.of(context).size.width;
        final size = min(w - 40, 340.0);
        final hasVocals = stems.any((s) => s.isVocal) && stems.any((s) => !s.isVocal);
        final max = p.len.inMilliseconds.toDouble();
        final pos = p.position;
        return Column(children: [
          Text('${song?.title ?? ''} · stems',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text('${p.stateLabel}${p.repeat ? ' · repeat' : ''}', style: const TextStyle(color: Colors.white70)),
          Expanded(
            child: Center(
              child: SizedBox.square(
                dimension: size,
                child: StemRing(
                  stems: stems,
                  audible: p.audible,
                  solo: p.solo,
                  onTap: p.toggle,
                  onLongPress: p.soloIt,
                  center: AlbumArtDisplay(
                    songId: int.tryParse(song?.id ?? ''),
                    title: song?.title ?? '',
                    size: size * 0.46,
                    borderRadius: size,
                    showShadow: false,
                  ),
                ),
              ),
            ),
          ),
          Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 6, children: [
            ActionChip(label: const Text('Everything'), onPressed: p.everything, visualDensity: VisualDensity.compact),
            if (hasVocals) ...[
              ActionChip(label: const Text('No vocals'), onPressed: () => p.preset(false), visualDensity: VisualDensity.compact),
              ActionChip(label: const Text('Vocals only'), onPressed: () => p.preset(true), visualDensity: VisualDensity.compact),
            ],
            FilterChip(
              avatar: Icon(p.repeat ? Icons.repeat_one_rounded : Icons.repeat_rounded, size: 16),
              label: const Text('Repeat'),
              selected: p.repeat,
              showCheckmark: false,
              onSelected: p.setRepeat,
              visualDensity: VisualDensity.compact,
            ),
          ]),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(children: [
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                  overlayShape: SliderComponentShape.noOverlay,
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                ),
                child: Slider(
                  value: max <= 0 ? 0 : pos.inMilliseconds.clamp(0, max).toDouble(),
                  max: max <= 0 ? 1 : max,
                  onChanged: max <= 0 ? null : (v) => p.seek(Duration(milliseconds: v.round())),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Text(DurationFormatter.format(pos), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  const Spacer(),
                  Text(DurationFormatter.format(p.len), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                ]),
              ),
              const SizedBox(height: 10),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton(
                  iconSize: 40,
                  tooltip: 'Previous part alone',
                  onPressed: p.previous,
                  icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
                ),
                const SizedBox(width: 20),
                GestureDetector(
                  onTap: p.playing ? p.pause : p.play,
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                    child: Icon(p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.black, size: 40),
                  ),
                ),
                const SizedBox(width: 20),
                IconButton(
                  iconSize: 40,
                  tooltip: 'Next part alone',
                  onPressed: p.next,
                  icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
                ),
              ]),
            ]),
          ),
        ]);
      },
    );
  }
}
