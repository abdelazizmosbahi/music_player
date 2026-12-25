import 'package:flutter/foundation.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../shared_widgets/album_art_placeholder.dart';

/// One part of a song (vocals, drums, bass…), or a group of parts mixed
/// into one file ([parts] = the files in it).
class Stem {
  final String path;
  final String label;
  final List<String> parts;
  const Stem(this.path, this.label, [this.parts = const []]);

  /// "Drums" for kick, snare, hat, toms, cymbals…
  static String groupOf(String label) {
    final l = label.toLowerCase().replaceAll(' ', '');
    if (RegExp(r'back|bgv|harmon|adlib|choir|ohh|ooh').hasMatch(l)) return 'Backing vocals';
    if (RegExp(r'vocal|vox|voice|lead').hasMatch(l) && !l.contains('synthlead')) return 'Vocals';
    if (RegExp(r'drum|kick|snare|hat|tom|cymbal|crash|ride|perc|tamb|clap|shaker|808').hasMatch(l)) return 'Drums';
    if (l.contains('bass')) return 'Bass';
    if (RegExp(r'guitar|acoustic').hasMatch(l)) return 'Guitar';
    if (RegExp(r'piano|key|synth|pad|pluck|organ|string|chord|lead').hasMatch(l)) return 'Keys & synths';
    return 'FX';
  }

  IconData get icon {
    final l = label.toLowerCase();
    if (l.contains('synth')) return Icons.waves_rounded;
    if (l.contains('noise') || l.contains('woosh') || l.contains('whoosh')) return Icons.air_rounded;
    return switch (groupOf(label)) {
      'Vocals' => Icons.mic_rounded,
      'Backing vocals' => Icons.groups_rounded,
      'Drums' => Icons.album_rounded,
      'Bass' => Icons.speaker_rounded,
      'Keys & synths' => Icons.piano_rounded,
      'Guitar' => Icons.music_note_rounded,
      _ => Icons.auto_awesome_rounded,
    };
  }

  /// Each kind of part its own colour on the ring.
  Color get color => switch (groupOf(label)) {
        'Vocals' => const Color(0xFF1ED760),
        'Backing vocals' => const Color(0xFF9BE89F),
        'Drums' => const Color(0xFFFFA24C),
        'Bass' => const Color(0xFF5AA9FF),
        'Keys & synths' => const Color(0xFFC08BFF),
        'Guitar' => const Color(0xFFFFD45C),
        _ => const Color(0xFF4FD8D0),
      };

  bool get isVocal => label.toLowerCase().contains('vocal');
}

/// Stems live in folders named after the song inside a STEMS folder
/// (BIEBS/STEMS/Ghost/…). They are kept out of the library and play from
/// their song.
class Stems {
  static const _audio = {'.mp3', '.wav', '.flac', '.m4a', '.aac', '.ogg', '.opus'};

  /// song key → folder.
  static Map<String, String> _folders = {};

  /// Where the stem folders are (the files are left out of the library).
  static void setFiles(List<String> paths) {
    _folders = {
      for (final p in paths)
        if (p.lastIndexOf('/') > 0) key(p.substring(0, p.lastIndexOf('/')).split('/').last): p.substring(0, p.lastIndexOf('/')),
    };
  }

  /// "What Do You Mean? (Acoustic Version)" → "what do you mean acoustic version".
  static String key(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'\s(feat|ft)\.?\s.*$'), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  static String? folderOf(Song s) => AppFeatures.isOn(Feature.stems) ? _folders[key(s.title)] : null;

  /// The parts in [dir], without the full mix.
  static List<Stem> list(String dir) {
    final files = Directory(dir)
        .listSync()
        .whereType<File>()
        .map((f) => f.path)
        .where((p) => _audio.contains(_ext(p)))
        // The whole song ("_allinit_mix") isn't a part.
        .where((p) => !RegExp(r'(^|[\s_\-])mix$', caseSensitive: false).hasMatch(_name(p)))
        .toList()
      ..sort();
    // Shared start of the names ("allinit_", "Ghost ") is the song, not the part.
    final names = [for (final p in files) _name(p)];
    final prefix = _commonPrefix(names);
    final out = <Stem>[];
    for (var i = 0; i < files.length; i++) {
      var n = names[i].substring(prefix.length).replaceAll(RegExp(r'^[\s_\-]+'), '');
      if (n.isEmpty) n = names[i];
      out.add(Stem(files[i], label(n)));
    }
    return out;
  }

