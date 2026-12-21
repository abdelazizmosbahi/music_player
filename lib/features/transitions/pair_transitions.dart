import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../services/audio_handler.dart';
import '../../services/song_store.dart';

/// Your own transitions: for one pair of songs, where the first leaves,
/// where the second comes in, and the style. Used whenever that pair plays
/// in that order.
class PairTransitions {
  static final store = SongStore('transitions');

  static Future<void> start() async {
    await store.load();
    LocalWaveAudioHandler.pairRule = (from, to) => AppFeatures.isOn(Feature.pairTransitions) ? of(from, to) : null;
  }

  /// {"<to path>": {"o": outMs, "i": inMs, "s": "crossfade", "l": seconds}}
  static PairTransition? of(Song from, Song to) {
    final m = (store[from.filePath] as Map?)?[to.filePath];
    if (m is! Map) return null;
    return PairTransition(
      out: Duration(milliseconds: (m['o'] as num?)?.toInt() ?? 0),
      inAt: Duration(milliseconds: (m['i'] as num?)?.toInt() ?? 0),
      style: TransitionStyle.values.firstWhere((s) => s.name == m['s'], orElse: () => TransitionStyle.crossfade),
      seconds: (m['l'] as num?)?.toDouble() ?? 4,
    );
  }

  static Future<void> save(Song from, Song to, PairTransition? t) async {
    await store.load();
    final m = Map<String, dynamic>.from((store[from.filePath] as Map?) ?? const {});
    if (t == null) {
      m.remove(to.filePath);
    } else {
      m[to.filePath] = {'o': t.out.inMilliseconds, 'i': t.inAt.inMilliseconds, 's': t.style.name, 'l': t.seconds};
    }
    await store.put(from.filePath, m.isEmpty ? null : m);
  }
}

/// Styles offered for a pair ("Surprise me" makes no sense for a set one).
const _styles = [
  TransitionStyle.crossfade,
  TransitionStyle.djMix,
  TransitionStyle.riser,
  TransitionStyle.tapeStop,
  TransitionStyle.chop,
];

Future<void> showPairTransitionSheet(BuildContext context, WidgetRef ref) async {
  final audio = ref.read(audioServiceProvider);
  final from = audio.currentSong;
  final to = audio.upNext;
  if (from == null || to == null) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Queue a next song first, then set how this one goes into it')));
    return;
  }
  await PairTransitions.store.load();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (_) => _PairSheet(from: from, to: to),
  );
}

/// Same editor for any two songs (concert setlists).
Future<void> showPairTransitionSheetFor(BuildContext context, Song from, Song to) async {
  await PairTransitions.store.load();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (_) => _PairSheet(from: from, to: to),
  );
}

class _PairSheet extends ConsumerStatefulWidget {
  final Song from, to;
  const _PairSheet({required this.from, required this.to});
  @override
  ConsumerState<_PairSheet> createState() => _PairSheetState();
}

class _PairSheetState extends ConsumerState<_PairSheet> {
  late final PairTransition? _saved = PairTransitions.of(widget.from, widget.to);
  late double _out = _clampOut((_saved?.out ?? widget.from.duration).inMilliseconds / 1000);
  late double _in = ((_saved?.inAt ?? Duration.zero).inMilliseconds / 1000).clamp(0, _inMax);
  late TransitionStyle _style = _saved?.style ?? TransitionStyle.crossfade;
  late double _len = _saved?.seconds ?? 4;

  double get _outMax => widget.from.duration.inMilliseconds / 1000;
  double get _inMax => (widget.to.duration.inMilliseconds / 1000 - 5).clamp(0, double.infinity).toDouble();
  double _clampOut(double v) => v.clamp(_len, _outMax).toDouble();

  static String _t(double s) => '${s ~/ 60}:${(s % 60).floor().toString().padLeft(2, '0')}';

  PairTransition get _rule => PairTransition(
        out: Duration(milliseconds: (_out * 1000).round()),
        inAt: Duration(milliseconds: (_in * 1000).round()),
        style: _style,
        seconds: _len,
      );

  Future<void> _save() async {
    await PairTransitions.save(widget.from, widget.to, _rule);
    ref.read(audioServiceProvider).handler.refreshPairRule();
  }

  /// Saves, then jumps to a few seconds before the first song leaves, so you
  /// hear the real transition.
  Future<void> _preview() async {
    await _save();
    final audio = ref.read(audioServiceProvider);
    final at = Duration(milliseconds: ((_out - _len - 4).clamp(0, _outMax) * 1000).round());
    await audio.handler.seekQuiet(at);
    if (!audio.isPlaying) await audio.play();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Row(children: [
          Icon(Icons.merge_type_rounded, color: AppColors.accent),
          SizedBox(width: 10),
          Text('Your transition', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 4),
        Text('"${widget.from.title}" → "${widget.to.title}". Used every time these two play in this order.',
            style: const TextStyle(color: Colors.white60)),
        const SizedBox(height: 16),
        Text('First song leaves at ${_t(_out)}', style: const TextStyle(fontWeight: FontWeight.w600)),
        Slider(
          value: _out,
          min: _len.clamp(0, _outMax).toDouble(),
          max: _outMax,
          onChanged: (v) => setState(() => _out = v),
        ),
        Text('Second song comes in at ${_t(_in)}', style: const TextStyle(fontWeight: FontWeight.w600)),
        Slider(value: _in, min: 0, max: _inMax <= 0 ? 1 : _inMax, onChanged: (v) => setState(() => _in = v)),
        const SizedBox(height: 4),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final s in _styles)
            ChoiceChip(label: Text(s.label), selected: _style == s, onSelected: (_) => setState(() => _style = s)),
        ]),
        const SizedBox(height: 8),
        Text('Blend length ${_len.toStringAsFixed(1)} s', style: const TextStyle(fontWeight: FontWeight.w600)),
        Slider(
          value: _len,
          min: 0.5,
          max: 12,
          divisions: 23,
          onChanged: (v) => setState(() {
            _len = v;
            _out = _clampOut(_out);
          }),
        ),
        const SizedBox(height: 8),
        Row(children: [
          if (_saved != null)
            TextButton(
              onPressed: () async {
                await PairTransitions.save(widget.from, widget.to, null);
                ref.read(audioServiceProvider).handler.refreshPairRule();
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('Remove'),
            ),
          const Spacer(),
          OutlinedButton.icon(onPressed: _preview, icon: const Icon(Icons.play_arrow_rounded), label: const Text('Preview')),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: () async {
              await _save();
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Save'),
          ),
        ]),
      ]),
    );
  }
}
