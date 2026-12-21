import 'tracklist_service.dart';
import '../providers/media_provider.dart';
import 'native_bridge.dart';
import 'playback_log.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rxdart/rxdart.dart';
import 'package:whisper_ggml/whisper_ggml.dart';
import '../data/models/lyrics_data.dart';
import '../data/models/song.dart';
import 'lyrics_aligner.dart';
import 'lyrics_service.dart';
import 'lyrics_settings.dart';

void _log(String m) => debugPrint('[AutoSync] $m');

enum AutoSyncPhase { downloadingModel, listening, done, failed }

class AutoSyncStatus {
  final String songId;
  final AutoSyncPhase phase;

  /// 0..1 when known.
  final double? progress;
  final String? message;
  const AutoSyncStatus(this.songId, this.phase, {this.progress, this.message});

  bool get busy => phase == AutoSyncPhase.downloadingModel || phase == AutoSyncPhase.listening;
}

/// Times plain lyrics automatically: transcribes the actual audio file
/// on-device with Whisper, then aligns the lyric lines to the heard words.
/// Because it listens to YOUR file, timing follows edits and alternate versions.
class AutoSyncService {
  AutoSyncService._();
  static final AutoSyncService instance = AutoSyncService._();

  /// ~142 MB, downloaded once. Noticeably better than "tiny" on sung vocals.
  static const _model = WhisperModel.base;

  final _status = BehaviorSubject<AutoSyncStatus?>.seeded(null);
  Stream<AutoSyncStatus?> get status => _status.stream;
  AutoSyncStatus? get current => _status.value;

  final _controller = WhisperController();
  bool _engineReady = false;

  Future<void> _checkEngine() async {
    _engineReady = File(await _controller.getPath(_model)).existsSync();
  }
  final Set<String> _gaveUp = {}; // songs that couldn't be synced this session
  bool _running = false;
  String? _runningId;
  (Song, LyricsData)? _pending;

  /// Starts auto-sync for [song] if its lyrics are plain and the setting is on.
  /// Only one song is processed at a time; the latest request waits its turn.
  ///
  /// [force] (the "Auto-sync now" button): ignores the setting and earlier
  /// failures, and also re-times lyrics that are already synced.
  /// [background]: requested while just playing (not from the lyrics screen) —
  /// under data saver it never triggers the ~140 MB engine download.
  void request(Song song, LyricsData data, {bool force = false, bool background = false}) {
    if (data.isEmpty) return;
    // Never auto-sync a tracklist (mix / set): its times stay as written.
    if (data.meta['tracklist'] == '1' || TracklistService.instance.active.value?.songId == song.id) return;
    if (background && LyricsSettingsNotifier.instance.current.dataSaver && !_engineReady) {
      unawaited(_checkEngine());
      return;
    }
    if (force) {
      _gaveUp.remove(song.id);
      if (data.synced) data = LyricsData(lines: data.lines, synced: false, source: data.source, provider: data.provider);
    } else {
      if (!LyricsSettingsNotifier.instance.current.autoSync) return;
      if (data.synced || _gaveUp.contains(song.id)) return;
    }
    if (_running && _runningId == song.id) return;
    if (_running) {
      _pending = (song, data);
      return;
    }
    if (force) {
      unawaited(_run(song, data));
    } else {
      unawaited(_runWhenQuiet(song, data));
    }
  }

  /// Whisper uses a lot of CPU, which can make playback stutter: while music
  /// plays it waits for a pause, unless the phone is charging.
  Future<void> _runWhenQuiet(Song song, LyricsData data) async {
    final audio = appContainer?.read(audioServiceProvider);
    bool playing() => audio?.handler.playing ?? false;
    if (playing() && !await NativeBridge.isCharging()) {
      _log('waiting for a pause before syncing "${song.title}"');
      _waiting = (song, data);
      _waitSub ??= audio!.handler.playingStream.listen((on) async {
        final w = _waiting;
        if (w == null) return;
        if (!on || await NativeBridge.isCharging()) {
          _waiting = null;
          request(w.$1, w.$2);
        }
      });
      return;
    }
    PlaybackLog.add('auto-sync start: ${song.title}');
    await _run(song, data);
    PlaybackLog.add('auto-sync end');
  }

  (Song, LyricsData)? _waiting;
  StreamSubscription<bool>? _waitSub;

