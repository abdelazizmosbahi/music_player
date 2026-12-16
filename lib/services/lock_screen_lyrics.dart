import 'dart:async';
import 'app_features.dart';
import '../data/models/lyrics_data.dart';
import '../data/models/song.dart';
import 'audio_handler.dart';
import 'auto_sync_service.dart';
import 'lyrics_service.dart';
import 'lyrics_settings.dart';

/// Pushes the current synced lyric line into the media notification, which
/// Android also shows on the lock screen. Runs for the whole app lifetime,
/// independent of which screen is open.
class LockScreenLyrics {
  LockScreenLyrics(this._handler);

  final LocalWaveAudioHandler _handler;
  StreamSubscription? _itemSub;
  StreamSubscription? _posSub;
  StreamSubscription? _changeSub;
  void Function()? _settingsUnsub;
  void Function()? _featuresUnsub;

  String? _songId;
  LyricsData _lyrics = LyricsData.empty;
  int _lastIndex = -2;

  void start() {
    _itemSub = _handler.mediaItem
        .map((item) => item?.extras?['id'] as String?)
        .distinct()
        .listen((_) => _onSongChanged());

    _posSub = _handler.positionStream.listen(_onPosition);

    _changeSub = LyricsService.instance.changes.listen((id) {
      if (id == _songId) _reload();
    });

    var lyricsOn = AppFeatures.isOn(Feature.lyrics);
    var progressOn = AppFeatures.isOn(Feature.lockProgress);
    _featuresUnsub = AppFeatures.instance.addListener((f) {
      final now = f[Feature.lyrics] ?? true;
      final prog = f[Feature.lockProgress] ?? true;
      if (prog != progressOn) {
        progressOn = prog;
        _lastIndex = -2;
        _lastSecond = -1;
        if (!prog) _handler.setLyricLine(null);
        _onPosition(_handler.player.position);
      }
      if (now == lyricsOn) return;
      lyricsOn = now;
      now ? _reload() : _onPosition(_handler.player.position); // off: clears the line
    }, fireImmediately: false);
    _settingsUnsub = LyricsSettingsNotifier.instance.addListener((s) {
      if (!s.notificationLyrics) {
        _handler.setLyricLine(null);
        _lastIndex = -2;
      } else {
        _onPosition(_handler.player.position);
      }
    }, fireImmediately: false);
  }

  void _onSongChanged() {
    final song = _handler.currentSong;
    _songId = song?.id;
    _lyrics = LyricsData.empty;
    _lastIndex = -2;
    if (song != null) _load(song);
  }

  void _reload() {
    final song = _handler.currentSong;
    if (song == null) return;
    _lastIndex = -2;
    _load(song);
  }

  Future<void> _load(Song song) async {
    // Debounce fast skipping.
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (song.id != _songId || !AppFeatures.isOn(Feature.lyrics)) return;
    // Data saver: in the background, only use lyrics already on the phone.
    final saver = LyricsSettingsNotifier.instance.current.dataSaver;
    final data = await LyricsService.instance.getLyrics(song, allowOnline: !saver);
    if (song.id != _songId) return; // song changed while loading
    _lyrics = data;
    // Plain lyrics: try to time them by listening to this file.
    AutoSyncService.instance.request(song, data, background: true);
    _onPosition(_handler.player.position);
  }

  int _lastSecond = -1;

  static String _fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  /// "1:23 ━━━━━━────── 3:45 · Artist" in place of the lyric line.
  void _showProgress(Duration pos) {
    final dur = _handler.player.duration ?? _handler.currentSong?.duration;
    if (dur == null || dur.inSeconds <= 0) return;
    final sec = pos.inSeconds;
    if (sec == _lastSecond && _lastIndex == -3) return; // once per second
    _lastSecond = sec;
    _lastIndex = -3;
    const cells = 12;
    final done = (pos.inMilliseconds / dur.inMilliseconds * cells).clamp(0, cells).round();
    final bar = '━' * done + '─' * (cells - done);
    final artist = _handler.currentSong?.artist ?? '';
    final who = artist.isEmpty || artist.toLowerCase().contains('unknown') ? '' : ' · $artist';
    _handler.setLyricLine('${_fmt(pos)} $bar ${_fmt(dur)}$who');
  }

  void _onPosition(Duration pos) {
    final lyricsAllowed =
        LyricsSettingsNotifier.instance.current.notificationLyrics && AppFeatures.isOn(Feature.lyrics);
    if (!lyricsAllowed || !_lyrics.synced || _lyrics.isEmpty) {
      // No lyric line to show: the time and a progress bar instead.
      if (AppFeatures.isOn(Feature.lockProgress)) {
        _showProgress(pos);
      } else if (_lastIndex != -1) {
        _lastIndex = -1;
        _handler.setLyricLine(null);
      }
      return;
    }

    final lines = _lyrics.lines;
    var lo = 0, hi = lines.length - 1, idx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].timestamp <= pos) {
        idx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (idx == _lastIndex) return;
    _lastIndex = idx;

    final text = idx >= 0 ? lines[idx].text.trim() : '';
    // Before the first line or on an instrumental gap show the artist again.
    _handler.setLyricLine(text.isEmpty ? (idx >= 0 ? '♪' : null) : text);
  }

  void dispose() {
    _itemSub?.cancel();
    _posSub?.cancel();
    _changeSub?.cancel();
    _settingsUnsub?.call();
    _featuresUnsub?.call();
  }
}
