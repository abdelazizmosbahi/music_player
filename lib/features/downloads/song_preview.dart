import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import '../../providers/media_provider.dart';
import '../../services/downloads/free_music_sources.dart';

/// One preview player for the Downloads pages (search results and albums).
class SongPreview {
  SongPreview._() {
    _player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) playing.value = null;
    });
  }
  static final instance = SongPreview._();

  final _player = AudioPlayer();

  /// The URL being previewed (null when nothing plays).
  final ValueNotifier<String?> playing = ValueNotifier(null);

  static String? urlFor(String releaseId, ReleaseTrack t) {
    final f = t.previewFile;
    return f == null ? null : fileUrl(releaseId, f.name);
  }

  /// Plays [url], or stops it if it is already playing. Returns false on error.
  Future<bool> toggle(String url) async {
    if (playing.value == url) {
      await stop();
      return true;
    }
    playing.value = url;
    final main = appContainer?.read(audioServiceProvider);
    if (main != null && main.isPlaying) await main.pause(); // don't play two songs at once
    try {
      await _player.setUrl(url);
      if (playing.value != url) return true; // another preview was started meanwhile
      await _player.play();
      return true;
    } catch (_) {
      if (playing.value == url) playing.value = null;
      return false;
    }
  }

  Future<void> stop() async {
    playing.value = null;
    await _player.stop();
  }
}