  static String _ext(String p) {
    final d = p.lastIndexOf('.');
    return d < 0 ? '' : p.substring(d).toLowerCase();
  }

  static String _name(String p) {
    final n = p.split(RegExp(r'[/\\]')).last;
    final d = n.lastIndexOf('.');
    return d > 0 ? n.substring(0, d) : n;
  }

  static String _commonPrefix(List<String> names) {
    if (names.length < 2) return '';
    var p = names.first;
    for (final n in names.skip(1)) {
      var i = 0;
      while (i < p.length && i < n.length && p[i].toLowerCase() == n[i].toLowerCase()) {
        i++;
      }
      p = p.substring(0, i);
    }
    // Cut at a separator, so "vocals"/"vocals2" keep their whole word.
    final cut = p.lastIndexOf(RegExp(r'[\s_\-]'));
    return cut < 0 ? '' : p.substring(0, cut + 1);
  }

  /// "backingvocals2" → "Backing vocals 2", "JBLeadVocals1" → "JB lead vocals 1".
  static String label(String raw) {
    // Words joined in capitals: split them, keep "JB" as it is.
    raw = raw
        .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
        .replaceAllMapped(RegExp(r'([A-Z]+)([A-Z][a-z])'), (m) => '${m[1]} ${m[2]}')
        .replaceAllMapped(RegExp(r'([A-Za-z])(\d)'), (m) => '${m[1]} ${m[2]}');
    final keepCaps = {for (final w in raw.split(RegExp(r'[\s_\-]+'))) if (w.length > 1 && w.length <= 3 && w == w.toUpperCase() && RegExp(r'[A-Z]').hasMatch(w)) w.toLowerCase(): w};
    var s = raw.toLowerCase().replaceAll(RegExp(r'[_\-]+'), ' ').trim();
    s = s.replaceAllMapped(RegExp(r'(backing|synth|lead)(vocals?|bass)'), (m) => '${m[1]} ${m[2]}');
    s = s.replaceAllMapped(RegExp(r'([a-z])(\d+)$'), (m) => '${m[1]} ${m[2]}');
    s = s.split(' ').map((w) => keepCaps[w] ?? w).join(' ');
    return s.isEmpty ? raw : s[0].toUpperCase() + s.substring(1);
  }
}

/// "Stems" chip under the song title when the song has them.
class StemsButton extends ConsumerWidget {
  final Song song;
  const StemsButton({super.key, required this.song});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featureProvider(Feature.stems))) return const SizedBox.shrink();
    ref.watch(allSongsProvider); // the stem folders are found with the library
    final dir = Stems.folderOf(song);
    if (dir == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ActionChip(
        avatar: const Icon(Icons.donut_large_rounded, size: 18, color: AppColors.accent),
        label: const Text('Stems'),
        onPressed: () => openStems(context, ref, song, dir),
      ),
    );
  }
}

Future<void> openStems(BuildContext context, WidgetRef ref, Song song, String dir) async {
  final audio = ref.read(audioServiceProvider);
  final wasPlaying = audio.isPlaying;
  final at = audio.position;
  await audio.pause();
  if (!context.mounted) return;
  final end = await Navigator.of(context).push<Duration>(
      MaterialPageRoute(builder: (_) => StemsScreen(song: song, dir: dir, startAt: at)));
  // Back to the song where the stems were.
  if (end != null && audio.currentSong?.id == song.id) {
    await audio.seek(end);
    if (wasPlaying) await audio.play();
  }
}

class StemsScreen extends StatefulWidget {
  final Song song;
  final String dir;
  final Duration startAt;
  const StemsScreen({super.key, required this.song, required this.dir, this.startAt = Duration.zero});

  @override
  State<StemsScreen> createState() => _StemsScreenState();
}

