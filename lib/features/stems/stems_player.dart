import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import '../../data/models/song.dart';
import '../../services/audio_handler.dart';
import 'stems.dart';

/// Plays a song's stems: every part in one audio engine (SoLoud), streamed
/// from the files and started in the same instant. Lives outside the
/// screen, so it goes on with the screen locked; while it plays, the lock
/// screen and notification show it and their buttons control it
/// (play/pause, seek, previous/next part alone, vocals off/on, repeat).
class StemsPlayer extends ChangeNotifier implements ExternalPlayback {
  StemsPlayer._();
  static final instance = StemsPlayer._();

  final _sl = SoLoud.instance;
  LocalWaveAudioHandler? _handler;
  Song? song;
  List<Stem> stems = const [];
  List<bool> on = const [];
  int? solo;
  bool ready = false, playing = false, repeat = false;
  String? error;
  Duration len = Duration.zero;
  Duration _pos = Duration.zero;
  final _sources = <AudioSource>[];
  final _voices = <SoundHandle>[];
  SoundHandle? _group;
  Timer? _tick;

  Duration get position => _pos;

  /// Parts of a kind side by side (vocals, drums, bass…).
  static List<Stem> _ordered(List<Stem> all) {
    const order = ['Vocals', 'Backing vocals', 'Drums', 'Bass', 'Keys & synths', 'Guitar', 'FX'];
    return [...all]..sort((a, b) {
        final g = order.indexOf(Stem.groupOf(a.label)) - order.indexOf(Stem.groupOf(b.label));
        return g != 0 ? g : a.label.compareTo(b.label);
      });
  }

