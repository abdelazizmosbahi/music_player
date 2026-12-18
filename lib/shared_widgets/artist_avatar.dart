import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme/app_colors.dart';
import 'dart:io';
import '../services/artist_image_service.dart';
import '../services/custom_artist_photos.dart';

/// Round artist photo: the one picked by the user if any, else the one from
/// Deezer (cached on the phone), with an initial letter as placeholder while
/// loading or when no photo exists.
class ArtistAvatar extends ConsumerWidget {
  final String name;
  final double size;
  const ArtistAvatar({super.key, required this.name, this.size = 56});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<int>(
      valueListenable: CustomArtistPhotos.changes,
      builder: (context, _, __) {
        final custom = CustomArtistPhotos.of(name);
        if (custom != null) {
          return ClipOval(
            child: Image.file(
              File(custom),
              key: ValueKey(custom),
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * 3).round(),
              errorBuilder: (_, __, ___) => _network(ref),
            ),
          );
        }
        return _network(ref);
      },
    );
  }

  Widget _network(WidgetRef ref) {
    final url = ref.watch(artistImageProvider(name)).valueOrNull;
    final hue = (name.hashCode % 360).abs().toDouble();
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            HSLColor.fromAHSL(1, hue, 0.45, 0.38).toColor(),
            HSLColor.fromAHSL(1, (hue + 40) % 360, 0.45, 0.2).toColor(),
          ],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        name.isNotEmpty ? name.characters.first.toUpperCase() : '?',
        style: TextStyle(color: Colors.white, fontSize: size * 0.42, fontWeight: FontWeight.w700),
      ),
    );
    if (url == null) return placeholder;
    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        memCacheWidth: (size * 3).round(),
        placeholder: (_, __) => placeholder,
        errorWidget: (_, __, ___) => placeholder,
        fadeInDuration: const Duration(milliseconds: 250),
      ),
    );
  }
}

/// Neutral color used behind artist headers.
const artistHeaderShade = AppColors.card;