/// Every part plays in one audio engine (SoLoud), streamed from the files
/// and started together in the same instant: no drift to correct, no
/// pile of players fighting each other (24 parts stuttered that way).
class _StemsScreenState extends State<StemsScreen> {
  final _sl = SoLoud.instance;
  late final List<Stem> _stems = _ordered(Stems.list(widget.dir));
  late final List<bool> _on = [for (final _ in _stems) true];
  final _sources = <AudioSource>[];
  final _voices = <SoundHandle>[];
  SoundHandle? _group;
  int? _solo;
  bool _ready = false, _playing = false;
  String? _error;
  Duration _pos = Duration.zero, _len = Duration.zero;
  Timer? _tick;

  /// Parts of a kind side by side (vocals, drums, bass…).
  static List<Stem> _ordered(List<Stem> all) {
    const order = ['Vocals', 'Backing vocals', 'Drums', 'Bass', 'Keys & synths', 'Guitar', 'FX'];
    return [...all]..sort((a, b) {
        final g = order.indexOf(Stem.groupOf(a.label)) - order.indexOf(Stem.groupOf(b.label));
        return g != 0 ? g : a.label.compareTo(b.label);
      });
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final sw = Stopwatch()..start();
      if (!_sl.isInitialized) await _sl.init();
      // 16 sounds at once by default: songs have up to 24+ parts.
      if (_sl.getMaxActiveVoiceCount() < _stems.length + 4) _sl.setMaxActiveVoiceCount(min(255, _stems.length + 8));
      debugPrint('[Stems] init ${sw.elapsedMilliseconds}ms');
      // Streamed from disk: opens at once, whatever the size.
      final loaded = await Future.wait([for (final s in _stems) _sl.loadFile(s.path, mode: LoadMode.disk)]);
      debugPrint('[Stems] loaded ${loaded.length} ${sw.elapsedMilliseconds}ms');
      _sources.addAll(loaded);
      for (final src in loaded) {
        _voices.add(_sl.play(src, paused: true));
        final l = _sl.getLength(src);
        if (l > _len) _len = l;
      }
      debugPrint('[Stems] voices ${sw.elapsedMilliseconds}ms len $_len');
      _group = _sl.createVoiceGroup();
      _sl.addVoicesToGroup(_group!, _voices);
      debugPrint('[Stems] group ${sw.elapsedMilliseconds}ms');
      if (widget.startAt > Duration.zero) {
        for (var i = 0; i < _voices.length; i++) {
          try {
            await _sl.seek(_voices[i], widget.startAt);
          } catch (e) {
            debugPrint('[Stems] seek ${_stems[i].label} valid=${_sl.getIsValidVoiceHandle(_voices[i])} len=${_sl.getLength(_sources[i])} paused=${_sl.getPause(_voices[i])}: $e');
          }
        }
      }
      debugPrint('[Stems] seek ${sw.elapsedMilliseconds}ms');
      if (!mounted) return;
      setState(() => _ready = true);
      _play();
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) => _update());
    } catch (e, st) {
      debugPrint('[Stems] failed: $e\n$st');
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _play() {
    if (_group == null) return;
    _sl.setPause(_group!, false); // every part in the same instant
    setState(() => _playing = true);
  }

  void _pause() {
    if (_group == null) return;
    _sl.setPause(_group!, true);
    setState(() => _playing = false);
  }

  Future<void> _seek(Duration d) async {
    final was = _playing;
    if (_group != null) _sl.setPause(_group!, true);
    await Future.wait([for (final v in _voices) _sl.seek(v, d)]);
    setState(() => _pos = d);
    if (was) _play();
  }

  void _update() {
    if (!mounted || _voices.isEmpty) return;
    final v = _voices.first;
    if (!_sl.getIsValidVoiceHandle(v)) {
      setState(() => _playing = false);
      return;
    }
    final p = _sl.getPosition(v);
    setState(() => _pos = p);
    if (_playing && _len > Duration.zero && p >= _len - const Duration(milliseconds: 300)) {
      _pause();
      _seek(Duration.zero);
    }
  }

  bool _audible(int i) => _solo == null ? _on[i] : _solo == i;

  void _apply() {
    for (var i = 0; i < _voices.length; i++) {
      // A short fade: no click when a part comes in or goes out.
      _sl.fadeVolume(_voices[i], _audible(i) ? 1 : 0, const Duration(milliseconds: 40));
    }
    setState(() {});
  }

  void _toggle(int i) {
    if (_solo != null) {
      _solo = null;
    } else {
      _on[i] = !_on[i];
    }
    _apply();
  }

  void _soloIt(int i) {
    _solo = _solo == i ? null : i;
    _apply();
  }

  /// Karaoke and a cappella in one tap.
  void _preset(bool vocals) {
    _solo = null;
    for (var i = 0; i < _stems.length; i++) {
      _on[i] = _stems[i].isVocal == vocals;
    }
    _apply();
  }

  @override
  void dispose() {
    _tick?.cancel();
    final sl = _sl;
    final voices = [..._voices], sources = [..._sources], group = _group;
    () async {
      try {
        for (final v in voices) {
          await sl.stop(v);
        }
        if (group != null) sl.destroyVoiceGroup(group);
        for (final s in sources) {
          await sl.disposeSource(s);
        }
      } catch (_) {}
    }();
    super.dispose();
  }

  String _t(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final size = min(MediaQuery.of(context).size.width - 32, 380.0);
    final hasVocals = _stems.any((s) => s.isVocal) && _stems.any((s) => !s.isVocal);
    final many = _stems.length > 8;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_ready ? _pos : null);
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          title: Text('${widget.song.title} · ${_stems.length} stems', maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        body: _error != null
            ? Center(child: Text("Couldn't open the stems: $_error", textAlign: TextAlign.center))
            : _stems.isEmpty
            ? const Center(child: Text('No audio files in this stems folder'))
            : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                Center(
                  child: SizedBox.square(
                    dimension: size,
                    child: _StemRing(
                      stems: _stems,
                      audible: _audible,
                      solo: _solo,
                      onTap: _toggle,
                      onLongPress: _soloIt,
                      center: GestureDetector(
                        onTap: !_ready ? null : (_playing ? _pause : _play),
                        child: Stack(alignment: Alignment.center, children: [
                          AlbumArtPlaceholder(
                              size: size * 0.46,
                              title: widget.song.title,
                              songId: int.tryParse(widget.song.id),
                              borderRadius: BorderRadius.circular(size)),
                          Container(
                            width: 64,
                            height: 64,
                            decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                            child: _ready
                                ? Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 40)
                                : const Padding(padding: EdgeInsets.all(18), child: CircularProgressIndicator(strokeWidth: 2.5)),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Text('Tap a part to mute it · hold to hear it alone',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.white54, fontSize: 12)),
                const SizedBox(height: 8),
                Slider(
                  value: _pos.inMilliseconds.clamp(0, max(1, _len.inMilliseconds)).toDouble(),
                  max: max(1, _len.inMilliseconds).toDouble(),
                  onChanged: _ready ? (v) => setState(() => _pos = Duration(milliseconds: v.round())) : null,
                  onChangeEnd: _ready ? (v) => _seek(Duration(milliseconds: v.round())) : null,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Text(_t(_pos), style: const TextStyle(color: Colors.white60)),
                    Text(_t(_len), style: const TextStyle(color: Colors.white60)),
                  ]),
                ),
                const SizedBox(height: 10),
                Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                  ActionChip(
                    avatar: const Icon(Icons.all_inclusive_rounded, size: 18),
                    label: const Text('Everything'),
                    onPressed: () {
                      _solo = null;
                      _on.fillRange(0, _on.length, true);
                      _apply();
                    },
                  ),
                  if (hasVocals) ...[
                    ActionChip(avatar: const Icon(Icons.mic_off_rounded, size: 18), label: const Text('No vocals'), onPressed: () => _preset(false)),
                    ActionChip(avatar: const Icon(Icons.mic_rounded, size: 18), label: const Text('Vocals only'), onPressed: () => _preset(true)),
                  ],
                ]),
                // Many parts: every one by its full name too.
                if (many) ...[
                  const SizedBox(height: 16),
                  Wrap(alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: [
                    for (var i = 0; i < _stems.length; i++)
                      GestureDetector(
                        onLongPress: () => _soloIt(i),
                        child: FilterChip(
                          avatar: Icon(_stems[i].icon, size: 16),
                          label: Text(_stems[i].label),
                          selected: _audible(i),
                          showCheckmark: false,
                          selectedColor: _solo == i ? Colors.white : _stems[i].color.withValues(alpha: 0.35),
                          onSelected: (_) => _toggle(i),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                  ]),
                ],
              ]),
      ),
    );
  }
}

