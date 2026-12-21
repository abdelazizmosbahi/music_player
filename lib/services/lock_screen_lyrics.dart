import '../data/models/song_parts.dart';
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
    _featuresUnsub = AppFeatures.instance.addListener((f) {
      final now = f[Feature.lyrics] ?? true;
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

  void _onPosition(Duration pos) {
    if (!LyricsSettingsNotifier.instance.current.notificationLyrics || !AppFeatures.isOn(Feature.lyrics)) {
      if (_lastIndex != -2) _handler.setLyricLine(null);
      _lastIndex = -2;
      return;
    }
    if (!_lyrics.synced || _lyrics.isEmpty) {
      if (_lastIndex != -1) {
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

    final text = idx >= 0 ? lyricDisplay(lines[idx].text).trim() : '';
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
