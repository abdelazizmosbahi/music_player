import 'dart:math';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';

/// One-second challenge: a short clip from your library — guess the song,
/// then (when you own several) the version. Your queue is left alone: the
/// clip plays on its own player and your music resumes when you leave.
class OneSecondChallengeScreen extends ConsumerStatefulWidget {
  const OneSecondChallengeScreen({super.key});
  @override
  ConsumerState<OneSecondChallengeScreen> createState() => _ChallengeState();
}

enum _Stage { loading, guessSong, guessVersion, result }

class _ChallengeState extends ConsumerState<OneSecondChallengeScreen> {
  final _clip = AudioPlayer();
  final _rnd = Random();
  bool _resume = false;
  int _secs = 1;

  List<Song> _pool = const [];
  Song? _answer;
  Duration _start = Duration.zero;
  List<Song> _options = const [];
  List<Song> _versions = const [];
  _Stage _stage = _Stage.loading;
  bool? _right;
  String _resultText = '';
  final _watch = Stopwatch();

  int _streak = 0, _bestStreak = 0, _bestMs = 0;
  SharedPreferences? _p;

  String get _kStreak => 'osc_best_streak_$_secs';
  String get _kMs => 'osc_best_ms_$_secs';

  @override
  void initState() {
    super.initState();
    final main = ref.read(audioServiceProvider);
    _resume = main.isPlaying;
    if (_resume) main.pause();
    _init();
  }

  Future<void> _init() async {
    _p = await SharedPreferences.getInstance();
    _secs = _p!.getInt('osc_secs') ?? 1;
    final List<Song>? all = ref.read(allSongsProvider).valueOrNull ?? await ref.read(allSongsProvider.future);
    _pool = (all ?? const <Song>[]).where((s) => s.duration.inSeconds >= 20).toList();
    _loadBests();
    _next();
  }

  void _loadBests() {
    _bestStreak = _p?.getInt(_kStreak) ?? 0;
    _bestMs = _p?.getInt(_kMs) ?? 0;
  }

  @override
  void dispose() {
    _clip.dispose();
    if (_resume) appContainer?.read(audioServiceProvider).play();
    super.dispose();
  }

