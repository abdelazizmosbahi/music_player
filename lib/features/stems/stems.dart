import 'package:path_provider/path_provider.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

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
    if (l.contains('back')) return Icons.groups_rounded;
    if (l.contains('vocal') || l.contains('voice')) return Icons.mic_rounded;
    if (l.contains('drum') || l.contains('perc')) return Icons.album_rounded;
    if (l.contains('bass')) return Icons.speaker_rounded;
    if (l.contains('piano') || l.contains('key')) return Icons.piano_rounded;
    if (l.contains('guitar') || l.contains('acoustic')) return Icons.music_note_rounded;
    if (l.contains('synth')) return Icons.waves_rounded;
    if (l.contains('fx') || l.contains('extra')) return Icons.auto_awesome_rounded;
    return Icons.graphic_eq_rounded;
  }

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

  /// "backingvocals2" → "Backing vocals 2".
  static String label(String raw) {
    var s = raw.toLowerCase().replaceAll(RegExp(r'[_\-]+'), ' ').trim();
    s = s.replaceAllMapped(RegExp(r'(backing|synth|lead)(vocals?|bass)'), (m) => '${m[1]} ${m[2]}');
    s = s.replaceAllMapped(RegExp(r'([a-z])(\d+)$'), (m) => '${m[1]} ${m[2]}');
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

class _StemsScreenState extends State<StemsScreen> {
  List<Stem> _stems = const [];
  List<AudioPlayer> _players = const [];
  List<bool> _on = const [];
  String? _preparing;
  int? _solo;
  bool _ready = false, _playing = false;
  String? _error;
  Duration _pos = Duration.zero, _len = Duration.zero;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Many parts (I'll Show You has 24) are too many to play at once and
  /// to tap: they are mixed into a few groups, once, and kept in the cache.
  static const _maxParts = 6;

  Future<List<Stem>> _groups(List<Stem> all) async {
    if (all.length <= _maxParts) return all;
    final by = <String, List<Stem>>{};
    for (final s in all) {
      (by[Stem.groupOf(s.label)] ??= []).add(s);
    }
    const order = ['Vocals', 'Backing vocals', 'Drums', 'Bass', 'Keys & synths', 'Guitar', 'FX'];
    final dir = Directory('${(await getApplicationCacheDirectory()).path}/stems_mix/${widget.dir.hashCode.toUnsigned(32)}');
    await dir.create(recursive: true);
    final out = <Stem>[];
    var n = 0;
    for (final g in order.where(by.containsKey)) {
      final parts = by[g]!;
      if (parts.length == 1) {
        out.add(Stem(parts.single.path, g, [parts.single.label]));
        continue;
      }
      // FLAC at the fastest level: no lossy encode, so mixing is quick.
      final file = File('${dir.path}/${g.replaceAll(RegExp(r'[^A-Za-z]'), '')}.flac');
      if (mounted) setState(() => _preparing = 'Mixing ${g.toLowerCase()} (${++n})…');
      if (!file.existsSync()) {
        final tmp = File('${file.path}.tmp.flac');
        final s = await FFmpegKit.executeWithArguments([
          '-y',
          for (final p in parts) ...['-i', p.path],
          '-filter_complex', 'amix=inputs=${parts.length}:normalize=0:duration=longest',
          '-c:a', 'flac', '-compression_level', '0',
          tmp.path,
        ]);
        if (!ReturnCode.isSuccess(await s.getReturnCode()) || !tmp.existsSync()) {
          throw "Couldn't mix the ${g.toLowerCase()}";
        }
        await tmp.rename(file.path);
      }
      out.add(Stem(file.path, g, [for (final p in parts) p.label]));
    }
    return out;
  }

  Future<void> _load() async {
    try {
      final stems = await _groups(Stems.list(widget.dir));
      if (!mounted) return;
      setState(() {
        _preparing = null;
        _stems = stems;
        _players = [for (final _ in stems) AudioPlayer()];
        _on = [for (final _ in stems) true];
      });
      final lens = await Future.wait([
        for (var i = 0; i < _stems.length; i++) _players[i].setFilePath(_stems[i].path, initialPosition: widget.startAt),
      ]);
      _len = lens.whereType<Duration>().fold(Duration.zero, (a, b) => b > a ? b : a);
      if (!mounted) return;
      setState(() => _ready = true);
      await _play();
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) => _sync());
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// All parts start together.
  Future<void> _play() async {
    final at = _players.first.position;
    await Future.wait([for (final p in _players) p.seek(at)]);
    for (final p in _players) {
      unawaited(p.play());
    }
    setState(() => _playing = true);
  }

  Future<void> _pause() async {
    await Future.wait([for (final p in _players) p.pause()]);
    setState(() => _playing = false);
  }

  Future<void> _seek(Duration d) async {
    final wasPlaying = _playing;
    await Future.wait([for (final p in _players) p.pause()]);
    await Future.wait([for (final p in _players) p.seek(d)]);
    setState(() => _pos = d);
    if (wasPlaying) await _play();
  }

  int _drifts = 0;

  /// Parts that drift away from the first one are put back in step.
  void _sync() {
    if (!mounted) return;
    final lead = _players.first.position;
    setState(() => _pos = lead);
    if (!_playing) return;
    if (_players.first.processingState == ProcessingState.completed) {
      _pause();
      return;
    }
    if (++_drifts % 16 != 0) return; // every 4 s
    // Only a real drift is put right: every seek while playing is heard.
    for (final p in _players.skip(1)) {
      if ((p.position - lead).inMilliseconds.abs() > 150) p.seek(_players.first.position);
    }
  }

  bool _audible(int i) => _solo == null ? _on[i] : _solo == i;

  void _apply() {
    for (var i = 0; i < _players.length; i++) {
      _players[i].setVolume(_audible(i) ? 1 : 0);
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
    for (final p in _players) {
      p.dispose();
    }
    super.dispose();
  }

  String _t(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final size = min(MediaQuery.of(context).size.width - 32, 380.0);
    final hasVocals = _stems.any((s) => s.isVocal) && _stems.any((s) => !s.isVocal);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_players.isEmpty ? null : _players.first.position);
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          title: Text('${widget.song.title} · stems', maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        body: _error != null
            ? Center(child: Text("Couldn't open the stems: $_error", textAlign: TextAlign.center))
            : _preparing != null || (!_ready && _stems.isEmpty)
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const CircularProgressIndicator(color: AppColors.accent),
                  const SizedBox(height: 12),
                  Text(_preparing ?? 'Opening the stems…'),
                  if (_preparing != null)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text('Only the first time', style: TextStyle(color: Colors.white54, fontSize: 12)),
                    ),
                ]),
              )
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
                          AlbumArtPlaceholder(size: size * 0.46, title: widget.song.title, songId: int.tryParse(widget.song.id), borderRadius: BorderRadius.circular(size)),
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
                // Grouped: what each slice holds.
                if (_stems.any((s) => s.parts.length > 1))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
                    child: Text(
                        [for (final s in _stems) if (s.parts.length > 1) '${s.label}: ${s.parts.join(', ')}'].join('\n'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white38, fontSize: 11, height: 1.4)),
                  ),
                const SizedBox(height: 12),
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
                const SizedBox(height: 12),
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
              ]),
      ),
    );
  }
}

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
    if (r < outer * 0.5 || r > outer) return null;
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
      final sweep = 2 * pi / stems.length;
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
          Positioned.fill(child: CustomPaint(painter: _RingPainter(stems.length, audible, solo))),
          for (var i = 0; i < stems.length; i++)
            Builder(builder: (_) {
              final a = -pi / 2 + sweep * (i + 0.5);
              final r = outer * 0.75;
              final on = audible(i);
              return Positioned(
                left: outer + r * cos(a) - 40,
                top: outer + r * sin(a) - 24,
                width: 80,
                height: 48,
                child: IgnorePointer(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(stems[i].icon, size: 20, color: on ? Colors.black : Colors.white38),
                    Text(stems[i].label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: on ? Colors.black : Colors.white38)),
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
  final bool Function(int) audible;
  final int? solo;
  _RingPainter(this.n, this.audible, this.solo);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final outer = size.width / 2, inner = outer * 0.5;
    final sweep = 2 * pi / n;
    const gap = 0.025;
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
                ? (solo == i ? Colors.white : AppColors.accent)
                : Colors.white.withValues(alpha: 0.08));
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => true;
}
