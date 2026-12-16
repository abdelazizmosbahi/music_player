import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:on_audio_query/on_audio_query.dart';
import '../core/theme/app_colors.dart';
import '../data/models/song.dart';

/// Covers set in LocalWave (Edit song info, Fix info, album cover). They win
/// over Android's media index, which keeps showing the old picture.
class CustomCovers {
  CustomCovers._();
  static final Map<int, String> _paths = {};

  static String? of(int id) => _paths[id];

  static void set(int id, String? path) {
    final p = (path == null || path.isEmpty || path.startsWith('content:')) ? null : path;
    if (_paths[id] == p) return;
    if (p == null) {
      _paths.remove(id);
    } else {
      _paths[id] = p;
    }
    ArtworkCache.forget(id);
  }

  /// Called whenever the song list is (re)loaded.
  static void setAll(List<Song> songs) {
    for (final s in songs) {
      final id = int.tryParse(s.id);
      if (id != null) set(id, s.albumArtPath);
    }
  }
}

/// App-wide memory cache of small cover images. Each cover is asked from
/// Android once; afterwards it shows instantly (no re-query on every rebuild,
/// which made lists flicker and stutter).
class ArtworkCache {
  ArtworkCache._();
  static const _max = 500;
  static final _cache = LinkedHashMap<int, Uint8List?>();
  static final _inflight = <int, Future<Uint8List?>>{};
  static final _query = OnAudioQuery();

  static bool has(int id) => _cache.containsKey(id);

  /// Drop a song's cached thumbnail (after its cover was changed).
  static void forget(int id) {
    final had = _cache.containsKey(id);
    _cache.remove(id);
    _inflight.remove(id);
    if (had) changes.value++;
  }

  /// Bumped when a cached cover is dropped, so visible tiles reload it.
  static final changes = ValueNotifier<int>(0);

  static Future<Uint8List?> _custom(int id) async {
    final p = CustomCovers.of(id);
    if (p == null) return null;
    try {
      final f = File(p);
      if (await f.exists()) return await f.readAsBytes();
    } catch (_) {}
    return null;
  }

  static Uint8List? peek(int id) {
    final v = _cache.remove(id);
    if (v != null || _cache.containsKey(id)) return v;
    _cache[id] = v; // keep LRU order
    return v;
  }

  static Future<Uint8List?> load(int id) {
    if (_cache.containsKey(id)) return Future.value(peek(id));
    return _inflight[id] ??= _custom(id)
        .then<Uint8List?>((c) async => c ?? await _query.queryArtwork(id, ArtworkType.AUDIO, size: 200, quality: 85))
        .then<Uint8List?>((b) => (b == null || b.isEmpty) ? null : b)
        .catchError((_) => null)
        .then((b) {
      _cache[id] = b;
      if (_cache.length > _max) _cache.remove(_cache.keys.first);
      _inflight.remove(id);
      return b;
    });
  }
}

class AlbumArtPlaceholder extends StatefulWidget {
  final double size;
  final String? title;
  final int? songId;
  final BorderRadius borderRadius;
  final IconData icon;

  const AlbumArtPlaceholder({
    super.key,
    this.size = 48,
    this.title,
    this.songId,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
    this.icon = Icons.music_note_rounded,
  });

  @override
  State<AlbumArtPlaceholder> createState() => _AlbumArtPlaceholderState();
}

class _AlbumArtPlaceholderState extends State<AlbumArtPlaceholder> {
  Uint8List? _bytes;
  int? _for;

  @override
  void initState() {
    super.initState();
    ArtworkCache.changes.addListener(_onCoversChanged);
    _resolve();
  }

  @override
  void dispose() {
    ArtworkCache.changes.removeListener(_onCoversChanged);
    super.dispose();
  }

  void _onCoversChanged() {
    final id = widget.songId;
    if (id == null || ArtworkCache.has(id)) return;
    ArtworkCache.load(id).then((b) {
      if (mounted && _for == id) setState(() => _bytes = b);
    });
  }

  @override
  void didUpdateWidget(covariant AlbumArtPlaceholder old) {
    super.didUpdateWidget(old);
    if (old.songId != widget.songId) _resolve();
  }

  void _resolve() {
    final id = widget.songId;
    _for = id;
    if (id == null) {
      _bytes = null;
      return;
    }
    if (ArtworkCache.has(id)) {
      _bytes = ArtworkCache.peek(id); // instant, no flicker
      return;
    }
    _bytes = null;
    ArtworkCache.load(id).then((b) {
      if (mounted && _for == id && b != null) setState(() => _bytes = b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final b = _bytes;
    if (b == null) return _buildGradient();
    final px = (widget.size * MediaQuery.devicePixelRatioOf(context)).round();
    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: Image.memory(
        b,
        width: widget.size,
        height: widget.size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: px,
        filterQuality: FilterQuality.medium,
      ),
    );
  }

  Widget _buildGradient() {
    final gradient = AppColors.gradientFromString(widget.title ?? 'music');
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(gradient: gradient, borderRadius: widget.borderRadius),
      child: Center(
        child: Icon(widget.icon, color: Colors.white.withValues(alpha: 0.7), size: widget.size * 0.4),
      ),
    );
  }
}

Color colorFromString(String input) {
  final hash = input.hashCode;
  final hue = (hash % 360).abs().toDouble();
  return HSLColor.fromAHSL(1.0, hue, 0.65, 0.55).toColor();
}

Color randomColor() {
  final random = Random();
  return HSLColor.fromAHSL(1.0, random.nextDouble() * 360, 0.6, 0.6).toColor();
}
