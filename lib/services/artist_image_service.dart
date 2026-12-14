import 'dart:convert';
import 'app_features.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Official artist photos from Deezer's public API (no key needed).
/// Looked up once per artist, only when an artist is shown, then cached
/// (the URL here; the image itself by the image cache).
class ArtistImageService {
  ArtistImageService._();
  static final instance = ArtistImageService._();

  final Map<String, String?> _memory = {};
  final Map<String, Future<String?>> _inflight = {};
  final Map<String, DateTime> _failedAt = {};

  static String _key(String name) => 'artist_img_${name.toLowerCase()}';

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9؀-ۿ]+'), '');

  Future<String?> imageUrl(String artistName) {
    final name = artistName.trim();
    if (name.isEmpty || name.toLowerCase().startsWith('unknown') || name == '<unknown>') {
      return Future.value(null);
    }
    if (_memory.containsKey(name)) return Future.value(_memory[name]);
    // After a network failure, wait a bit before trying this artist again.
    final failedAt = _failedAt[name];
    if (failedAt != null && DateTime.now().difference(failedAt) < const Duration(seconds: 30)) {
      return Future.value(null);
    }
    return _inflight[name] ??= _lookup(name).then((url) {
      _memory[name] = url;
      _failedAt.remove(name);
      return url;
    }, onError: (Object e) {
      // Network error: NOT remembered, so the photo is fetched once online.
      _failedAt[name] = DateTime.now();
      return null;
    }).whenComplete(() {
      _inflight.remove(name); // block body: an arrow would deadlock whenComplete
    });
  }

  Future<String?> _lookup(String name) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_key(name));
    if (saved != null) return saved.isEmpty ? null : saved;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.https('api.deezer.com', '/search/artist', {'q': name, 'limit': '5'}));
      final res = await req.close().timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}'); // try again later
      final body = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
      final want = _norm(name);
      String? url;
      for (final a in (body['data'] as List? ?? const [])) {
        final m = a as Map<String, dynamic>;
        if (_norm(m['name'] as String? ?? '') == want) {
          url = (m['picture_xl'] ?? m['picture_big']) as String?;
          // Deezer's placeholder for artists without a photo.
          if (url != null && url.contains('/artist//')) url = null;
          break;
        }
      }
      await prefs.setString(_key(name), url ?? '');
      return url;
    } catch (e) {
      debugPrint('[ArtistImage] $name: $e');
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
}

// autoDispose: a failed (offline) lookup is retried the next time the artist
// is shown, instead of staying blank until the app restarts.
final artistImageProvider = FutureProvider.autoDispose.family<String?, String>((ref, name) {
  if (!ref.watch(featureProvider(Feature.artistPhotos))) return Future.value(null);
  return ArtistImageService.instance.imageUrl(name);
});
