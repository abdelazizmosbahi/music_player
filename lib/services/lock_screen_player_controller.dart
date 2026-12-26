import '../features/stems/stems_player.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../features/lock_screen/lock_screen_player.dart';
import 'audio_handler.dart';
import 'lyrics_settings.dart';
import 'native_bridge.dart';

/// Shows [LockScreenPlayer] over the lock screen when the screen turns off
/// while music plays. The native side (MainActivity) watches SCREEN_OFF /
/// USER_PRESENT and calls back into Dart.
class LockScreenPlayerController {
  LockScreenPlayerController._();

  static final navigatorKey = GlobalKey<NavigatorState>();
  static Route<void>? _route;
  static bool _armed = false;

  static void init(LocalWaveAudioHandler handler) {
    NativeBridge.setCallHandler((call) async {
      switch (call.method) {
        case 'showLockPlayer':
          _show();
          break;
        case 'hideLockPlayer':
          _hide();
          break;
      }
      return null;
    });

    void update() {
      // The song playing, or its stems.
      final stems = StemsPlayer.instance;
      final armed = LyricsSettingsNotifier.instance.current.lockScreenPlayer &&
          ((handler.player.playing && handler.currentSong != null) || (stems.ready && stems.playing));
      if (armed != _armed) {
        _armed = armed;
        NativeBridge.setLockPlayerArmed(armed);
      }
    }

    handler.playingStream.listen((_) => update());
    StemsPlayer.instance.addListener(update);
    LyricsSettingsNotifier.instance.addListener((_) => update());
  }

  static void _show() {
    if (_route != null) return;
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    final route = PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (_, __, ___) => const LockScreenPlayer(),
    );
    _route = route;
    nav.push(route).then((_) {
      _route = null;
      // Closed from Flutter (back button): let the normal lock screen show.
      NativeBridge.closeLockPlayer();
    });
  }

  static void _hide() {
    final route = _route;
    final nav = navigatorKey.currentState;
    if (route == null || nav == null) return;
    if (route.isActive) nav.removeRoute(route);
    _route = null;
  }
}
