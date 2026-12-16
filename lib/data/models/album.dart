import 'song.dart';

class Album {
  final String id;
  final String title;
  final String artist;
  final String? albumArtPath;
  final List<Song> songs;

  const Album({
    required this.id,
    required this.title,
    required this.artist,
    this.albumArtPath,
    this.songs = const [],
  });

  int get songCount => songs.length;

  /// The song whose cover stands for the album: one with a cover set in the
  /// app (the album's custom cover) if any, else the first track.
  Song? get coverSong =>
      songs.where((s) => s.albumArtPath != null && s.albumArtPath == albumArtPath).firstOrNull ?? songs.firstOrNull;

  Duration get totalDuration {
    return songs.fold(Duration.zero, (sum, song) => sum + song.duration);
  }

  Album copyWith({
    String? id,
    String? title,
    String? artist,
    String? albumArtPath,
    bool clearAlbumArt = false,
    List<Song>? songs,
  }) {
    return Album(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      albumArtPath: clearAlbumArt ? null : (albumArtPath ?? this.albumArtPath),
      songs: songs ?? this.songs,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'albumArtPath': albumArtPath,
    };
  }

  factory Album.fromMap(Map<String, dynamic> map, {List<Song> songs = const []}) {
    return Album(
      id: map['id'] as String,
      title: (map['title'] as String?) ?? 'Unknown Album',
      artist: (map['artist'] as String?) ?? 'Unknown Artist',
      albumArtPath: map['albumArtPath'] as String?,
      songs: songs,
    );
  }

  static bool _isUnknown(String s) {
    final l = s.trim().toLowerCase();
    return l.isEmpty || l == '<unknown>' || l.startsWith('unknown');
  }

  /// Track number from a "08. Title" / "08 - Title" style filename (999 if none).
  static int _trackNo(Song s) {
    final name = s.filePath.split(RegExp(r'[\\/]')).last;
    final m = RegExp(r'^(\d{1,3})[\s.\-_]').firstMatch(name);
    return m != null ? int.parse(m[1]!) : 999;
  }

  /// Main artist ("Justin Bieber, Future" → "Justin Bieber").
  static String _mainArtist(String a) =>
      a.split(RegExp(r'\s*(,|&|;| x | feat\.? | ft\.? )\s*', caseSensitive: false)).first.trim();

  /// Groups songs into albums by album NAME (not album+artist, which split
  /// albums with featured artists into many fake albums).
  static List<Album> fromSongs(List<Song> songs) {
    final map = <String, List<Song>>{};
    for (final song in songs) {
      final key = _isUnknown(song.album) ? '\u0000unknown' : song.album.trim().toLowerCase();
      map.putIfAbsent(key, () => []).add(song);
    }

    final albums = map.entries.map((entry) {
      final list = [...entry.value]
        ..sort((a, b) {
          final t = _trackNo(a).compareTo(_trackNo(b));
          return t != 0 ? t : a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      final unknown = entry.key == '\u0000unknown';

      // Album artist = most common main artist; "Various Artists" if mixed.
      final counts = <String, int>{};
      for (final s in list) {
        if (_isUnknown(s.artist)) continue;
        final a = _mainArtist(s.artist);
        counts[a] = (counts[a] ?? 0) + 1;
      }
      var artist = 'Unknown Artist';
      if (counts.isNotEmpty) {
        final top = counts.entries.reduce((a, b) => a.value >= b.value ? a : b);
        artist = top.value * 2 >= list.length ? top.key : 'Various Artists';
      }

      // Cover: prefer a song with a custom cover, else the first track.
      final withArt = list.where((s) => s.albumArtPath != null).toList();
      return Album(
        id: unknown ? 'unknown' : entry.key.hashCode.toString(),
        title: unknown ? 'Unknown Album' : list.first.album.trim(),
        artist: artist,
        albumArtPath: withArt.isNotEmpty ? withArt.first.albumArtPath : null,
        songs: list,
      );
    }).toList();

    albums.sort((a, b) {
      // Unknown Album last, otherwise alphabetical.
      if (a.id == 'unknown') return 1;
      if (b.id == 'unknown') return -1;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return albums;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Album && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
