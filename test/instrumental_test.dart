import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/song.dart';
import 'package:localwave/features/instrumental/instrumental.dart';

Song _s(String title, String path, int secs, {String artist = 'Justin Bieber', String album = ''}) => Song(
    id: path, title: title, artist: artist, album: album, filePath: path,
    duration: Duration(seconds: secs), dateAdded: DateTime(2020));

void main() {
  test('instrumentals find their songs', () {
    final all = [
      _s('Peaches', '/m/Peaches (feat. Daniel Caesar & GIVĒON).mp3', 198),
      _s('12 Peaches (Instrumental)', '/BIEBS/ins/ins/12 Peaches (Instrumental).wav', 198, artist: '<unknown>'),
      _s('Watch Out for This (feat. Busy Signal) [Bumaye]', '/m/07. Watch Out.mp3', 268, artist: 'Major Lazer'),
      _s('Watch Out For This', '/m/Watch Out For This (Bumaye) - Instrumental.mp3', 270, artist: 'Major Lazer'),
      _s('JB_Never_Say_Never_InstrumentalWithBGVm4a', '/m/JB_Never_Say_Never_InstrumentalWithBGVm4a.wav', 230),
      _s('Never Say Never (feat. Jaden Smith)', '/m/NEVER SAY NEVER.mp3', 227),
      _s('Only You (Instrumental)', '/m/11 Only You.mp3', 218, artist: 'Metro Boomin'),
      _s('Sorry', '/m/Sorry.mp3', 200),
    ];
    String? ins(String vocalPath) => Instrumentals.auto(all)[vocalPath];
    expect(ins('/m/Peaches (feat. Daniel Caesar & GIVĒON).mp3'), '/BIEBS/ins/ins/12 Peaches (Instrumental).wav');
    expect(ins('/m/07. Watch Out.mp3'), '/m/Watch Out For This (Bumaye) - Instrumental.mp3');
    expect(ins('/m/NEVER SAY NEVER.mp3'), '/m/JB_Never_Say_Never_InstrumentalWithBGVm4a.wav');
    expect(ins('/m/Sorry.mp3'), isNull);
    expect(Instrumentals.isInstrumental(all[1]), isTrue);
    expect(Instrumentals.isInstrumental(all[7]), isFalse);
    expect(Instrumentals.vocalOf(all[1], all)?.title, 'Peaches');
  });
}
