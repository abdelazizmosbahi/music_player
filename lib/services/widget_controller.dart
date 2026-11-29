import 'dart:io';
import 'dart:typed_data';
import 'package:audio_service/audio_service.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'audio_handler.dart';
import 'native_bridge.dart';

/// Keeps the home-screen widgets (Widgets.kt) in sync with playback:
/// song, cover, play state and the current lyric line.
class WidgetController {
  WidgetController._();

  static String? _songId;
  static String _line = '';
  static bool _playing = false;

  static void init(LocalWaveAudioHandler handler) {
    if (!Platform.isAndroid) return;

    handler.mediaItem.listen((item) => _onItem(item));
    handler.playingStream.distinct().listen((p) {
      _playing = p;
      _push(handler.mediaItem.value);
    });
  }

  static Future<void> _onItem(MediaItem? item) async {
    if (item == null) return;
    final id = item.extras?['id'] as String?;
    final realArtist = item.extras?['artist'] as String? ?? item.artist ?? '';
    // The notification shows the lyric line in place of the artist.
    final line = (item.artist != null && item.artist != realArtist) ? item.artist! : '';

    if (id != _songId) {
      _songId = id;
      _line = line;
      Uint8List? art;
      final songId = int.tryParse(id ?? '');
      if (songId != null) {
        try {
          art = await OnAudioQuery().queryArtwork(songId, ArtworkType.AUDIO, size: 300, quality: 90);
        } catch (_) {}
      }
      await NativeBridge.widgetUpdate(
        title: item.title,
        artist: realArtist,
        line: line,
        playing: _playing,
        art: (art != null && art.isNotEmpty) ? art : null,
        clearArt: art == null || art.isEmpty,
      );
    } else if (line != _line) {
      _line = line;
      _push(item);
    }
  }

  static void _push(MediaItem? item) {
    if (item == null) return;
    NativeBridge.widgetUpdate(
      title: item.title,
      artist: item.extras?['artist'] as String? ?? item.artist ?? '',
      line: _line,
      playing: _playing,
    );
  }
}
