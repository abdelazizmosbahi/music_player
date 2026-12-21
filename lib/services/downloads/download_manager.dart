import 'dart:async';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/media_provider.dart';
import '../native_bridge.dart';
import '../song_file_actions.dart';
import 'free_music_sources.dart';
import 'link_resolver.dart';

enum DownloadState { waiting, downloading, paused, converting, done, failed, cancelled }

class DownloadTask {
  final String id;
  final String title, artist, album, genre, year;
  final String url; // file to fetch
  final String sourceExt; // its extension
  final String? coverUrl;
  final DownloadFormat format;
  DownloadState state = DownloadState.waiting;
  double progress = 0; // 0..1 (download part)
  String? error;
  String? savedPath;
  bool _cancel = false;
  bool _pause = false;

  DownloadTask({
    required this.title,
    required this.artist,
    required this.album,
    required this.genre,
    required this.year,
    required this.url,
    required this.sourceExt,
    required this.format,
    this.coverUrl,
  }) : id = '${DateTime.now().microsecondsSinceEpoch}_${url.hashCode}';

  bool get active =>
      state == DownloadState.waiting ||
      state == DownloadState.downloading ||
      state == DownloadState.paused ||
      state == DownloadState.converting;
}

/// Downloads songs in the background (keeps going when you leave the screen),
/// two at a time, into the chosen folder and format, then adds them to the
/// library with their title, artist, album, year, genre and cover.
class DownloadManager extends ChangeNotifier {
  DownloadManager._();
  static final instance = DownloadManager._();

  final List<DownloadTask> tasks = [];
  int _running = 0;
  Timer? _rescan;

  // ── Settings ─────────────────────────────────────────────
  static const _kFolder = 'download_folder';
  static const _kFormat = 'download_format';
  static const _kSource = 'download_source';
  static const defaultFolder = '/storage/emulated/0/Music/LocalWave';

  Future<String> folder() async => (await SharedPreferences.getInstance()).getString(_kFolder) ?? defaultFolder;
  Future<void> setFolder(String f) async => (await SharedPreferences.getInstance()).setString(_kFolder, f);

  Future<DownloadFormat> format() async {
    final n = (await SharedPreferences.getInstance()).getString(_kFormat);
    return DownloadFormat.values.where((f) => f.name == n).firstOrNull ?? DownloadFormat.original;
  }

  Future<void> setFormat(DownloadFormat f) async => (await SharedPreferences.getInstance()).setString(_kFormat, f.name);

  Future<MusicSource> source() async {
    final n = (await SharedPreferences.getInstance()).getString(_kSource);
    return MusicSource.values.where((s) => s.name == n).firstOrNull ?? MusicSource.archive;
  }

  Future<void> setSource(MusicSource s) async => (await SharedPreferences.getInstance()).setString(_kSource, s.name);

  // ── Queue ────────────────────────────────────────────────
  int get activeCount => tasks.where((t) => t.active).length;

  /// Queues songs of a release. Returns how many were added.
  Future<int> addTracks(ReleaseDetail d, List<ReleaseTrack> tracks) async {
    final fmt = await format();
    var n = 0;
    for (final t in tracks) {
      final f = t.fileFor(fmt);
      if (f == null) continue;
      tasks.insert(
          0,
          DownloadTask(
            title: t.title,
            artist: t.artist,
            album: d.album,
            genre: d.genre,
            year: d.release.year,
            url: fileUrl(d.release.id, f.name),
            sourceExt: f.ext,
            format: fmt,
            coverUrl: d.coverUrl,
          ));
      n++;
    }
    notifyListeners();
    _pump();
    return n;
  }