  /// Base title used to group versions: "Song (Demo) [V2]" → "song".
  static String _base(Song s) =>
      s.title.toLowerCase().replaceAll(RegExp(r'[\(\[].*?[\)\]]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Mean loudness of the clip in dB (null if FFmpeg can't tell).
  Future<double?> _loudness(Song s, Duration at) async {
    final session = await FFmpegKit.executeWithArguments([
      '-hide_banner', '-nostats', '-ss', (at.inMilliseconds / 1000).toStringAsFixed(2),
      '-t', '$_secs', '-i', s.filePath, '-af', 'volumedetect', '-f', 'null', '-',
    ]);
    final out = await session.getAllLogsAsString() ?? '';
    final m = RegExp(r'mean_volume:\s*(-?[\d.]+) dB').firstMatch(out);
    return m == null ? null : double.tryParse(m.group(1)!);
  }

  Future<void> _next() async {
    if (_pool.length < 4) {
      setState(() {
        _stage = _Stage.result;
        _resultText = 'You need at least 4 songs (20 s or longer) to play.';
        _right = null;
      });
      return;
    }
    setState(() => _stage = _Stage.loading);
    await _clip.stop();
    // Pick a song and a spot that isn't silent (a few tries, then take it).
    late Song song;
    var at = Duration.zero;
    for (var tries = 0; tries < 5; tries++) {
      song = _pool[_rnd.nextInt(_pool.length)];
      final len = song.duration.inMilliseconds;
      at = Duration(milliseconds: (len * (0.12 + _rnd.nextDouble() * 0.7)).round());
      final db = await _loudness(song, at);
      if (db == null || db > -32) break;
    }
    final others = (_pool.where((s) => _base(s) != _base(song)).toList()..shuffle(_rnd)).take(3);
    final seen = <String>{};
    final opts = [song, ...others].where((s) => seen.add(_base(s))).toList()..shuffle(_rnd);
    final versions = _pool.where((s) => _base(s) == _base(song)).toList();
    if (!mounted) return;
    setState(() {
      _answer = song;
      _start = at;
      _options = opts;
      _versions = versions.length > 1 ? (versions..shuffle(_rnd)) : const [];
      _stage = _Stage.guessSong;
      _right = null;
    });
    await _play();
  }

  Future<void> _play() async {
    final s = _answer;
    if (s == null) return;
    try {
      await _clip.setAudioSource(
        ClippingAudioSource(child: AudioSource.file(s.filePath), start: _start, end: _start + Duration(seconds: _secs)),
      );
      await _clip.setVolume(1);
      _watch
        ..reset()
        ..start();
      await _clip.play();
    } catch (_) {}
  }

  void _pickSong(Song s) {
    final ok = _base(s) == _base(_answer!);
    _watch.stop();
    HapticFeedback.selectionClick();
    if (ok && _versions.isNotEmpty) {
      setState(() => _stage = _Stage.guessVersion);
      return;
    }
    _finish(ok, versionRight: null);
  }

  void _pickVersion(Song s) => _finish(true, versionRight: s.id == _answer!.id);

  Future<void> _finish(bool ok, {bool? versionRight}) async {
    final ms = _watch.elapsedMilliseconds;
    final a = _answer!;
    String text;
    if (ok) {
      _streak++;
      if (_streak > _bestStreak) {
        _bestStreak = _streak;
        await _p?.setInt(_kStreak, _bestStreak);
      }
      final fastest = _bestMs == 0 || ms < _bestMs;
      if (fastest) {
        _bestMs = ms;
        await _p?.setInt(_kMs, ms);
      }
      text = 'Right! ${(ms / 1000).toStringAsFixed(1)} s${fastest ? ' — your fastest' : ''}';
      if (versionRight == false) text += '\nBut it was the ${_label(a)} version';
      if (versionRight == true) text += '\nAnd the right version too';
    } else {
      _streak = 0;
      text = 'It was "${a.title}"';
    }
    HapticFeedback.mediumImpact();
    if (!mounted) return;
    setState(() {
      _right = ok;
      _resultText = text;
      _stage = _Stage.result;
    });
    // Let the song carry on a little so you hear what it was.
    try {
      await _clip.setAudioSource(ClippingAudioSource(
          child: AudioSource.file(a.filePath), start: _start, end: _start + const Duration(seconds: 8)));
      await _clip.play();
    } catch (_) {}
  }

  String _label(Song s) {
    final v = s.version.isNotEmpty ? s.version : (s.album.isNotEmpty ? s.album : '');
    final dot = s.filePath.lastIndexOf('.');
    final ext = dot < 0 ? '' : s.filePath.substring(dot + 1).toUpperCase();
    return [s.title, if (v.isNotEmpty) v, ext].join(' · ');
  }

  Future<void> _setSecs(int s) async {
    _secs = s;
    await _p?.setInt('osc_secs', s);
    _streak = 0;
    _loadBests();
    _next();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('One-second challenge')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('1 s')),
              ButtonSegment(value: 2, label: Text('2 s')),
              ButtonSegment(value: 5, label: Text('5 s')),
            ],
            selected: {_secs},
            onSelectionChanged: (v) => _setSecs(v.first),
          ),
          const SizedBox(height: 16),
          Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
            _Stat('Streak', '$_streak'),
            _Stat('Best streak', '$_bestStreak'),
            _Stat('Fastest', _bestMs == 0 ? '—' : '${(_bestMs / 1000).toStringAsFixed(1)} s'),
          ]),
          const SizedBox(height: 24),
          Expanded(child: _body()),
        ]),
      ),
    );
  }

  Widget _body() {
    switch (_stage) {
      case _Stage.loading:
        return const Center(child: CircularProgressIndicator());
      case _Stage.guessSong:
        return ListView(children: [
          Center(
            child: IconButton.filled(
              iconSize: 56,
              onPressed: _play,
              icon: const Icon(Icons.replay_rounded),
              tooltip: 'Hear it again',
            ),
          ),
          const SizedBox(height: 8),
          const Center(child: Text('Which song is it?', style: TextStyle(fontSize: 18))),
          const SizedBox(height: 16),
          for (final o in _options) _Choice(text: o.title, sub: o.artist, onTap: () => _pickSong(o)),
        ]);
      case _Stage.guessVersion:
        return ListView(children: [
          const Center(child: Text('Right song! Which version?', style: TextStyle(fontSize: 18))),
          const SizedBox(height: 16),
          for (final v in _versions) _Choice(text: _label(v), sub: v.artist, onTap: () => _pickVersion(v)),
        ]);
      case _Stage.result:
        return Column(children: [
          if (_right != null)
            Icon(_right! ? Icons.check_circle_rounded : Icons.cancel_rounded,
                size: 72, color: _right! ? AppColors.accent : Colors.redAccent),
          const SizedBox(height: 12),
          Text(_resultText, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18)),
          const SizedBox(height: 24),
          if (_pool.length >= 4)
            FilledButton.icon(onPressed: _next, icon: const Icon(Icons.skip_next_rounded), label: const Text('Next clip')),
        ]);
    }
  }
}

class _Stat extends StatelessWidget {
  final String label, value;
  const _Stat(this.label, this.value);
  @override
  Widget build(BuildContext context) => Column(children: [
        Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        Text(label, style: const TextStyle(color: Colors.white54)),
      ]);
}

class _Choice extends StatelessWidget {
  final String text, sub;
  final VoidCallback onTap;
  const _Choice({required this.text, required this.sub, required this.onTap});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(14),
          child: ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: onTap,
          ),
        ),
      );
}
