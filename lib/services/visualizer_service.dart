import 'dart:async';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import '../providers/media_provider.dart';

/// Spectrum levels (0..1, low → high frequencies) for the visual player styles.
///
/// Uses Android's Visualizer on the player's audio session when the
/// microphone permission is granted (required by Android for that API —
/// nothing is recorded). Otherwise falls back to a music-like simulation.
class VisualizerService {
  VisualizerService._();
  static const bands = 48;
  static const _method = MethodChannel('localwave/native');
  static const _events = EventChannel('localwave/visualizer');

  /// True when the bars follow the real sound (not simulated).
  static bool isReal = false;

  static Future<bool> ensurePermission({bool ask = false}) async {
    if (await Permission.microphone.isGranted) return true;
    if (!ask) return false;
    return (await Permission.microphone.request()).isGranted;
  }
}

/// Smoothed spectrum stream; active only while a widget watches it.
final visualizerProvider = StreamProvider.autoDispose<List<double>>((ref) {
  final audio = ref.watch(audioServiceProvider);
  final controller = StreamController<List<double>>();
  final smooth = List<double>.filled(VisualizerService.bands, 0);
  var target = List<double>.filled(VisualizerService.bands, 0);
  StreamSubscription? nativeSub;
  int? session;
  final rnd = Random();
  var t = 0.0;

  Future<void> attach() async {
    final id = audio.player.androidAudioSessionId;
    if (id == null || id == session) return;
    if (!await VisualizerService.ensurePermission()) {
      VisualizerService.isReal = false;
      return;
    }
    final ok = await VisualizerService._method
            .invokeMethod<bool>('visualizerStart', {'session': id})
            .catchError((_) => false) ??
        false;
    VisualizerService.isReal = ok;
    if (ok) session = id;
  }

  nativeSub = VisualizerService._events.receiveBroadcastStream().listen((e) {
    final list = (e as List).cast<double>();
    if (list.length == VisualizerService.bands) target = list;
  }, onError: (_) {});

  // Re-attach after crossfades (the active player — and its session — changes).
  final songSub = audio.currentSongStream.listen((_) => attach());
  attach();

  // 60 fps animation: ease toward the latest levels (rise fast, fall slowly).
  final ticker = Timer.periodic(const Duration(milliseconds: 16), (_) {
    t += 0.016;
    final playing = audio.isPlaying;
    for (var i = 0; i < VisualizerService.bands; i++) {
      double goal;
      if (!playing) {
        goal = 0;
      } else if (VisualizerService.isReal) {
        goal = target[i];
      } else {
        // Simulation: bass-heavy, beat-like motion with a little randomness.
        final x = i / VisualizerService.bands;
        final beat = pow(max(0.0, sin(t * 2 * pi * 1.9)), 6).toDouble();
        goal = ((1 - x) * 0.55 * (0.5 + beat) +
                0.25 * (0.5 + 0.5 * sin(t * (3 + x * 9) + i)) +
                rnd.nextDouble() * 0.12)
            .clamp(0.0, 1.0);
      }
      final k = goal > smooth[i] ? 0.45 : 0.08;
      smooth[i] += (goal - smooth[i]) * k;
    }
    if (!controller.isClosed) controller.add(List<double>.from(smooth));
  });

  ref.onDispose(() {
    ticker.cancel();
    songSub.cancel();
    nativeSub?.cancel();
    VisualizerService._method.invokeMethod('visualizerStop').catchError((_) => null);
    controller.close();
  });
  return controller.stream;
});
