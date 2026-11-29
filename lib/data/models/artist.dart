import 'album.dart';
import 'song.dart';

class Artist {
  final String id;
  final String name;
  final String? avatarPath;
  final List<Song> songs;

  const Artist({
    required this.id,
    required this.name,
    this.avatarPath,
    this.songs = const [],
  });

  int get songCount => songs.length;

  List<Album> get albums => Album.fromSongs(songs);

  Artist copyWith({
    String? id,
    String? name,
    String? avatarPath,
    bool clearAvatar = false,
    List<Song>? songs,
  }) {
    return Artist(
      id: id ?? this.id,
      name: name ?? this.name,
      avatarPath: clearAvatar ? null : (avatarPath ?? this.avatarPath),
      songs: songs ?? this.songs,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'avatarPath': avatarPath,
    };
  }

  factory Artist.fromMap(Map<String, dynamic> map, {List<Song> songs = const []}) {
    return Artist(
      id: map['id'] as String,
      name: (map['name'] as String?) ?? 'Unknown Artist',
      avatarPath: map['avatarPath'] as String?,
      songs: songs,
    );
  }

  /// Groups a list of songs into artists.
  /// Main artist of a credit: "Justin Bieber, Future" / "A feat. B" / "A & B" → "A".
  static String mainArtist(String credit) {
    final a = credit.trim();
    if (a.isEmpty || a == '<unknown>' || a.toLowerCase().startsWith('unknown')) return 'Unknown Artist';
    return a.split(RegExp(r'\s*(,|;|&| x | feat\.? | ft\.? | featuring )\s*', caseSensitive: false)).first.trim();
  }

  /// Groups songs by MAIN artist, so features don't create extra artists.
  static List<Artist> fromSongs(List<Song> songs) {
    final map = <String, List<Song>>{};
    final display = <String, String>{};
    for (final song in songs) {
      final name = mainArtist(song.artist);
      final key = name.toLowerCase();
      display.putIfAbsent(key, () => name);
      map.putIfAbsent(key, () => []).add(song);
    }

    return map.entries.map((entry) {
      final songsList = entry.value;
      final name = display[entry.key]!;
      return Artist(
        id: entry.key.hashCode.toString(),
        name: name,
        avatarPath: songsList.first.albumArtPath,
        songs: songsList,
      );
    }).toList()
      ..sort((a, b) {
        if (a.name == 'Unknown Artist') return 1;
        if (b.name == 'Unknown Artist') return -1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Artist && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
