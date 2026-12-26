import 'package:flutter/foundation.dart';
import '../features/instrumental/alt_align.dart';
import 'loudness_service.dart';
import 'playback_log.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/models/song.dart';
import 'transition_fx.dart';

const _nativeCh = MethodChannel('localwave/native');

class LocalWaveAudioHandler extends BaseAudioHandler with SeekHandler {
  /// Two players that swap roles: [_player] is the one you hear; [_standby]
  /// preloads the next song so a crossfade can start instantly (no loading,
  /// no seeking at the switch → no stutter).
  late AudioPlayer _player = _newPlayer();
  late AudioPlayer _standby = _newPlayer();

  /// Each player gets its own equalizer (used by the DJ-style transitions).
  final Map<AudioPlayer, AndroidEqualizer> _eqOf = {};

  // ─── Same volume for every song ─────────────────────────────
  /// Boost for quiet songs, and each player's song gain (dB).
  final Map<AudioPlayer, AndroidLoudnessEnhancer> _boostOf = {};
  final Map<AudioPlayer, double> _gainOf = {};

  /// The ONE place that sets a player's volume: song gain × [fade]. With a
  /// linked instrumental, [fade] is split between the song and it.
  Future<void> _setLevel(AudioPlayer p, double fade) {
    final a = _alt;
    if (a != null && p == _altOwner) {
      _ownerFade = fade;
      a.setVolume(_vol(a, fade * sin(_altMix * pi / 2)));
      return p.setVolume(_vol(p, fade * cos(_altMix * pi / 2)));
    }
    return p.setVolume(_vol(p, fade));
  }

  double _vol(AudioPlayer p, double fade) =>
      (LoudnessService.volumeFor(_gainOf[p] ?? 0) * fade * _userFade).clamp(0.0, 1.0);

  // ─── Instrumental switch ────────────────────────────────────
  /// The song's instrumental (or vocal) version plays beside it, silent and
  /// in step; switching only moves the volume, so nothing stops or reloads.
  AudioPlayer? _alt, _altOwner;
  String? _altPath;
  double _altMix = 0, _ownerFade = 1;
  /// How far the other version's recording is ahead of this one (ms):
  /// measured once per pair (AltAlign), so the beats line up, not the clocks.
  int _altOff = 0;
  DateTime _altChecked = DateTime(0);
  StreamSubscription<bool>? _altPlaying;

  /// Id of the song now heard as its other version (null = as it is).
  final altSongId = BehaviorSubject<String?>.seeded(null);

