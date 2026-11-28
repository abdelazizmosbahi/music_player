import 'dart:async';
import 'dart:typed_data';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'audio_handler.dart';
import 'lyrics_settings.dart';
import 'native_bridge.dart';

/// Keeps the floating vinyl bubble (VinylBubble.kt) in sync with playback:
/// shows it while a song is loaded, spins it while playing, and handles its
/// taps (play/pause) and dismissal.
class VinylBubbleController {
  VinylBubbleController._();

  static LocalWaveAudioHandler? _h;
  static String? _songId;
  static bool _dismissed = false; // dropped on ✕ — hidden until the next song
  static bool _shown = false;

  static void init(LocalWaveAudioHandler handler) {
    _h = handler;

    NativeBridge.setCallHandler((call) async {
      switch (call.method) {
        case 'bubbleToggle':
          if (handler.player.playing) {
            await handler.pause();
          } else {
            await handler.play();
          }
          break;
        case 'bubbleDismissed':
          _dismissed = true;
          _shown = false;
          break;
      }
    });

    handler.mediaItem.map((i) => i?.extras?['id'] as String?).distinct().listen((id) {
      if (id != _songId) {
        _songId = id;
        _dismissed = false;
        _push(newSong: true);
      }
    });

    handler.playingStream.distinct().listen((playing) {
      if (_shown) {
        NativeBridge.bubblePlaying(playing);
      } else {
        _push(newSong: true);
      }
    });

    handler.processingStateStream.listen((s) {
      if (s == ProcessingState.idle && !handler.player.playing && handler.currentSong == null) {
        _hide();
      }
    });

    LyricsSettingsNotifier.instance.addListener((_) => _push(newSong: true), fireImmediately: false);
  }

  static Future<void> _push({bool newSong = false}) async {
    final h = _h;
    if (h == null) return;
    final song = h.currentSong;
    if (!LyricsSettingsNotifier.instance.current.floatingBubble || song == null || _dismissed) {
      _hide();
      return;
    }
    Uint8List? art;
    if (newSong) {
      final id = int.tryParse(song.id);
      if (id != null) {
        try {
          art = await OnAudioQuery().queryArtwork(id, ArtworkType.AUDIO, size: 240, quality: 90);
        } catch (_) {}
      }
      if (song.id != h.currentSong?.id) return; // song changed meanwhile
    }
    _shown = await NativeBridge.bubbleUpdate(
      title: song.title,
      artist: song.artist,
      playing: h.player.playing,
      art: (art != null && art.isNotEmpty) ? art : null,
      clearArt: newSong && (art == null || art.isEmpty),
    );
  }

  static void _hide() {
    if (!_shown) return;
    _shown = false;
    NativeBridge.bubbleHide();
  }
}