  /// Opens [dir]'s parts for [s] at [startAt] and starts playing.
  Future<void> open(LocalWaveAudioHandler handler, Song s, String dir, Duration startAt) async {
    await close();
    _handler = handler;
    song = s;
    stems = _ordered(Stems.list(dir));
    on = [for (final _ in stems) true];
    solo = null;
    error = null;
    ready = false;
    len = Duration.zero;
    _pos = startAt;
    notifyListeners();
    try {
      if (!_sl.isInitialized) await _sl.init();
      // 16 sounds at once by default: songs have up to 24+ parts.
      if (_sl.getMaxActiveVoiceCount() < stems.length + 4) _sl.setMaxActiveVoiceCount(min(255, stems.length + 8));
      final loaded = await Future.wait([for (final st in stems) _sl.loadFile(st.path, mode: LoadMode.disk)]);
      _sources.addAll(loaded);
      for (final src in loaded) {
        _voices.add(_sl.play(src, paused: true));
        final l = _sl.getLength(src);
        if (l > len) len = l;
      }
      _group = _sl.createVoiceGroup();
      _sl.addVoicesToGroup(_group!, _voices);
      if (startAt > Duration.zero) {
        for (final v in _voices) {
          try {
            await _sl.seek(v, startAt);
          } catch (_) {}
        }
      }
      ready = true;
      handler.startExternal(this);
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) => _update());
      await play();
    } catch (e) {
      error = '$e';
      notifyListeners();
    }
  }

  /// Stops and lets the song have the lock screen back. Returns where it was.
  Future<Duration> close() async {
    final at = _pos;
    _tick?.cancel();
    _tick = null;
    final voices = [..._voices], sources = [..._sources], group = _group;
    _voices.clear();
    _sources.clear();
    _group = null;
    playing = false;
    ready = false;
    try {
      for (final v in voices) {
        await _sl.stop(v);
      }
      if (group != null) _sl.destroyVoiceGroup(group);
      for (final s in sources) {
        await _sl.disposeSource(s);
      }
    } catch (_) {}
    _handler?.endExternal(this);
    return at;
  }

  // ─── Playback ───
  @override
  Future<void> play() async {
    if (_group == null) return;
    _sl.setPause(_group!, false); // every part in the same instant
    playing = true;
    _changed();
  }

  @override
  Future<void> pause() async {
    if (_group == null) return;
    _sl.setPause(_group!, true);
    playing = false;
    _changed();
  }

  @override
  Future<void> seek(Duration d) async {
    final was = playing;
    if (_group != null) _sl.setPause(_group!, true);
    for (final v in _voices) {
      try {
        await _sl.seek(v, d);
      } catch (_) {}
    }
    _pos = d;
    if (was) {
      await play();
    } else {
      _changed();
    }
  }

  void _update() {
    if (_voices.isEmpty) return;
    final v = _voices.first;
    if (!_sl.getIsValidVoiceHandle(v)) return;
    _pos = _sl.getPosition(v);
    notifyListeners();
    if (playing && len > Duration.zero && _pos >= len - const Duration(milliseconds: 300)) {
      // The end: again from the start with repeat on, else stop there.
      if (repeat) {
        seek(Duration.zero);
      } else {
        pause();
        seek(Duration.zero);
      }
    }
  }

  // ─── Parts ───
  bool audible(int i) => solo == null ? on[i] : solo == i;

  void _apply() {
    for (var i = 0; i < _voices.length; i++) {
      // A short fade: no click when a part comes in or goes out.
      _sl.fadeVolume(_voices[i], audible(i) ? 1 : 0, const Duration(milliseconds: 40));
    }
    _changed();
  }

  void toggle(int i) {
    if (solo != null) {
      solo = null;
    } else {
      on[i] = !on[i];
    }
    _apply();
  }

  void soloIt(int i) {
    solo = solo == i ? null : i;
    _apply();
  }

  void everything() {
    solo = null;
    on = [for (final _ in stems) true];
    _apply();
  }

  /// Karaoke (false) or a cappella (true) in one tap.
  void preset(bool vocals) {
    solo = null;
    on = [for (final s in stems) s.isVocal == vocals];
    _apply();
  }

  bool get vocalsOff => stems.any((s) => s.isVocal) && solo == null && [for (var i = 0; i < stems.length; i++) if (stems[i].isVocal) on[i]].every((x) => !x);

  void setRepeat(bool v) {
    repeat = v;
    _changed();
  }

  // ─── Lock screen buttons ───
  /// Next / previous: each part alone in turn, then everything again.
  @override
  Future<void> next() async {
    if (stems.isEmpty) return;
    solo = solo == null ? 0 : (solo! + 1 < stems.length ? solo! + 1 : null);
    _apply();
  }

  @override
  Future<void> previous() async {
    if (stems.isEmpty) return;
    solo = solo == null ? stems.length - 1 : (solo! > 0 ? solo! - 1 : null);
    _apply();
  }

  @override
  Future<void> custom(String name) async {
    switch (name) {
      case 'vocals':
        vocalsOff ? everything() : preset(false);
      case 'repeat':
        setRepeat(!repeat);
    }
  }

  String get stateLabel {
    if (solo != null && solo! < stems.length) return 'Only ${stems[solo!].label}';
    if (vocalsOff) return 'No vocals';
    final off = on.where((x) => !x).length;
    return off == 0 ? 'Everything' : '${stems.length - off} of ${stems.length} parts';
  }

  void _changed() {
    notifyListeners();
    final s = song, h = _handler;
    if (s == null || h == null || !ready) return;
    Uri? art;
    if (s.albumArtPath != null && s.albumArtPath!.isNotEmpty) {
      art = Uri.file(s.albumArtPath!);
    } else if (int.tryParse(s.id) != null) {
      art = Uri.parse('content://media/external/audio/media/${s.id}/albumart');
    }
    h.showExternal(
      item: MediaItem(
        id: 'stems:${s.filePath}',
        title: '${s.title} · stems',
        artist: '$stateLabel${repeat ? ' · repeat' : ''}',
        album: s.album,
        duration: len,
        artUri: art,
      ),
      playing: playing,
      position: _pos,
      controls: [
        MediaControl.skipToPrevious,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.custom(
          androidIcon: vocalsOff ? 'drawable/ic_stem_mic' : 'drawable/ic_stem_mic_off',
          label: vocalsOff ? 'Vocals back' : 'No vocals',
          name: 'ext:vocals',
        ),
        MediaControl.custom(
          androidIcon: repeat ? 'drawable/ic_stem_repeat_on' : 'drawable/ic_stem_repeat',
          label: repeat ? 'Repeat on' : 'Repeat off',
          name: 'ext:repeat',
        ),
      ],
      compact: const [0, 1, 2],
    );
  }
}