  /// Switches the playing song to [other] (its instrumental or vocal
  /// version) or back, at the same moment.
  Future<void> setAlt(Song other, bool on) async {
    final song = currentSong;
    if (song == null) return;
    if (on && (_alt == null || _altPath != other.filePath || _altOwner != _player)) {
      // Not preloaded (rare): load, then line it up once before it is heard.
      if (!await _loadAlt(other)) return;
      await _syncAlt(force: true, silent: _alt, audible: _altOwner);
    }
    final owner = _altOwner;
    if (_alt == null || owner == null) return;
    // Never cross over while out of step (that is the echo): if the two
    // are apart, line them up first, then fade.
    if (owner.playing && !_altHold) {
      final quiet = _altMix >= 0.5 ? owner : _alt!;
      final hear = quiet == owner ? _alt! : owner;
      final expected = quiet == _alt ? _altOff : -_altOff;
      final diff = (quiet.position - hear.position).inMilliseconds - expected;
      if (diff.abs() > 60) {
        PlaybackLog.add('instrumental gap ${diff}ms before switching: aligning first');
        await _realign(quiet, hear, expected);
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
    }
    // Already in step (lined up on the beat): a short crossfade, the
    // voice fading out (or in) over the same music, so the switch isn't
    // noticed. Equal power, so the loudness doesn't dip in the middle.
    // Steps aren't awaited: the phone applies each player's volume on its
    // own, and waiting on each would stretch the fade.
    final a = _alt!;
    final from = _altMix, to = on ? 1.0 : 0.0;
    final token = ++_altSwitch;
    altSongId.add(on ? song.id : null);
    const steps = 12;
    for (var i = 1; i <= steps; i++) {
      if (token != _altSwitch || _alt != a) return; // tapped again
      _altMix = from + (to - from) * i / steps;
      unawaited(a.setVolume(_vol(a, _ownerFade * sin(_altMix * pi / 2))));
      unawaited(owner.setVolume(_vol(owner, _ownerFade * cos(_altMix * pi / 2))));
      if (i < steps) await Future<void>.delayed(const Duration(milliseconds: 33));
    }
  }

  int _altSwitch = 0;

  bool _altLoading = false;
  bool _altNoEq = false;

  /// Loads [other] silently beside the playing song, so it is already in
  /// step when you switch.
  Future<void> prepareAlt(Song other) async {
    if (_altLoading || (_alt != null && _altPath == other.filePath && _altOwner == _player)) return;
    _altLoading = true;
    try {
      await _loadAlt(other);
    } finally {
      _altLoading = false;
    }
  }

  static Duration _atLeast0(Duration d) => d.isNegative ? Duration.zero : d;

  /// A song file, with exact seeking: Android otherwise guesses where a
  /// seek lands in an MP3 from its bitrate, so the position says one
  /// thing and you hear another (a song and its instrumental then sound
  /// out of step, and parts don't start on the beat).
  ///
  /// Only for songs that have an instrumental: an MP3 without a length
  /// header (many leaks) then has no length until it's fully read, so it
  /// shows 00:00 and every seek starts it over.
  static AudioSource _sourceExact(String path, bool exact) => exact
      ? ProgressiveAudioSource(Uri.file(path),
          options: const ProgressiveAudioSourceOptions(
              androidExtractorOptions: AndroidExtractorOptions(
                  constantBitrateSeekingEnabled: false, mp3Flags: AndroidExtractorOptions.flagMp3EnableIndexSeeking)))
      : AudioSource.file(path);

  /// Songs and instrumentals of a pair (set from the library).
  static final Set<String> exactSeek = {};

  /// Whether a player's song was loaded with exact seeking.
  final _exact = Expando<bool>();

  Future<void> _setSource(AudioPlayer p, String path, {Duration? initialPosition}) async {
    final exact = exactSeek.contains(path);
    await p.setAudioSource(_sourceExact(path, exact), initialPosition: initialPosition);
    _exact[p] = exact;
  }

  Future<bool> _loadAlt(Song other) async {
    await _dropAlt();
    final owner = _player;
    final ownerPath = currentSong?.filePath;
    final a = _newPlayer(eq: _eqOn && !_altNoEq);
    _altOff = ownerPath == null ? 0 : (AltAlign.known(ownerPath, other.filePath) ?? 0);
    try {
      // The song itself must seek exactly too: loaded before the library
      // knew it has an instrumental (the song restored at start), it was
      // loaded the quick way, and the two then drift apart. Once, now.
      if (ownerPath != null && _exact[owner] != true) {
        exactSeek.add(ownerPath);
        final was = owner.playing;
        final at = owner.position;
        await _setSource(owner, ownerPath, initialPosition: at);
        if (was && !owner.playing) unawaited(owner.play());
        PlaybackLog.add('instrumental: song reloaded for exact seeking');
      }
      exactSeek.add(other.filePath);
      try {
        await _setSource(a, other.filePath, initialPosition: _atLeast0(owner.position + Duration(milliseconds: _altOff)))
            .timeout(const Duration(seconds: 6));
      } on TimeoutException {
        // No sound effect left for it on this phone: next time, without EQ.
        _altNoEq = true;
        rethrow;
      }
      await a.setVolume(0);
      await _prepareLevel(a, other);
      if (_eqOn) await _applyEq(a).timeout(const Duration(seconds: 1), onTimeout: () {});
      if (owner != _player) {
        await a.dispose();
        return false;
      }
      _alt = a;
      _altOwner = owner;
      _altPath = other.filePath;
      _altMix = 0;
      if (ownerPath != null && AltAlign.known(ownerPath, other.filePath) == null) {
        // First time for this pair: measure, then line the silent one up.
        unawaited(AltAlign.measure(ownerPath, other.filePath).then((off) {
          PlaybackLog.add('instrumental offset ${off ?? 'unclear'}ms');
          if (off == null || _alt != a) return;
          _altOff = off;
          _syncAlt(force: true);
        }));
      } else {
        PlaybackLog.add('instrumental offset ${_altOff}ms (saved)');
      }
      _altPlaying = owner.playingStream.listen((playing) async {
        if (_alt != a || _altHold) return; // a realign holds the song, not you
        if (playing) {
          unawaited(a.play()); // both paused at the same spot: just go on together
          // The two start with different delays: check soon, not in 1.5 s.
          _altChecked = DateTime.now().add(const Duration(milliseconds: 400));
        } else {
          await a.pause();
        }
      });
      return true;
    } catch (e) {
      debugPrint('[AltLoad] failed: $e');
      await a.dispose();
      return false;
    }
  }

  /// Keeps the silent one on the audible one's beat. Two players on one
  /// phone don't drift; gaps come from loading, seeks and stalls. A seek
  /// while playing lands a variable time late, so a gap is closed exactly:
  /// the silent one is paused, set a little ahead, and started at the
  /// moment the audible one gets there.
  Future<void> _syncAlt({bool force = false, AudioPlayer? silent, AudioPlayer? audible}) async {
    final a = _alt, o = _altOwner;
    if (a == null || o == null || !o.playing || _altHold) return;
    final now = DateTime.now();
    if (!force && now.isBefore(_altChecked)) return;
    _altChecked = now.add(const Duration(milliseconds: 1500));
    final hear = audible ?? (_altMix >= 0.5 ? a : o);
    final quiet = silent ?? (_altMix >= 0.5 ? o : a);
    // Where the silent one should be: the same musical moment.
    final expected = quiet == a ? _altOff : -_altOff;
    final diff = (quiet.position - hear.position).inMilliseconds - expected;
    if (_altJustAligned) {
      // What is left after a realign is how late that player's start lands:
      // learn it — for that player only (an MP3 and a WAV start differently).
      _altJustAligned = false;
      final p = _alignedPlayer;
      if (p == quiet && diff.abs() < 200) _startMs[p!] = (_start(p) - (diff * 0.7).round().clamp(-50, 50)).clamp(0, 200);
    }
    if (diff.abs() <= 60) return; // readings wobble about ±50 ms
    PlaybackLog.add('instrumental gap ${diff}ms (start ${_start(quiet)}ms)');
    await _realign(quiet, hear, expected);
  }

  /// The silent one is paused (hidden from the app), set [_aheadMs] ahead
  /// and started when the audible one reaches it.
  Future<void> _realign(AudioPlayer quiet, AudioPlayer hear, int expected) async {
    _altHold = true;
    _altAbort = false;
    try {
      await quiet.pause();
      // Far enough ahead for the seek to finish loading; again further if not.
      for (final aheadMs in const [600, 1500]) {
        final target = _atLeast0(hear.position + Duration(milliseconds: expected + aheadMs));
        await quiet.seek(target);
        if (quiet.processingState != ProcessingState.ready) {
          await quiet.processingStateStream
              .firstWhere((s) => s == ProcessingState.ready)
              .timeout(const Duration(seconds: 2), onTimeout: () => ProcessingState.ready);
        }
        final wait = (target - hear.position).inMilliseconds - expected - _start(quiet);
        if (wait < 0) continue; // took too long: go further ahead
        await Future<void>.delayed(Duration(milliseconds: wait));
        if (_altAbort || (_alt != quiet && _altOwner != quiet)) return;
        unawaited(quiet.play());
        _altJustAligned = true;
        _alignedPlayer = quiet;
        // Positions settle a moment after a start: measure the result later.
        _altChecked = DateTime.now().add(const Duration(milliseconds: 2500));
        return;
      }
      if (!_altAbort && (_alt == quiet || _altOwner == quiet)) unawaited(quiet.play());
    } catch (_) {
    } finally {
      // Let the pause/play events pass before the app sees the player again.
      Timer(const Duration(milliseconds: 150), () => _altHold = false);
    }
  }

  /// True while the silent one is held for a realign: its pause isn't yours.
  bool _altHold = false, _altAbort = false, _altJustAligned = false;
  /// How long each paused player takes to really start (learned per player).
  final _startMs = Expando<int>();
  int _start(AudioPlayer p) => _startMs[p] ?? 20;
  AudioPlayer? _alignedPlayer;

  Future<void> _dropAlt() async {
    final a = _alt;
    if (a == null) return;
    final owner = _altOwner;
    _alt = null;
    _altOwner = null;
    _altPath = null;
    _altMix = 0;
    await _altPlaying?.cancel();
    _altPlaying = null;
    if (altSongId.value != null) altSongId.add(null);
    if (owner != null) await _setLevel(owner, _ownerFade);
    _eqOf.remove(a);
    _boostOf.remove(a);
    _gainOf.remove(a);
    await a.dispose();
  }

  /// Extra fade on top of everything (moments reel); 1 = normal.
  double _userFade = 1;
  Future<void> setFade(double f) {
    _userFade = f.clamp(0.0, 1.0);
    return _setLevel(_player, 1);
  }

  Future<void> fadeLevel(double from, double to, Duration d) async {
    const steps = 18;
    for (var i = 1; i <= steps; i++) {
      await setFade(from + (to - from) * i / steps);
      await Future<void>.delayed(d ~/ steps);
    }
  }

  /// Audio sessions of the players (night-mode limiter hooks in here).
  final Set<int> audioSessions = {};
  void Function(int session)? onAudioSession;

  /// Seeks you make (not the app's own): (song, from, to). Used by "Your moments".
  void Function(Song? song, Duration from, Duration to)? onUserSeek;

  /// A seek the app makes itself (tracklist loops, reels): not one of yours.
  Future<void> seekQuiet(Duration position) {
    _seekAlt(position);
    return _player.seek(position);
  }

  void _seekAlt(Duration position) {
    if (_alt != null && _altOwner == _player) _alt!.seek(_atLeast0(position + Duration(milliseconds: _altOff)));
  }

  /// Sets [p]'s gain for [song] before it plays: loud songs are turned
  /// down with the volume, quiet ones boosted by the enhancer.
  Future<void> _prepareLevel(AudioPlayer p, Song song) async {
    final db = LoudnessService.instance.gainDb(song);
    _gainOf[p] = db;
    final b = _boostOf[p];
    if (b == null) return;
    try {
      await b.setTargetGain(db > 0 ? db : 0);
      await b.setEnabled(db > 0);
    } catch (_) {}
  }

  /// [eq]: with an equalizer. Phones allow only a few at once: the
  /// instrumental's player has one only when your EQ is on (without a
  /// free one it would never get ready, and the switch hangs).
  AudioPlayer _newPlayer({bool eq = true}) {
    if (!Platform.isAndroid) return AudioPlayer();
    final e = eq ? AndroidEqualizer() : null;
    final boost = AndroidLoudnessEnhancer();
    final p = AudioPlayer(audioPipeline: AudioPipeline(androidAudioEffects: [if (e != null) e, boost]));
    if (e != null) _eqOf[p] = e;
    _boostOf[p] = boost;
    // Tell the phone's own sound engines (Dolby Atmos, DTS, …) about this
    // player so their effects apply to LocalWave too.
    p.androidAudioSessionIdStream.where((id) => id != null).distinct().listen((id) {
      _nativeCh.invokeMethod('announceAudioSession', {'session': id}).catchError((_) => null);
      audioSessions.add(id!);
      onAudioSession?.call(id);
    });
    return p;
  }

  final List<Song> _queue = [];
  int _currentIndex = -1;
  bool _shuffleEnabled = false;
  TrackRepeatMode _repeatMode = TrackRepeatMode.off;

  /// Play order: indices into [_queue]. Identity order when shuffle is off,
  /// a random permutation (starting with the current song) when it's on.
  List<int> _order = [];

  /// Incremented on every load so stale/interrupted loads can be ignored.
  int _loadToken = 0;

  /// Consecutive files that failed to load (to avoid skipping forever).
  int _failures = 0;

  final _random = Random();

  // ─── Crossfade ──────────────────────────────────────────────
  /// Seconds of overlap between songs (0 = off). Set from Settings.
  int crossfadeSeconds = 6;

  /// Riser / impact sound effects on transitions (off by default: they
  /// were louder than the music).
  bool transitionSounds = false;
  bool _crossfading = false;
  Timer? _fadeTimer;
  int? _preloadedIndex;
  String? _preloadedId;
  bool _preloading = false;

  // ─── Streams that follow whichever player is active ─────────
  final _position = BehaviorSubject<Duration>.seeded(Duration.zero);
  final _duration = BehaviorSubject<Duration?>.seeded(null);
  final _playing = BehaviorSubject<bool>.seeded(false);
  final _processing = BehaviorSubject<ProcessingState>.seeded(ProcessingState.idle);
  final _playerState = BehaviorSubject<PlayerState>.seeded(PlayerState(false, ProcessingState.idle));
  final List<StreamSubscription> _subs = [];

  Stream<Duration> get positionStream => _position.stream;
  Stream<Duration?> get durationStream => _duration.stream;
  Stream<bool> get playingStream => _playing.stream;
  bool get playing => _playing.value;
  Stream<ProcessingState> get processingStateStream => _processing.stream;
  Stream<PlayerState> get playerStateStream => _playerState.stream;

  /// Broadcast streams for reactive shuffle/repeat state.
  final StreamController<bool> _shuffleController = StreamController<bool>.broadcast();
  final StreamController<TrackRepeatMode> _repeatController = StreamController<TrackRepeatMode>.broadcast();
  // Start with the CURRENT value: listeners that subscribe after the modes
  // were restored at startup (the player buttons) must not show "off".
  Stream<bool> get shuffleStream => Rx.defer(() => _shuffleController.stream.startWith(_shuffleEnabled));
  Stream<TrackRepeatMode> get repeatStream => Rx.defer(() => _repeatController.stream.startWith(_repeatMode));

  /// The player currently heard. Don't cache it: it changes after a crossfade.
  AudioPlayer get player => _player;
  List<Song> get songQueue => List.unmodifiable(_queue);
  int get currentIndex => _currentIndex;
  Song? get currentSong => _currentIndex >= 0 && _currentIndex < _queue.length
      ? _queue[_currentIndex]
      : null;

  LocalWaveAudioHandler() {
    _init();
  }

  /// Stub handler — does nothing. Used when AudioService.init fails.
  LocalWaveAudioHandler.stub();

  void _init() {
    _shuffleController.add(_shuffleEnabled);
    _repeatController.add(_repeatMode);
    _bind(_player);
  }

  /// Points all handler streams at [p] (called again after each crossfade).
  void _bind(AudioPlayer p) {
    for (final s in _subs) {
      s.cancel();
    }
    _subs
      ..clear()
      // listen + add (not pipe): pipe() would lock playbackState.
      ..add(p.playbackEventStream.listen(
        (event) {
          if (_external == null) playbackState.add(_transformEvent(event));
        },
        onError: (Object e, StackTrace st) {},
      ))
      ..add(p.positionStream.listen((pos) {
        _position.add(pos);
        if (_alt != null && p == _altOwner) _syncAlt();
        _watchJump(p, pos);
        _checkCrossfade(pos);
      }))
      ..add(p.durationStream.listen((d) {
        _duration.add(d);
        final item = mediaItem.value;
        if (_external == null && d != null && item != null && item.duration != d) {
          mediaItem.add(item.copyWith(duration: d));
        }
      }))
      // A realign's short pause of the silent song isn't a pause.
      ..add(p.playingStream.listen((v) {
        if (!(_altHold && p == _altOwner)) _playing.add(v);
      }))
      ..add(p.playerStateStream.listen((v) {
        if (!(_altHold && p == _altOwner)) _playerState.add(v);
      }))
      ..add(p.processingStateStream.listen((state) {
        PlaybackLog.add('state ${state.name}');
        _processing.add(state);
        if (state == ProcessingState.completed) _onSongComplete();
      }));
  }

  Duration _lastPos = Duration.zero;
  DateTime _lastPosAt = DateTime(0);

  /// Flags the position moving back without a seek (the "jumps back" glitch).
  void _watchJump(AudioPlayer p, Duration pos) {
    final now = DateTime.now();
    if (p.playing && !PlaybackLog.recentUserSeek && now.difference(_lastPosAt) < const Duration(seconds: 2)) {
      final expected = _lastPos + now.difference(_lastPosAt);
      final back = expected - pos;
      if (pos < _lastPos - const Duration(milliseconds: 150)) {
        PlaybackLog.add('JUMP back ${back.inMilliseconds} ms: ${_lastPos.inMilliseconds} → ${pos.inMilliseconds} '
            '(buffered ${p.bufferedPosition.inMilliseconds}, crossfading $_crossfading, preloading $_preloading)');
      }
    }
    _lastPos = pos;
    _lastPosAt = now;
  }

  /// Queue indices still to play after the current song, in PLAY order
  /// (respects shuffle) — what the Queue screen shows as "Up next".
  List<int> get upcomingIndices {
    if (_order.length != _queue.length) _rebuildOrder();
    final pos = _orderPos;
    if (pos < 0) return const [];
    return _order.sublist(pos + 1);
  }

  /// Moves an upcoming song (positions within [upcomingIndices]).
  void moveUpcoming(int from, int to) {
    final pos = _orderPos;
    if (pos < 0) return;
    final a = pos + 1 + from;
    final b = pos + 1 + to;
    if (a >= _order.length || b >= _order.length) return;
    final v = _order.removeAt(a);
    _order.insert(b, v);
    _clearPreload();
    _publishQueue();
  }

  /// The song before the current one in play order (shuffle aware).
  Song? get previousSong {
    if (_currentIndex < 0) return null;
    final i = _prevIndex(wrap: _repeatMode == TrackRepeatMode.all);
    return i == null || i == _currentIndex ? null : _queue[i];
  }

  /// The song that will play after the current one (without advancing).
  Song? get upNext {
    final i = _peekNext();
    return i == null ? null : _queue[i];
  }

  int? _peekNext() {
    if (_order.length != _queue.length) _rebuildOrder();
    if (_order.isEmpty || _currentIndex < 0) return null;
    final pos = _orderPos;
    if (pos + 1 < _order.length) return _order[pos + 1];
    return _repeatMode == TrackRepeatMode.all ? _order.first : null;
  }

  // ─── Transitions ────────────────────────────────────────────

  /// How songs blend into each other (Settings → Playback → Transition).
  TransitionStyle transitionStyle = TransitionStyle.crossfade;

  /// Style chosen for the upcoming transition ("surprise" resolves here).
  TransitionStyle _activeStyle = TransitionStyle.crossfade;
  AudioPlayer? _fxPlayer;

  double _transitionSeconds(TransitionStyle s) => switch (s) {
        TransitionStyle.crossfade => crossfadeSeconds.toDouble(),
        TransitionStyle.djMix => max(crossfadeSeconds, 8).toDouble(),
        TransitionStyle.riser => 4.5,
        TransitionStyle.tapeStop => 1.8,
        TransitionStyle.chop => 2.0,
        TransitionStyle.surprise => 4.0,
      };

  TransitionStyle _resolveStyle() {
    if (transitionStyle != TransitionStyle.surprise) return transitionStyle;
    const pool = [
      TransitionStyle.crossfade,
      TransitionStyle.djMix,
      TransitionStyle.riser,
      TransitionStyle.tapeStop,
      TransitionStyle.chop,
    ];
    return pool[_random.nextInt(pool.length)];
  }

  bool get _transitionsOn => transitionStyle != TransitionStyle.crossfade || crossfadeSeconds > 0;

  /// Your own transition for a pair of songs (item 26): where the first
  /// leaves, where the second enters, the style and its length. Set by
  /// features/transitions; null = the normal transition.
  static PairTransition? Function(Song from, Song to)? pairRule;
  PairTransition? _pair;
  String? _pairKey;

  PairTransition? _pairNow() {
    final n = _peekNext();
    if (pairRule == null || n == null || _currentIndex < 0 || _currentIndex >= _queue.length) return null;
    final key = '${_queue[_currentIndex].id}>${_queue[n].id}';
    if (key != _pairKey) {
      _pairKey = key;
      _pair = pairRule!(_queue[_currentIndex], _queue[n]);
    }
    return _pair;
  }

  /// The rule changed (saved / removed): look it up again.
  void refreshPairRule() => _pairKey = null;

  void _checkCrossfade(Duration pos) {
    if (_crossfading || !_player.playing) return;
    if (_repeatMode == TrackRepeatMode.one) return;
    final dur = _player.duration;
    if (dur == null) return;
    final pair = _pairNow();
    if (pair == null && (!_transitionsOn || dur.inSeconds < 30)) return;
    final end = pair == null || pair.out <= Duration.zero || pair.out > dur ? dur : pair.out;
    final remaining = end - pos;

    // ~10s ahead: quietly load the next song and pick this transition's style.
    if (remaining <= const Duration(seconds: 22) && _preloadedIndex == null && !_preloading) {
      _activeStyle = pair?.style ?? _resolveStyle();
      if (pair == null && _activeStyle == TransitionStyle.crossfade && crossfadeSeconds <= 0) return;
      _preloadNext(startAt: pair?.inAt);
    }

    final len = pair != null
        ? Duration(milliseconds: (pair.seconds * 1000).round().clamp(300, 15000))
        : Duration(milliseconds: (_transitionSeconds(_activeStyle) * 1000).round());
    // A pair rule may leave mid-song: it still fires if you're just past it.
    final floor = pair != null ? const Duration(milliseconds: -1500) : const Duration(milliseconds: 400);
    if (remaining <= len && remaining > floor && _preloadedIndex != null) {
      _startTransition(pair != null ? len : remaining);
    }
  }

  Future<void> _preloadNext({Duration? startAt}) async {
    final next = _peekNext();
    if (next == null) return;
    _preloading = true;
    PlaybackLog.add('preload next: ${_queue[next].title}');
    final token = _loadToken;
    try {
      await _setLevel(_standby, 0);
      await _standby.setLoopMode(LoopMode.off);
      await _setSource(_standby, _queue[next].filePath);
      if (startAt != null && startAt > Duration.zero) await _standby.seek(startAt);
      await _prepareLevel(_standby, _queue[next]);
      await _setLevel(_standby, 0);
      // Effects set while it's silent, so the switch doesn't change them.
      if (_eqOn) await _applyEq(_standby).timeout(const Duration(seconds: 1), onTimeout: () {});
      if (token == _loadToken) {
        _preloadedIndex = next;
        _preloadedId = _queue[next].id;
      }
    } catch (_) {
      // Unplayable next file: no transition, the normal path will skip it.
    }
    _preloading = false;
  }

  void _clearPreload() {
    _preloadedIndex = null;
    _preloadedId = null;
    if (!_crossfading) _standby.stop();
  }

  void _startTransition(Duration remaining) {
    final next = _peekNext();
    if (next == null || next != _preloadedIndex || _queue[next].id != _preloadedId) {
      _clearPreload(); // queue changed since preloading
      return;
    }
    _crossfading = true;
    switch (_activeStyle) {
      case TransitionStyle.crossfade:
      case TransitionStyle.surprise:
        _overlap(remaining, bassSwap: false);
      case TransitionStyle.djMix:
        _overlap(remaining, bassSwap: true);
      case TransitionStyle.riser:
      case TransitionStyle.tapeStop:
      case TransitionStyle.chop:
        _effectThenDrop(remaining, _activeStyle);
    }
  }

  /// Starts the preloaded song and makes it the active player.
  (AudioPlayer outgoing, AudioPlayer incoming) _swapToNext({required double startVolume}) {
    final outgoing = _player;
    final incoming = _standby;
    final next = _preloadedIndex!;
    _setLevel(incoming, startVolume);
    incoming.play(); // already loaded → starts immediately
    _player = incoming;
    _standby = outgoing;
    if (altSongId.value != null) altSongId.add(null); // the instrumental fades out with its song
    _currentIndex = _nextIndex(wrap: _repeatMode == TrackRepeatMode.all) ?? next;
    _loadToken++;
    _failures = 0;
    _preloadedIndex = null;
    _preloadedId = null;
    _lyricLine = null;
    _chapter = null;
    PlaybackLog.userSeek(); // new song: its position starts over
    PlaybackLog.add('transition → ${_queue[_currentIndex].title}');
    _bind(incoming);
    mediaItem.add(_songToMediaItem(_queue[_currentIndex]));
    _refreshState();
    return (outgoing, incoming);
  }

  /// Both songs overlap. With [bassSwap] (DJ mix): the new song comes in
  /// without bass, and halfway the basslines swap — no muddy double bass.
  void _overlap(Duration remaining, {required bool bassSwap}) {
    final (outgoing, incoming) = _swapToNext(startVolume: 0);
    if (bassSwap) unawaited(_setLows(incoming, -15));
    var swapped = false;
    final totalMs = remaining.inMilliseconds.clamp(500, 15000);
    final start = DateTime.now();
    _fadeTimer?.cancel();
    _fadeTimer = Timer.periodic(const Duration(milliseconds: 40), (t) {
      final p = (DateTime.now().difference(start).inMilliseconds / totalMs).clamp(0.0, 1.0);
      // Equal-power curves: the total loudness stays the same all the way
      // through (a straight line dips, a faster one bumps up in the middle).
      _setLevel(incoming, sin(p * pi / 2));
      _setLevel(outgoing, cos(p * pi / 2));
      if (bassSwap && !swapped && p >= 0.5) {
        swapped = true;
        unawaited(_setLows(outgoing, -15));
        unawaited(_setLows(incoming, 0));
      }
      if (p >= 1) {
        t.cancel();
        _fadeTimer = null;
        _finishOutgoing(outgoing);
        unawaited(_resetEq(incoming));
        _crossfading = false;
      }
    });
  }

  /// Riser / tape stop / chop on the END of the current song, then the next
  /// song drops in at full volume.
  Future<void> _effectThenDrop(Duration remaining, TransitionStyle style) async {
    final outgoing = _player;
    final totalMs = max(300, remaining.inMilliseconds - 260); // finish just before the song ends
    if (style == TransitionStyle.riser && transitionSounds) unawaited(_playFx(await TransitionFx.riser(), 0.18));
    if (!_crossfading) return; // cancelled meanwhile
    var lowsCut = 0;
    final start = DateTime.now();
    _fadeTimer?.cancel();
    _fadeTimer = Timer.periodic(const Duration(milliseconds: 25), (t) async {
      final elapsed = DateTime.now().difference(start).inMilliseconds;
      final f = (elapsed / totalMs).clamp(0.0, 1.0);
      switch (style) {
        case TransitionStyle.riser:
          // The song thins out (bass filtered away) while the riser builds.
          _setLevel(outgoing, 1 - 0.4 * f);
          if (lowsCut == 0 && f > 0.35) {
            lowsCut = 1;
            unawaited(_setLows(outgoing, -8));
          } else if (lowsCut == 1 && f > 0.7) {
            lowsCut = 2;
            unawaited(_setLows(outgoing, -15));
          }
        case TransitionStyle.tapeStop:
          // Turntable losing power: slows down and drops in pitch.
          final s = max(0.25, 1 - 0.75 * pow(f, 1.4).toDouble());
          outgoing.setSpeed(s);
          if (Platform.isAndroid) outgoing.setPitch(s);
          _setLevel(outgoing, 1 - pow(f, 2).toDouble());
        case TransitionStyle.chop:
          // Rhythmic stutter (1/8 notes at ~120 BPM) that gets tighter.
          const step = 125;
          final within = elapsed % step;
          final on = f < 0.2 || within < step * (1 - 0.75 * f);
          _setLevel(outgoing, on ? 1 : 0);
        default:
          break;
      }
      if (f >= 1) {
        t.cancel();
        _fadeTimer = null;
        if (!_crossfading) return;
        final (old, _) = _swapToNext(startVolume: 1);
        _finishOutgoing(old);
        if (style != TransitionStyle.tapeStop && transitionSounds) {
          unawaited(_playFx(await TransitionFx.impact(), 0.2));
        }
        _crossfading = false;
      }
    });
  }

  void _finishOutgoing(AudioPlayer p) {
    if (p == _altOwner) unawaited(_dropAlt());
    p.stop();
    _setLevel(p, 1);
    p.setSpeed(1);
    if (Platform.isAndroid) p.setPitch(1);
    unawaited(_resetEq(p));
  }

  Future<void> _playFx(String path, double volume) async {
    try {
      final fx = _fxPlayer ??= AudioPlayer(handleAudioSessionActivation: false);
      await fx.setFilePath(path);
      await fx.setVolume(volume);
      unawaited(fx.play());
    } catch (_) {}
  }

  // ─── Equalizer (user bands + DJ bass swap on top) ───────────
  static const _kEqOn = 'eq_enabled';
  static const _kEqGains = 'eq_gains';
  static const _kEqPreset = 'eq_preset';
  bool _eqOn = false;
  List<double> _eqGains = const [];
  String eqPreset = 'Custom';

  bool get equalizerEnabled => _eqOn;
  List<double> get equalizerGains => List.unmodifiable(_eqGains);

  /// Bands of the phone's equalizer (null if unavailable / nothing loaded yet).
  Future<AndroidEqualizerParameters?> equalizerParameters() async {
    final eq = _eqOf[_player];
    if (eq == null) return null;
    try {
      return await eq.parameters.timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    }
  }

  /// Turns the equalizer on/off and sets each band's gain (dB). Saved.
  Future<void> setEqualizer({required bool enabled, required List<double> gains, String? preset}) async {
    _eqOn = enabled;
    _eqGains = List.of(gains);
    if (preset != null) eqPreset = preset;
    await Future.wait([_applyEq(_player), if (!_crossfading) _applyEq(_standby)]);
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kEqOn, _eqOn);
    await p.setStringList(_kEqGains, [for (final g in _eqGains) g.toStringAsFixed(2)]);
    await p.setString(_kEqPreset, eqPreset);
  }