  Future<void> _run(Song song, LyricsData data) async {
    _running = true;
    _runningId = song.id;
    final tmpDir = await getTemporaryDirectory();
    final ext = song.filePath.split('.').last.toLowerCase();
    // Copy to a path without spaces: the converter splits its command on
    // spaces, and would otherwise also write a .wav next to the original.
    final tmp = File('${tmpDir.path}/autosync_${song.id}.$ext');
    try {
      final modelPath = await _controller.getPath(_model);
      if (!File(modelPath).existsSync()) {
        _emit(song, AutoSyncPhase.downloadingModel, progress: 0,
            message: 'Downloading the sync engine (one time, ~140 MB)…');
        await _download(_model.modelUri, modelPath, (p) {
          _emit(song, AutoSyncPhase.downloadingModel, progress: p,
              message: 'Downloading the sync engine… ${(p * 100).round()}%');
        });
      }

      _engineReady = true;
      _emit(song, AutoSyncPhase.listening, progress: 0, message: 'Listening to the song to sync the lyrics…');
      await File(song.filePath).copy(tmp.path);
      final started = DateTime.now();
      final result = await _controller.transcribe(
        model: _model,
        audioPath: tmp.path,
        lang: _guessLanguage(data),
        withSegments: true,
        splitOnWord: true,
        suppressNonSpeechTokens: true,
        maxContext: 0, // stops one misheard phrase repeating all song long
        // NO onProgress: whisper_ggml frees that native callback when the job
        // ends, but whisper.cpp can still fire it afterwards → the whole app
        // aborts ("Callback invoked after it has been deleted"), killing playback.
      );
      final segments = result?.transcription.segments ?? const [];
      _log('heard ${segments.length} words in ${DateTime.now().difference(started).inSeconds}s');

      final aligned = LyricsAligner.align(
        data.lines,
        [for (final s in segments) HeardWord(s.text, s.fromTs)],
      );
      if (aligned == null) {
        _gaveUp.add(song.id);
        _emit(song, AutoSyncPhase.failed,
            message: "Couldn't hear the vocals clearly enough to sync automatically. Use Sync to do it by hand.");
        return;
      }

      final synced = LyricsData(
        lines: aligned,
        synced: true,
        source: data.source,
        provider: 'Auto-synced',
        parts: data.parts, // headers stay out of the aligner, then come back
        meta: data.meta,
      );
      final res = await LyricsService.instance.save(song, synced, requestPermission: false);
      _emit(song, AutoSyncPhase.done,
          message: res.savedToFile ? 'Auto-synced and saved into the song file' : 'Auto-synced');
      _log('synced "${song.title}" (${aligned.length} lines)');
    } catch (e) {
      _log('failed: $e');
      _gaveUp.add(song.id);
      _emit(song, AutoSyncPhase.failed, message: 'Auto-sync failed: $e');
    } finally {
      for (final f in [tmp, File('${tmp.path}.wav')]) {
        try {
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
      _running = false;
      _runningId = null;
      final next = _pending;
      _pending = null;
      if (next != null) request(next.$1, next.$2);
    }
  }

  void _emit(Song s, AutoSyncPhase phase, {double? progress, String? message}) =>
      _status.add(AutoSyncStatus(s.id, phase, progress: progress, message: message));

  /// Mostly Arabic letters → 'ar', otherwise English (Whisper is told the
  /// language so it doesn't waste time detecting it).
  static String _guessLanguage(LyricsData data) {
    final text = data.lines.map((l) => l.text).join(' ');
    final arabic = RegExp(r'[؀-ۿ]').allMatches(text).length;
    final letters = RegExp(r'\p{L}', unicode: true).allMatches(text).length;
    return letters > 0 && arabic / letters > 0.3 ? 'ar' : 'en';
  }

  static Future<void> _download(Uri uri, String dest, void Function(double) onProgress) async {
    final client = HttpClient();
    final part = File('$dest.part');
    try {
      final req = await client.getUrl(uri);
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('model download: HTTP ${res.statusCode}');
      final total = res.contentLength;
      var got = 0;
      var lastReport = DateTime(0);
      final sink = part.openWrite();
      await for (final chunk in res) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0 && DateTime.now().difference(lastReport).inMilliseconds > 300) {
          lastReport = DateTime.now();
          onProgress(got / total);
        }
      }
      await sink.close();
      if (total > 0 && got != total) throw const HttpException('model download incomplete');
      await part.rename(dest);
    } finally {
      client.close(force: true);
      if (part.existsSync()) {
        try {
          part.deleteSync();
        } catch (_) {}
      }
    }
  }
}