  /// Queues a direct link to an audio file.
  Future<void> addLink(String url) async {
    final uri = Uri.parse(url.trim());
    final last = Uri.decodeComponent(uri.pathSegments.isEmpty ? 'song' : uri.pathSegments.last);
    final dot = last.lastIndexOf('.');
    final base = dot > 0 ? last.substring(0, dot) : last;
    final parts = base.replaceAll('_', ' ').split(' - ');
    tasks.insert(
        0,
        DownloadTask(
          title: (parts.length > 1 ? parts.sublist(1).join(' - ') : base).trim(),
          artist: parts.length > 1 ? parts.first.trim() : '',
          album: '',
          genre: '',
          year: '',
          url: uri.toString(),
          sourceExt: dot > 0 ? last.substring(dot + 1).toLowerCase() : 'mp3',
          format: await format(),
        ));
    notifyListeners();
    _pump();
  }

  /// Queues audio files found behind a pasted link (web page or direct file).
  Future<void> addFiles(List<PageAudio> files, {String album = ''}) async {
    final fmt = await format();
    for (final f in files) {
      tasks.insert(
          0,
          DownloadTask(
            title: f.title,
            artist: f.artist,
            album: album,
            genre: '',
            year: '',
            url: f.url,
            sourceExt: f.ext,
            format: fmt,
          ));
    }
    notifyListeners();
    _pump();
  }

  void cancel(DownloadTask t) {
    t._cancel = true;
    if (t.state == DownloadState.waiting || t.state == DownloadState.paused) {
      t.state = DownloadState.cancelled;
      _deletePart(t);
    }
    notifyListeners();
  }

  /// Pauses a download; the part already downloaded is kept.
  void pause(DownloadTask t) {
    if (t.state == DownloadState.waiting) {
      t.state = DownloadState.paused;
    } else if (t.state == DownloadState.downloading) {
      t._pause = true; // the download loop stops and marks it paused
    }
    notifyListeners();
  }

  /// Resumes a paused download from where it stopped.
  void resume(DownloadTask t) {
    if (t.state != DownloadState.paused) return;
    t
      .._pause = false
      ..state = DownloadState.waiting;
    notifyListeners();
    _pump();
  }