/// Where the ring starts and ends (of its half width): the cover is
/// always the same size; with many parts the slices are shorter.
double _inner(int n) => 0.5;
double _outer(int n) => n > 8 ? 0.84 : 1.0;

/// The song as a ring: one slice per part, lit when you hear it.
class _StemRing extends StatelessWidget {
  final List<Stem> stems;
  final bool Function(int) audible;
  final int? solo;
  final void Function(int) onTap, onLongPress;
  final Widget center;
  const _StemRing({required this.stems, required this.audible, required this.solo, required this.onTap, required this.onLongPress, required this.center});

  int? _hit(Offset p, Size size) {
    final c = size.center(Offset.zero);
    final v = p - c;
    final r = v.distance, outer = size.width / 2;
    if (r < outer * _inner(stems.length) || r > outer * _outer(stems.length)) return null;
    // Slice 0 starts at the top, going clockwise.
    var a = atan2(v.dy, v.dx) + pi / 2;
    if (a < 0) a += 2 * pi;
    return (a / (2 * pi / stems.length)).floor() % stems.length;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final size = Size(box.maxWidth, box.maxHeight);
      final outer = size.width / 2;
      final n = stems.length;
      final sweep = 2 * pi / n;
      // Smaller as there are more parts; past 12, icons only (names below).
      final iconSize = n <= 6 ? 20.0 : n <= 12 ? 16.0 : 13.0;
      final fontSize = n <= 6 ? 11.0 : n <= 12 ? 9.0 : 0.0;
      final r = outer * (_outer(n) + _inner(n)) / 2;
      final cell = min(80.0, 2 * pi * r / n);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final i = _hit(d.localPosition, size);
          if (i != null) onTap(i);
        },
        onLongPressStart: (d) {
          final i = _hit(d.localPosition, size);
          if (i != null) onLongPress(i);
        },
        child: Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _RingPainter(stems.length, audible, solo, [for (final s in stems) s.color]))),
          for (var i = 0; i < stems.length; i++)
            Builder(builder: (_) {
              final a = -pi / 2 + sweep * (i + 0.5);
              final on = audible(i);
              return Positioned(
                left: outer + r * cos(a) - cell / 2,
                top: outer + r * sin(a) - 24,
                width: cell,
                height: 48,
                child: IgnorePointer(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(stems[i].icon, size: iconSize, color: on ? Colors.black : Colors.white38),
                    if (fontSize > 0)
                      Text(stems[i].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600, color: on ? Colors.black : Colors.white38)),
                  ]),
                ),
              );
            }),
          Center(child: center),
        ]),
      );
    });
  }
}

class _RingPainter extends CustomPainter {
  final int n;
  final List<Color> colors;
  final bool Function(int) audible;
  final int? solo;
  _RingPainter(this.n, this.audible, this.solo, this.colors);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final half = size.width / 2, outer = half * _outer(n), inner = half * _inner(n);
    final sweep = 2 * pi / n;
    final gap = n > 12 ? 0.012 : 0.025;
    for (var i = 0; i < n; i++) {
      final start = -pi / 2 + sweep * i + gap;
      final path = Path()
        ..arcTo(Rect.fromCircle(center: c, radius: outer), start, sweep - 2 * gap, true)
        ..arcTo(Rect.fromCircle(center: c, radius: inner), start + sweep - 2 * gap, -(sweep - 2 * gap), false)
        ..close();
      canvas.drawPath(
          path,
          Paint()
            ..color = audible(i)
                ? (solo == i ? Colors.white : colors[i])
                : Colors.white.withValues(alpha: 0.08));
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => true;
}