  Future<void> restoreEqualizer() async {
    final p = await SharedPreferences.getInstance();
    _eqOn = p.getBool(_kEqOn) ?? false;
    _eqGains = [for (final g in p.getStringList(_kEqGains) ?? const <String>[]) double.tryParse(g) ?? 0];
    eqPreset = p.getString(_kEqPreset) ?? 'Custom';
  }

  /// Applies the user's bands, plus [lows] dB on the bass bands (< 300 Hz)
  /// during the DJ transition.
  Future<void> _applyEq(AudioPlayer p, {double lows = 0}) async {
    final eq = _eqOf[p];
    if (eq == null) return;
    try {
      final params = await eq.parameters.timeout(const Duration(seconds: 3));
      final bands = params.bands;
      for (var i = 0; i < bands.length; i++) {
        final user = _eqOn && i < _eqGains.length ? _eqGains[i] : 0.0;
        final extra = bands[i].centerFrequency < 300 ? lows : 0.0;
        await bands[i].setGain((user + extra).clamp(params.minDecibels, params.maxDecibels));
      }
      await eq.setEnabled(_eqOn || lows != 0);
    } catch (_) {}
  }

  /// Players whose bass bands a DJ transition changed (only those get reset:
  /// re-applying effects to a playing song can make it stutter).
  final Set<AudioPlayer> _eqDirty = {};

