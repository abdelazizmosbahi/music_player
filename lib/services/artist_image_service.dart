import 'dart:convert';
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

  static String _key(String name) => 'artist_img_${name.toLowerCase()}';

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9؀-ۿ]+'), '');

  Future<String?> imageUrl(String artistName) {
    final name = artistName.trim();
    if (name.isEmpty || name.toLowerCase().startsWith('unknown') || name == '<unknown>') {
      return Future.value(null);
    }
    if (_memory.containsKey(name)) return Future.value(_memory[name]);
    return _inflight[name] ??= _lookup(name).then((url) {
      _memory[name] = url;
      return url;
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
      if (res.statusCode != 200) return null; // offline / error: try again later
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
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

final artistImageProvider = FutureProvider.family<String?, String>((ref, name) {
  return ArtistImageService.instance.imageUrl(name);
});
