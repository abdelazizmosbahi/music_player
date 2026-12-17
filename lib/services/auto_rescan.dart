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
  DateTime _last = DateTime.now();

  void start() {
    WidgetsBinding.instance.addObserver(this);
    NativeBridge.setCallHandler((call) async {
      if (call.method == 'mediaChanged') schedule();
      return null;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && DateTime.now().difference(_last) > const Duration(seconds: 20)) {
      schedule();
    }
  }

  void schedule({Duration delay = const Duration(seconds: 2)}) {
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
      await rescanInBackground(onlyIfChanged: true);
    } catch (_) {
    } finally {
      _last = DateTime.now();
      _running = false;
      if (_again) {
        _again = false;
        schedule();
      }
    }
  }
}