  /// Bass bands (below ~300 Hz) of a player's equalizer, in dB (0 = normal).
  Future<void> _setLows(AudioPlayer p, double db) {
    if (db != 0) _eqDirty.add(p);
    PlaybackLog.add('effect: lows $db dB');
    return _applyEq(p, lows: db);
  }

  Future<void> _resetEq(AudioPlayer p) async {
    if (!_eqDirty.remove(p)) return; // untouched: leave the effect alone
    PlaybackLog.add('effect: reset');
    await _applyEq(p);
  }

  /// Stops any transition/preload (user skipped / paused / changed queue).
  void _cancelCrossfade() {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _crossfading = false;
    _fxPlayer?.stop();
    _standby.stop();
    _preloadedIndex = null;
    _preloadedId = null;
    for (final p in [_player, _standby]) {
      _setLevel(p, 1);
      p.setSpeed(1);
      if (Platform.isAndroid) p.setPitch(1);
      unawaited(_resetEq(p));
    }
  }

  /// Re-broadcasts the playback state (e.g. after shuffle/repeat changes).
  void _refreshState() {
    if (_external != null) return;
    playbackState.add(_transformEvent(_player.playbackEvent));
  }

  // ─── Something else on the lock screen (the stems) ───
  ExternalPlayback? _external;
  bool get hasExternal => _external != null;

