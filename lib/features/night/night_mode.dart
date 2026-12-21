import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../services/audio_handler.dart';

/// Night mode: loud peaks softened, the screen dimmed, a pure black
/// player, and with the sleep timer a slow fade-out at the end.
/// Everything goes back to normal when you turn it off, or at 7:00.
class NightMode {
  static const _ch = MethodChannel('localwave/native');
  static const _kOn = 'night_mode_on';
  static const _kSince = 'night_mode_since';
  static const morningHour = 7;

  static final on = ValueNotifier<bool>(false);
  static LocalWaveAudioHandler? _h;
  static Timer? _morning;
  static StreamSubscription<int>? _sleepSub;

  static Future<void> start(LocalWaveAudioHandler h) async {
    _h = h;
    h.onAudioSession = (id) {
      if (on.value) _limit(id, true);
    };
    final p = await SharedPreferences.getInstance();
    if (!(p.getBool(_kOn) ?? false) || !AppFeatures.isOn(Feature.nightMode)) return;
    final since = DateTime.tryParse(p.getString(_kSince) ?? '');
    // Turned on last night and it's morning now: back to normal.
    if (since != null && DateTime.now().isAfter(_nextMorning(since))) {
      await set(false);
    } else {
      await set(true);
    }
  }

  static DateTime _nextMorning(DateTime from) {
    var m = DateTime(from.year, from.month, from.day, morningHour);
    if (!m.isAfter(from)) m = m.add(const Duration(days: 1));
    return m;
  }

  static Future<void> _limit(int session, bool enable) =>
      _ch.invokeMethod('nightLimiter', {'session': session, 'on': enable}).catchError((_) => null);

  static Future<void> set(bool enable) async {
    on.value = enable;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kOn, enable);
    if (enable && p.getString(_kSince) == null) await p.setString(_kSince, DateTime.now().toIso8601String());
    if (!enable) await p.remove(_kSince);
    for (final s in _h?.audioSessions ?? const <int>{}) {
      await _limit(s, enable);
    }
    await _ch.invokeMethod('setBrightness', {'value': enable ? 0.08 : -1.0}).catchError((_) => null);
    _morning?.cancel();
    await _sleepSub?.cancel();
    _sleepSub = null;
    if (enable) {
      final since = DateTime.tryParse(p.getString(_kSince) ?? '') ?? DateTime.now();
      _morning = Timer(_nextMorning(since).difference(DateTime.now()), () => set(false));
      // Sleep timer: fade out over the last minute instead of stopping dead.
      final timer = appContainer?.read(sleepTimerServiceProvider);
      _sleepSub = timer?.remainingSecondsStream.listen((left) {
        if (!(timer.isActive)) return;
        if (left <= 60 && left > 0) unawaited(_h?.setFade(left / 60));
      });
    } else {
      await _h?.setFade(1);
    }
  }

  /// After the sleep timer has paused playback: normal volume for next time.
  static Future<void> afterSleep() async {
    if (on.value) await _h?.setFade(1);
  }
}

/// Song menu → Night mode switch.
class NightModeTile extends StatelessWidget {
  const NightModeTile({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: NightMode.on,
      builder: (_, night, __) => SwitchListTile(
        secondary: const Icon(Icons.bedtime_rounded),
        title: const Text('Night mode'),
        subtitle: const Text('Softer peaks, dim screen, black player, fades out with the sleep timer. Off at 7:00'),
        value: night,
        onChanged: (v) => NightMode.set(v),
      ),
    );
  }
}
