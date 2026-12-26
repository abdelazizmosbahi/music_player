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
  static Future<void> writeEmbeddedLyrics(String filePath, String lyrics, {String? id}) async {
    await _channel.invokeMethod<bool>('writeLyrics', {'path': filePath, 'lyrics': lyrics, 'id': id});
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
    bool removeArt = false,
    String? id, // the song's media id: Android asks the user to allow the change
  }) async {
    await _channel.invokeMethod<bool>('writeTags', {
      'id': id,
      'removeArt': removeArt,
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

  /// One Android dialog to allow changing all these songs (before a batch).
  static Future<bool> requestWrite(List<String> ids) async =>
      await _channel.invokeMethod<bool>('requestWrite', {'ids': ids}) ?? false;

  /// Lengths in ms of audio files (-1 = unreadable), for files Android's
  /// index has no duration for.
  static Future<Map<String, int>> probeDurations(List<String> paths) async {
    if (paths.isEmpty) return const {};
    try {
      final r = await _channel.invokeMethod<Map<dynamic, dynamic>>('probeDurations', {'paths': paths});
      return {for (final e in (r ?? const {}).entries) e.key as String: (e.value as num).toInt()};
    } catch (_) {
      return const {};
    }
  }

  /// Deletes a song file from the phone. Throws [PlatformException] on failure.
  static Future<void> deleteSong(String id, String path) =>
      _channel.invokeMethod<bool>('deleteSong', {'id': id, 'path': path});

  /// Renames a song file inside its folder ([name] includes the extension).
  /// Returns the new path and media id. Throws [PlatformException] on failure.
  static Future<({String path, String? id})> renameSong(String id, String path, String name) async {
    final r = await _channel.invokeMapMethod<String, dynamic>('renameSong', {'id': id, 'path': path, 'name': name});
    return (path: r?['path'] as String? ?? path, id: r?['id'] as String?);
  }

  /// Moves a song file into [folder]. Returns the new path and media id.
  /// Throws [PlatformException] with a readable message on failure.
  static Future<({String path, String? id})> moveSong(String id, String path, String folder) async {
    final r = await _channel.invokeMapMethod<String, dynamic>('moveSong', {'id': id, 'path': path, 'folder': folder});
    return (path: r?['path'] as String? ?? path, id: r?['id'] as String?);
  }

  /// Adds a new file to Android's media library.
  /// Asks Android to index audio files it doesn't know yet (copied by USB,
  /// some downloads) and watches the music folders while the app runs.
  /// Returns how many new files were found.
  /// Tags read from the files themselves (for WAV, which Android's index
  /// can't read). Embedded covers are saved into [artDir]; 'art' is the path.
  static Future<Map<String, Map<String, dynamic>>> readTags(List<String> paths, {String? artDir}) async {
    if (paths.isEmpty) return {};
    try {
      final r = await _channel.invokeMethod<Map>('readTags', {'paths': paths, 'artDir': artDir});
      return {for (final e in (r ?? {}).entries) e.key as String: Map<String, dynamic>.from(e.value as Map)};
    } catch (_) {
      return {};
    }
  }

  static Future<bool> isCharging() async {
    try {
      return await _channel.invokeMethod<bool>('isCharging') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<int> syncFolders() async {
    try {
      return await _channel.invokeMethod<int>('syncFolders') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> scanFile(String path) async {
    try {
      await _channel.invokeMethod<void>('scanFile', {'path': path});
    } catch (_) {}
  }

  /// Opens the phone's file manager at the folder holding [path].
  static Future<bool> openFolder(String path) async {
    try {
      return await _channel.invokeMethod<bool>('openFolder', {'path': path}) ?? false;
    } catch (_) {
      return false;
    }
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