  /// [e] plays now: the lock screen and notification show [item] and send
  /// their buttons to it, until [endExternal].
  void startExternal(ExternalPlayback e) => _external = e;

  void showExternal({
    required MediaItem item,
    required bool playing,
    required Duration position,
    required List<MediaControl> controls,
    List<int> compact = const [0, 1, 2],
  }) {
    if (_external == null) return;
    mediaItem.add(item);
    playbackState.add(PlaybackState(
      controls: controls,
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: compact,
      processingState: AudioProcessingState.ready,
      playing: playing,
      updatePosition: position,
      speed: 1,
    ));
  }

  /// Back to the song.
  void endExternal(ExternalPlayback e) {
    if (_external != e) return;
    _external = null;
    final song = currentSong;
    if (song != null) {
      final item = _songToMediaItem(song, lyricLine: _lyricLine);
      final d = _player.duration;
      mediaItem.add(d != null ? item.copyWith(duration: d) : item);
    }
    _refreshState();
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        if (_player.playing || (_altHold && _player == _altOwner)) MediaControl.pause else MediaControl.play,
        MediaControl.stop,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 3],
      processingState: _mapProcessingState(_player.processingState),
      playing: _player.playing || (_altHold && _player == _altOwner),
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: _currentIndex,
      shuffleMode: _shuffleEnabled ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none,
      repeatMode: switch (_repeatMode) {
        TrackRepeatMode.off => AudioServiceRepeatMode.none,
        TrackRepeatMode.all => AudioServiceRepeatMode.all,
        TrackRepeatMode.one => AudioServiceRepeatMode.one,
      },
    );
  }

  AudioProcessingState _mapProcessingState(ProcessingState state) {
    switch (state) {
      case ProcessingState.idle:
        return AudioProcessingState.idle;
      case ProcessingState.loading:
        return AudioProcessingState.loading;
      case ProcessingState.buffering:
        return AudioProcessingState.buffering;
      case ProcessingState.ready:
        return AudioProcessingState.ready;
      case ProcessingState.completed:
        return AudioProcessingState.completed;
    }
  }

  /// Current lyric line shown in the notification instead of the artist.
  String? _lyricLine;

  /// Mix / set files: the current tracklist entry, shown instead of the
  /// file's own title (notification, lock screen, widget).
  ({String title, String artist, String album})? _chapter;

  /// Set by the tracklist service: next / previous inside the file.
  /// Returns false when there is no entry to go to (then the file changes).
  Future<bool> Function(bool next, bool force)? chapterSkip;

  void setChapter(({String title, String artist, String album})? c) {
    if (c == _chapter) return;
    _chapter = c;
    final song = currentSong;
    if (song != null) {
      final item = _songToMediaItem(song, lyricLine: _lyricLine);
      final d = _player.duration;
      mediaItem.add(d != null ? item.copyWith(duration: d) : item);
    }
  }

  /// Converts a Song to a MediaItem for audio_service.
  /// When [lyricLine] is set it replaces the artist line, so the current
  /// lyric appears in the notification shade and on the lock screen.
  MediaItem _songToMediaItem(Song song, {String? lyricLine}) {
    Uri? artUri;
    if (song.albumArtPath != null && song.albumArtPath!.isNotEmpty) {
      artUri = Uri.file(song.albumArtPath!);
    } else if (song.id.isNotEmpty) {
      artUri = Uri.parse('content://media/external/audio/media/${song.id}/albumart');
    }
    final chapter = song.id == currentSong?.id ? _chapter : null;
    // On a tracklist the "lyrics" are the entry names: show the entry instead.
    final showLyric = chapter == null && lyricLine != null && lyricLine.trim().isNotEmpty;
    return MediaItem(
      id: song.filePath,
      title: chapter?.title ?? song.title,
      artist: chapter?.artist ?? (showLyric ? lyricLine : song.artist),
      album: chapter?.album ?? song.album,
      duration: song.duration,
      artUri: artUri,
      extras: {
        'id': song.id,
        'filePath': song.filePath,
        'albumArtPath': song.albumArtPath,
        'artist': song.artist,
        'title': song.title,
        'album': song.album,
        'version': song.version,
        'genre': song.genre,
        'year': song.year,
        'dateAdded': song.dateAdded.millisecondsSinceEpoch,
        'playCount': song.playCount,
        'isFavorite': song.isFavorite,
      },
    );
  }

  /// Shows [line] in the media notification / lock screen (null = artist).
  void setLyricLine(String? line) {
    if (line == _lyricLine || _external != null) return;
    _lyricLine = line;
    final song = currentSong;
    if (song != null) {
      final item = _songToMediaItem(song, lyricLine: line);
      final d = _player.duration;
      mediaItem.add(d != null ? item.copyWith(duration: d) : item);
    }
  }

  void _publishQueue() => queue.add(_queue.map(_songToMediaItem).toList());

  // ─── Play order (shuffle) ───────────────────────────────────

  void _rebuildOrder() {
    final n = _queue.length;
    if (!_shuffleEnabled) {
      _order = List.generate(n, (i) => i);
      return;
    }
    final rest = [for (var i = 0; i < n; i++) if (i != _currentIndex) i]..shuffle(_random);
    _order = [if (_currentIndex >= 0 && _currentIndex < n) _currentIndex, ...rest];
  }

  int get _orderPos => _order.indexOf(_currentIndex);

  int? _nextIndex({required bool wrap}) {
    if (_order.length != _queue.length) _rebuildOrder();
    if (_order.isEmpty) return null;
    final pos = _orderPos;
    if (pos + 1 < _order.length) return _order[pos + 1];
    if (!wrap) return null;
    // Wrapped around: reshuffle for the next pass.
    if (_shuffleEnabled) {
      _order.shuffle(_random);
    }
    return _order.first;
  }

  int? _prevIndex({required bool wrap}) {
    if (_order.length != _queue.length) _rebuildOrder();
    if (_order.isEmpty) return null;
    final pos = _orderPos;
    if (pos > 0) return _order[pos - 1];
    return wrap ? _order.last : null;
  }

  // ─── Public API ─────────────────────────────────────────────

  /// Sets the queue and starts playing from [startIndex].
  Future<void> setQueue(List<Song> songs, {int startIndex = 0}) async {
    if (songs.isEmpty) return;
    _queue
      ..clear()
      ..addAll(songs);
    _currentIndex = startIndex.clamp(0, songs.length - 1);
    _failures = 0;
    _rebuildOrder();
    _publishQueue();
    await _playCurrent();
  }

  /// Swaps the current song for another file (another version of it) and
  /// carries on at [at] with a short fade; the rest of the queue stays.
  /// When the last version swap happened (the player skips its new-song prompts).
  DateTime? lastSwap;

  Future<void> swapCurrent(Song other, Duration at) async {
    if (_currentIndex < 0 || _currentIndex >= _queue.length) return;
    lastSwap = DateTime.now();
    await fadeLevel(1, 0, const Duration(milliseconds: 220));
    _queue[_currentIndex] = other;
    _publishQueue();
    await _playCurrent(startAt: at);
    await fadeLevel(0, 1, const Duration(milliseconds: 400));
  }

  /// Plays a single song, replacing the queue with all provided songs.
  Future<void> playSong(Song song, {List<Song>? fromList}) async {
    final songs = fromList ?? [song];
    final index = songs.indexWhere((s) => s.id == song.id);
    await setQueue(songs, startIndex: index >= 0 ? index : 0);
  }

  /// Adds a song to play right after the current one (also when shuffling).
  Future<void> addPlayNext(Song song) async {
    final insertIndex = _currentIndex + 1;
    _queue.insert(insertIndex, song);
    _order = [for (final i in _order) i >= insertIndex ? i + 1 : i];
    final pos = _orderPos;
    _order.insert(pos + 1, insertIndex);
    _publishQueue();
  }

  /// Adds a song to the end of the queue.
  Future<void> addToQueue(Song song) async {
    _queue.add(song);
    _order.add(_queue.length - 1);
    _publishQueue();
  }

  /// Removes a song from the queue at the given index.
  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= _queue.length) return;
    _queue.removeAt(index);
    _order = [
      for (final i in _order)
        if (i != index) i > index ? i - 1 : i,
    ];
    if (index < _currentIndex) {
      _currentIndex--;
    } else if (index == _currentIndex && _currentIndex >= _queue.length) {
      _currentIndex = _queue.length - 1;
    }
    _publishQueue();
  }

  /// Reorders a song within the queue.
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    if (newIndex < 0 || newIndex >= _queue.length) return;

    // Map every old index to its new position so the play order survives.
    final positions = List.generate(_queue.length, (i) => i);
    final moved = positions.removeAt(oldIndex);
    positions.insert(newIndex, moved);
    final newPosOf = List.filled(_queue.length, 0);
    for (var p = 0; p < positions.length; p++) {
      newPosOf[positions[p]] = p;
    }

    final song = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, song);
    _currentIndex = newPosOf[_currentIndex];
    _order = _shuffleEnabled
        ? [for (final i in _order) newPosOf[i]]
        : List.generate(_queue.length, (i) => i);
    _publishQueue();
  }

  /// Clears the queue and stops playback.
  Future<void> clearQueue() async {
    _queue.clear();
    _order = [];
    _currentIndex = -1;
    _loadToken++;
    await _player.stop();
    queue.add(<MediaItem>[]);
    mediaItem.add(null);
  }

  // ─── AudioHandler overrides ─────────────────────────────────

  @override
  Future<void> play() => _external?.play() ?? _player.play();

  @override
  Future<void> pause() {
    if (_external != null) return _external!.pause();
    _cancelCrossfade();
    if (_altHold) {
      _altAbort = true; // a realign was going to start the song again
      _alt?.pause();
    }
    return _player.pause();
  }

  @override
  Future<void> stop() async {
    _cancelCrossfade();
    _loadToken++;
    await _dropAlt();
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) {
    if (_external != null) return _external!.seek(position);
    PlaybackLog.userSeek();
    PlaybackLog.add('user seek → ${position.inMilliseconds}');
    onUserSeek?.call(currentSong, _player.position, position);
    _seekAlt(position);
    return _player.seek(position);
  }

  /// User pressed next: always moves on (repeat-one only loops on completion).
  @override
  Future<void> skipToNext() async {
    if (_external != null) return _external!.next();
    if (await chapterSkip?.call(true, false) ?? false) return;
    final next = _nextIndex(wrap: true);
    if (next == null) return;
    _currentIndex = next;
    await _playCurrent();
  }

  @override
  Future<void> skipToPrevious({bool force = false}) async {
    if (_external != null) return _external!.previous();
    // [force] (swiping the cover): always go to the previous song.
    if (await chapterSkip?.call(false, force) ?? false) return;
    if (!force && _player.position > const Duration(seconds: 3)) {
      await _player.seek(Duration.zero);
      return;
    }
    final prev = _prevIndex(wrap: true);
    if (prev == null) {
      await _player.seek(Duration.zero);
      return;
    }
    _currentIndex = prev;
    await _playCurrent();
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index >= 0 && index < _queue.length) {
      _currentIndex = index;
      await _playCurrent();
    }
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    _shuffleEnabled = shuffleMode != AudioServiceShuffleMode.none;
    _rebuildOrder();
    _shuffleController.add(_shuffleEnabled);
    _refreshState();
    unawaited(_saveModes());
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _repeatMode = switch (repeatMode) {
      AudioServiceRepeatMode.none => TrackRepeatMode.off,
      AudioServiceRepeatMode.one => TrackRepeatMode.one,
      _ => TrackRepeatMode.all,
    };
    await _applyRepeat();
  }

  /// Cycles through repeat modes: off -> all -> one -> off.
  void cycleTrackRepeatMode() {
    _repeatMode = switch (_repeatMode) {
      TrackRepeatMode.off => TrackRepeatMode.all,
      TrackRepeatMode.all => TrackRepeatMode.one,
      TrackRepeatMode.one => TrackRepeatMode.off,
    };
    _applyRepeat();
  }

  Future<void> _applyRepeat() async {
    // The player only ever holds one song, so only "repeat one" uses its loop
    // mode; "repeat all" is handled by wrapping around the queue.
    await _player.setLoopMode(_repeatMode == TrackRepeatMode.one ? LoopMode.one : LoopMode.off);
    _repeatController.add(_repeatMode);
    _refreshState();
    unawaited(_saveModes());
  }

  // ─── Remember shuffle / repeat across app restarts ─────────
  static const _kShuffle = 'playback_shuffle';
  static const _kRepeat = 'playback_repeat';

  Future<void> _saveModes() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kShuffle, _shuffleEnabled);
    await p.setString(_kRepeat, _repeatMode.name);
  }

  /// Restores the last shuffle/repeat choice (called once at startup).
  Future<void> restoreModes() async {
    final p = await SharedPreferences.getInstance();
    _shuffleEnabled = p.getBool(_kShuffle) ?? false;
    _repeatMode = TrackRepeatMode.values.firstWhere(
      (m) => m.name == p.getString(_kRepeat),
      orElse: () => TrackRepeatMode.off,
    );
    await _player.setLoopMode(_repeatMode == TrackRepeatMode.one ? LoopMode.one : LoopMode.off);
    _rebuildOrder();
    _shuffleController.add(_shuffleEnabled);
    _repeatController.add(_repeatMode);
    _refreshState();
  }

  TrackRepeatMode get repeatMode => _repeatMode;
  bool get shuffleEnabled => _shuffleEnabled;

  // ─── Private helpers ────────────────────────────────────────

  Future<void> _playCurrent({bool keepCrossfade = false, Duration? startAt}) async {
    if (_currentIndex < 0 || _currentIndex >= _queue.length) return;
    if (!keepCrossfade) _cancelCrossfade();

    final token = ++_loadToken;
    final song = _queue[_currentIndex];
    if (_alt != null) await _dropAlt();
    _lyricLine = null;
    _chapter = null;
    mediaItem.add(_songToMediaItem(song));
    _refreshState();

    try {
      await _setSource(_player, song.filePath, initialPosition: startAt);
      if (token != _loadToken) return; // a newer skip already took over
      await _prepareLevel(_player, song);
      await _setLevel(_player, 1);
      _failures = 0;
      // Effects go on BEFORE the song starts, never while it plays.
      if (_eqOn) await _applyEq(_player).timeout(const Duration(seconds: 1), onTimeout: () {});
      if (token != _loadToken) return;
      PlaybackLog.userSeek();
      PlaybackLog.add('play ${song.title}');
      // Don't await: play() only completes when playback stops.
      unawaited(_player.play());
    } on PlayerInterruptedException {
      // Interrupted by a newer load (fast next/previous taps) — not an error.
      return;
    } catch (_) {
      if (token != _loadToken) return;
      // Genuinely unplayable file: skip it, but never loop forever.
      _failures++;
      if (_failures < _queue.length) {
        final next = _nextIndex(wrap: _repeatMode == TrackRepeatMode.all);
        if (next != null && next != _currentIndex) {
          _currentIndex = next;
          await _playCurrent();
        }
      }
    }
  }

  void _onSongComplete() {
    if (_repeatMode == TrackRepeatMode.one) return; // LoopMode.one handles it
    final next = _nextIndex(wrap: _repeatMode == TrackRepeatMode.all);
    if (next == null) {
      // End of the queue: stop at the start of the last song.
      _player.pause();
      _player.seek(Duration.zero);
      return;
    }
    _currentIndex = next;
    _playCurrent();
  }

  /// App swiped away from recents: keep the music going (like Spotify).
  /// Only shut down if nothing is playing.
  @override
  Future<void> onTaskRemoved() async {
    if (!_player.playing) {
      await stop();
    }
  }

  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (_external != null && name.startsWith('ext:')) return _external!.custom(name.substring(4));
    switch (name) {
      case 'setShuffleMode':
        final enabled = extras!['enabled'] as bool;
        await setShuffleMode(enabled ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none);
        break;
      case 'cycleRepeatMode':
        cycleTrackRepeatMode();
        break;
      case 'addPlayNext':
        await addPlayNext(extras!['song'] as Song);
        break;
      case 'addToQueue':
        await addToQueue(extras!['song'] as Song);
        break;
      case 'updateSongInfo':
        _updateSongInQueue(extras!['song'] as Song);
        break;
      case 'replaceSong':
        final old = extras!['oldId'] as String;
        final song = extras['song'] as Song;
        for (var i = 0; i < _queue.length; i++) {
          if (_queue[i].id == old) {
            _queue[i] = song;
            if (i == _currentIndex) mediaItem.add(_songToMediaItem(song, lyricLine: _lyricLine));
          }
        }
        _publishQueue();
        break;
      case 'removeSong':
        await _removeSongEverywhere(extras!['id'] as String);
        break;
    }
  }

  /// A deleted song leaves the queue; if it was playing, the next one starts.
  Future<void> _removeSongEverywhere(String id) async {
    if (currentSong?.id == id) {
      if (_queue.every((s) => s.id == id)) {
        await stop();
        _queue.clear();
        _order = [];
        _currentIndex = -1;
        _publishQueue();
        return;
      }
      await skipToNext();
    }
    for (var i = _queue.length - 1; i >= 0; i--) {
      if (_queue[i].id == id) await removeFromQueue(i);
    }
  }

  /// Updates a song's metadata in the in-memory queue and refreshes media item.
  void _updateSongInQueue(Song updated) {
    for (var i = 0; i < _queue.length; i++) {
      if (_queue[i].id == updated.id) {
        _queue[i] = updated;
        if (i == _currentIndex) {
          mediaItem.add(_songToMediaItem(updated, lyricLine: _lyricLine));
        }
      }
    }
  }

  Future<void> dispose() async {
    await _player.dispose();
  }
}

/// Represents the repeat mode.
enum TrackRepeatMode { off, all, one }

/// A saved transition between two particular songs.
class PairTransition {
  final Duration out; // where the first song leaves
  final Duration inAt; // where the second song comes in
  final TransitionStyle style;
  final double seconds; // how long the blend takes
  const PairTransition({required this.out, required this.inAt, required this.style, required this.seconds});
}

/// Song-to-song transition styles.
enum TransitionStyle {
  crossfade('Smooth crossfade', 'Classic fade from one song into the next'),
  djMix('DJ mix', 'Songs overlap and the basslines swap halfway, like a DJ'),
  riser('Riser + drop', 'A rising sweep builds tension, then the next song drops'),
  tapeStop('Tape stop', 'The song slows down like a turntable losing power'),
  chop('Chop', 'The end stutters in rhythm, then the next song cuts in'),
  surprise('Surprise me', 'A different style every time');

  const TransitionStyle(this.label, this.description);
  final String label;
  final String description;
}


/// Something that plays instead of the song for a while (the stems): the
/// lock screen and notification buttons go to it.
abstract class ExternalPlayback {
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> next();
  Future<void> previous();
  Future<void> custom(String name);
}
