import 'loudness_service.dart';
import 'backup_service.dart';
import 'dart:async';
import 'package:flutter/widgets.dart';
import '../providers/media_provider.dart';
import 'native_bridge.dart';

/// Keeps the library in step with the phone without the user asking:
/// rescans in the background when Android's music index changes (a new
/// download, files copied or deleted) and when the app comes back to the
/// front. One scan at a time; lists reload only if something changed.
class AutoRescan with WidgetsBindingObserver {
  AutoRescan._();
  static final instance = AutoRescan._();

  Timer? _debounce;
  bool _running = false;
  bool _again = false;
  bool _syncFirst = true;
  /// Completes after the first library scan (the restore offer waits for it).
  final firstScan = Completer<void>();

  void start() {
    WidgetsBinding.instance.addObserver(this);
    NativeBridge.setCallHandler((call) async {
      if (call.method == 'mediaChanged') schedule(sync: false);
      return null;
    });
    schedule(); // first folder sync (also starts watching the folders)
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) schedule();
    if (state == AppLifecycleState.paused) BackupService.save();
  }

  /// [sync]: first look on the storage for files Android hasn't indexed.
  void schedule({bool sync = true, Duration delay = const Duration(milliseconds: 500)}) {
    if (sync) _syncFirst = true;
    _debounce?.cancel();
    _debounce = Timer(delay, _run);
  }

  Future<void> _run() async {
    if (_running) {
      _again = true; // something changed during the scan: one more after it
      return;
    }
    _running = true;
    try {
      if (_syncFirst) {
        _syncFirst = false;
        await NativeBridge.syncFolders();
      }
      await rescanInBackground(onlyIfChanged: true);
      // Measure the loudness of songs not measured yet (in the background).
      final c = appContainer;
      if (c != null) {
        final audio = c.read(audioServiceProvider);
        LoudnessService.instance.isPlaying = () => audio.handler.playing;
        LoudnessService.instance.scan(await c.read(mediaRepositoryProvider).getAllSongs());
      }
    } catch (_) {
    } finally {
      if (!firstScan.isCompleted) firstScan.complete();
      _running = false;
      if (_again) {
        _again = false;
        schedule(sync: false);
      }
    }
  }
}