  Future<void> _deletePart(DownloadTask t) async {
    try {
      final f = File('${(await getTemporaryDirectory()).path}/dl_${t.id}.${t.sourceExt}');
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  void retry(DownloadTask t) {
    t
      .._cancel = false
      .._pause = false
      ..state = DownloadState.waiting
      ..error = null
      ..progress = 0;
    notifyListeners();
    _pump();
  }

  void clearFinished() {
    tasks.removeWhere((t) => !t.active);
    notifyListeners();
  }

  void _pump() {
    while (_running < 2) {
      final next = tasks.reversed.where((t) => t.state == DownloadState.waiting).firstOrNull;
      if (next == null) return;
      _running++;
      next.state = DownloadState.downloading;
      notifyListeners();
      _run(next).whenComplete(() {
        _running--;
        notifyListeners();
        _pump();
      });
    }
  }

  static String _safe(String s) =>
      s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  Future<void> _run(DownloadTask t) async {
    File? tmp;
    try {
      if (!await ensureMusicFileAccess()) {
        throw 'LocalWave needs "All files access" to save music';
      }
      final dir = Directory(await folder());
      if (!await dir.exists()) await dir.create(recursive: true);

      // 1. Download into the app's temp folder.
      final cache = await getTemporaryDirectory();
      tmp = File('${cache.path}/dl_${t.id}.${t.sourceExt}');
      final client = HttpClient()..userAgent = 'LocalWave music player';
      try {
        // Resume a paused download: ask only for the missing part.
        final have = await tmp.exists() ? await tmp.length() : 0;
        final req = await client.getUrl(Uri.parse(t.url));
        if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
        final res = await req.close();
        final resumed = have > 0 && res.statusCode == 206;
        if (res.statusCode != 200 && !resumed) {
          if (res.statusCode == 416 && have > 0) {
            await res.drain<void>(); // already complete
          } else {
            throw 'Server answered ${res.statusCode}';
          }
        }
        final type = res.headers.contentType?.mimeType ?? '';
        if (type.startsWith('text/')) throw 'This link is a web page, not an audio file';
        final start = resumed ? have : 0; // 200 = the site can't resume: start over
        final total = res.statusCode == 416 ? have : (res.contentLength < 0 ? -1 : start + res.contentLength);
        var got = start;
        final sink = tmp.openWrite(mode: resumed ? FileMode.append : FileMode.write);
        var lastNotify = DateTime.now();
        try {
          await for (final chunk in res) {
            if (t._cancel) throw const _Cancelled();
            if (t._pause) throw const _Paused();
            sink.add(chunk);
            got += chunk.length;
            if (total > 0 && DateTime.now().difference(lastNotify).inMilliseconds > 250) {
              t.progress = got / total;
              lastNotify = DateTime.now();
              notifyListeners();
            }
          }
        } finally {
          await sink.close();
        }
      } finally {
        client.close();
      }
      t.progress = 1;

      // 2. Convert when an M4A quality was chosen.
      final kbps = t.format.aacKbps;
      final ext = kbps != null ? 'm4a' : t.sourceExt;
      var name = _safe(t.artist.isEmpty ? t.title : '${t.artist} - ${t.title}');
      if (name.isEmpty) name = 'Song';
      var out = File('${dir.path}/$name.$ext');
      for (var i = 2; await out.exists(); i++) {
        out = File('${dir.path}/$name ($i).$ext');
      }
      if (kbps != null && t.sourceExt != 'm4a') {
        t.state = DownloadState.converting;
        notifyListeners();
        final conv = File('${cache.path}/dl_${t.id}.m4a');
        final session = await FFmpegKit.executeWithArguments(
            ['-y', '-i', tmp.path, '-vn', '-map_metadata', '-1', '-c:a', 'aac', '-b:a', '${kbps}k', conv.path]);
        if (!ReturnCode.isSuccess(await session.getReturnCode())) throw 'Conversion failed';
        await tmp.delete();
        tmp = conv;
      }
      if (t._cancel) throw const _Cancelled();
      await tmp.copy(out.path);
      await tmp.delete();
      tmp = null;
      t.savedPath = out.path;

      // 3. Tags + cover, then Android's media library picks it up.
      String? cover;
      if (t.coverUrl != null) cover = await _downloadCover(t.coverUrl!);
      try {
        await NativeBridge.writeTags(
          out.path,
          title: t.title,
          artist: t.artist.isEmpty ? null : t.artist,
          album: t.album.isEmpty ? null : t.album,
          genre: t.genre.isEmpty ? null : t.genre,
          year: RegExp(r'^\d{4}$').hasMatch(t.year) ? t.year : null,
          artPath: cover,
        );
      } catch (_) {
        await NativeBridge.scanFile(out.path); // tags failed: still add it to the library
      }
      t.state = DownloadState.done;
      _scheduleRescan();
    } on _Paused {
      t.state = DownloadState.paused; // the part file is kept for resuming
    } on _Cancelled {
      t.state = DownloadState.cancelled;
    } catch (e) {
      t
        ..state = DownloadState.failed
        ..error = e is SocketException ? 'No internet connection' : e.toString();
    } finally {
      if (tmp != null && t.state != DownloadState.paused && await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
    }
  }

  final Map<String, String?> _covers = {};

  Future<String?> _downloadCover(String url) async {
    if (_covers.containsKey(url)) return _covers[url];
    final client = HttpClient()..userAgent = 'LocalWave music player';
    try {
      final res = await (await client.getUrl(Uri.parse(url))).close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return _covers[url] = null;
      final ext = (res.headers.contentType?.subType ?? 'jpeg') == 'png' ? 'png' : 'jpg';
      final f = File('${(await getTemporaryDirectory()).path}/dlcover_${url.hashCode.abs()}.$ext');
      final sink = f.openWrite();
      await res.pipe(sink);
      return _covers[url] = f.path;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Adds new downloads to the library once a batch settles.
  void _scheduleRescan() {
    _rescan?.cancel();
    _rescan = Timer(Duration(seconds: activeCount == 0 ? 2 : 8), () => rescanInBackground());
  }
}

class _Paused implements Exception {
  const _Paused();
}

class _Cancelled implements Exception {
  const _Cancelled();
}

final downloadManagerProvider = ChangeNotifierProvider<DownloadManager>((ref) => DownloadManager.instance);
