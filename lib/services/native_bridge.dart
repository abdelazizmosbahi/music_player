import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';

/// Thin wrapper over the Kotlin side (android/app/src/main/kotlin/.../MainActivity.kt).
class NativeBridge {
  NativeBridge._();

  static const _channel = MethodChannel('localwave/native');

  /// Reads the lyrics tag (USLT / LYRICS / ©lyr) embedded in an audio file.
  static Future<String?> readEmbeddedLyrics(String filePath) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('readLyrics', {'path': filePath});
    } catch (_) {
      return null;
    }
  }

  /// Writes (or clears, when [lyrics] is empty) the lyrics tag of an audio file.
  /// Throws a [PlatformException] with a readable message on failure.
  static Future<void> writeEmbeddedLyrics(String filePath, String lyrics) async {
    await _channel.invokeMethod<bool>('writeLyrics', {'path': filePath, 'lyrics': lyrics});
  }

  /// Allows the current activity to be displayed on top of the lock screen.
  static Future<void> setShowWhenLocked(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setShowWhenLocked', {'enabled': enabled});
    } catch (_) {}
  }

  static Future<void> setKeepScreenOn(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setKeepScreenOn', {'enabled': enabled});
    } catch (_) {}
  }

  static final List<Future<dynamic> Function(MethodCall call)> _handlers = [];

  /// Adds a handler for calls coming from the Kotlin side (lock player,
  /// vinyl bubble, …). Every handler sees every call.
  static void setCallHandler(Future<dynamic> Function(MethodCall call) handler) {
    _handlers.add(handler);
    _channel.setMethodCallHandler((call) async {
      for (final h in _handlers) {
        await h(call);
      }
      return null;
    });
  }

  /// Shows/updates the floating vinyl bubble. Returns false if the
  /// "Display over other apps" permission is missing.
  static Future<bool> bubbleUpdate({
    required String title,
    required String artist,
    required bool playing,
    Uint8List? art,
    bool clearArt = false,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('bubbleUpdate', {
            'title': title,
            'artist': artist,
            'playing': playing,
            'art': art,
            'clearArt': clearArt,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Updates the home-screen widgets.
  static Future<void> widgetUpdate({
    required String title,
    required String artist,
    required String line,
    required bool playing,
    Uint8List? art,
    bool clearArt = false,
  }) =>
      _invoke('widgetUpdate', {
        'title': title,
        'artist': artist,
        'line': line,
        'playing': playing,
        'art': art,
        'clearArt': clearArt,
      });

  static Future<void> bubblePlaying(bool playing) => _invoke('bubblePlaying', {'playing': playing});
  static Future<void> bubbleHide() => _invoke('bubbleHide');

  /// When armed, turning the screen off opens the full-screen lock player.
  static Future<void> setLockPlayerArmed(bool armed) => _invoke('setLockPlayerArmed', {'armed': armed});

  /// Asks Android to unlock (shows PIN/pattern if the phone is secured).
  static Future<void> dismissKeyguard() => _invoke('dismissKeyguard');

  /// The lock player was closed from Flutter.
  static Future<void> closeLockPlayer() => _invoke('closeLockPlayer');

  static Future<void> _invoke(String method, [Map<String, dynamic>? args]) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod(method, args);
    } catch (_) {}
  }

  /// Writes edited song info into the audio file's tags (null = leave as is).
  /// Throws a [PlatformException] with a readable message on failure.
  static Future<void> writeTags(
    String filePath, {
    String? title,
    String? artist,
    String? album,
    String? genre,
    String? year,
    String? version,
    String? artPath,
  }) async {
    await _channel.invokeMethod<bool>('writeTags', {
      'path': filePath,
      'title': title,
      'artist': artist,
      'album': album,
      'genre': genre,
      'year': year,
      'version': version,
      'artPath': artPath,
    });
  }

  static Future<int> sdkInt() async {
    if (!Platform.isAndroid) return 0;
    try {
      return await _channel.invokeMethod<int>('sdkInt') ?? 0;
    } catch (_) {
      return 0;
    }
  }
}
