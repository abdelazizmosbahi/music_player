import 'package:localwave/features/collection/era_organizer.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/song.dart';
import 'package:localwave/features/collection/collection.dart';
import 'package:localwave/features/collection/tracker.dart';

Song song(String path, String title, int secs) => Song(
    id: '1', title: title, artist: 'Justin Bieber', album: '', filePath: path, duration: Duration(seconds: secs), dateAdded: DateTime(2026));

void main() {
  setUpAll(() {
    final raw = jsonDecode(File('assets/tracker.json').readAsStringSync()) as List;
    Tracker.setAll([for (final m in raw) TrackerSong.fromJson(m as Map)]);
  });

  test('the Dart reader gives the same songs as the built-in file', () {
    final csv = File("Justin Bieber's Unreleased Tracker - Unreleased songs.csv");
    if (!csv.existsSync()) return; // the sheet is the user's, not in git
    final songs = TrackerParser.parse(csv.readAsStringSync());
    final built = jsonDecode(File('assets/tracker.json').readAsStringSync()) as List;
    expect(songs.length, built.length);
    expect(songs.map((s) => '${s.era}|${s.title}|${s.length}'), [for (final m in built) '${m['era']}|${m['title']}|${m['len']}']);
    expect(songs.any((s) => jsonEncode(s.toJson()).contains('http')), isFalse);
    expect(Tracker.csvLink('https://docs.google.com/spreadsheets/d/AbC-1_x/edit#gid=123'),
        'https://docs.google.com/spreadsheets/d/AbC-1_x/export?format=csv&gid=123');
  });

  test('Bieberpedia or tracker era: the recording date decides', () {
    CollectionEra e(String k) => collectionEras.firstWhere((c) => c.key == k);
    expect(EraOrganizer.decideEra(e('bizzle'), e('changes'), '2015')!.era.key, 'bizzle');
    expect(EraOrganizer.decideEra(e('changes'), e('justice'), 'Aug 2020')!.era.key, 'justice'); // fits both: tracker
    expect(EraOrganizer.decideEra(e('justice'), e('postjustice'), null)!.era.key, 'postjustice');
    expect(EraOrganizer.decideEra(e('purpose'), null, null)!.era.key, 'purpose');
    expect(EraOrganizer.collectionEraOf('Rumoured EDM Album')!.key, 'purpose');
  });

  test('versions of an entry, with lengths', () {
    final purpose = collectionEras.firstWhere((e) => e.key == 'purpose');
    final v = Tracker.forEntry(const CollectionEntry('Hit The Ground', 'Unreleased'), purpose);
    expect(v.map((t) => t.length), containsAll(['3:55', '3:52']));
    final v1 = Tracker.forEntry(const CollectionEntry('Hit The Ground', 'Unreleased', version: 'V1'), purpose);
    expect(v1.single.length, '3:55');
    expect(v1.single.tagTitle, 'Hit The Ground [V1]');
    expect(v1.single.fileNameFor('Justin Bieber Hit The Ground [V1]'), 'Hit The Ground [V1]');
  });

  test('a new name keeps what the old one said about the take', () {
    TrackerSong t(String title) => TrackerSong('Justice', title);
    expect(t('Best Part').fileNameFor('Justin Bieber BEST PART (01) JB cut only'), 'Best Part (cut only)');
    expect(t('Just Like You (FT. POO BEAR)').fileNameFor('Justin Bieber ft. Pooh Bear Just Like You'), 'Just Like You (FT. POO BEAR)');
    expect(t('Children [V1]').fileNameFor('Justin Bieber CHILDREN (Acousitc)'), 'Children [V1] (Acousitc)');
    expect(t('Perfect Timing (FT. KHALIL)').fileNameFor('Justin Bieber PERFECT TIMING (01)feat KHALIL'), 'Perfect Timing (FT. KHALIL)');
    expect(t('La Bomba [V4] (FT. J BALVIN)').fileNameFor('Justin Bieber la bomba ft JBalvin'), 'La Bomba [V4] (FT. J BALVIN)');
    expect(t('Wife Me Up (FT. TY DOLLA \$IGN)').fileNameFor('Justin Bieber Wife Me Up feat Ty Dolla Sign'), 'Wife Me Up (FT. TY DOLLA \$IGN)');
    // Words already in the title don't come back after it.
    expect(t('Broken (FT. BLAKE KELLY) [OG]').fileNameFor('Broken (FT. BLAKE KELLY) [OG] (OG OG OG)'), 'Broken (FT. BLAKE KELLY) [OG]');
    expect(Tracker.ogKey('DONT GO JB STEMS 3 (Vocals)').startsWith(Tracker.ogKey('DONT GO JB STEMS 3.mp3')), isTrue);
    expect(t('Give It All To You').fileNameFor('Justin Bieber GIVE IT ALL TO YOU (01) JB writingonly'), 'Give It All To You (writingonly)');
  });

  test('Bieberpedia and tracker versions are paired by guest and original name', () {
    final changes = collectionEras.firstWhere((e) => e.key == 'changes');
    final bizzle = collectionEras.firstWhere((e) => e.key == 'bizzle');
    final cb = Tracker.forEntry(const CollectionEntry('Double Negative', 'Unreleased', version: 'V3', feat: 'Chris Brown', status: 'leaked'), changes);
    expect(cb.single.length, '3:08');
    expect(cb.single.title, contains('CHRIS BROWN'));
    final pb = Tracker.forEntry(
        const CollectionEntry('Double Negative', 'Unreleased', version: 'V2', notes: 'OG Filename: DOUBLE NEGATIVE (03) JB POO endofnight', status: 'leaked'),
        bizzle);
    expect(pb.single.title, contains('POO BEAR'));
  });

  test('a remix is never the plain song on Bieberpedia', () {
    final justice = collectionEras.firstWhere((e) => e.key == 'justice');
    final lists = {justice: [const CollectionEntry('Unstable', 'Justice', feat: 'The Kid LAROI')]};
    expect(EraOrganizer.bieberpediaEntryFor(const TrackerSong('Justice', 'Unstable (Khaled Remix) (FT. THE KID LAROI)'), lists), isNull);
    expect(EraOrganizer.bieberpediaEntryFor(const TrackerSong('Justice', 'Unstable (FT. THE KID LAROI)'), lists)?.title, 'Unstable');
  });

  test('credits and original names pick the right version', () {
    final cb = Tracker.forFile(song('/x/Justin Bieber - Double Negative [V1] (Chris Brown).mp3', 'Double Negative', 188))!;
    expect(cb.song.title, contains('CHRIS BROWN'));
    expect(cb.song.era, 'Changes');
    final v1 = Tracker.forFile(song('/x/Justin Bieber - Double Negative [V1].mp3', 'Double Negative [V1]', 181))!;
    expect(v1.song.version, 'V1');
    expect(v1.named, isTrue);
    expect(v1.song.era, 'bizzle');
    final m = Tracker.forFile(song('/x/Justin Bieber MOMENTS_9.24.21.mp3', 'Moments', 240))!;
    expect(m.sure, isTrue);
    expect(m.song.title, contains('9.24.21'));
    final r = Tracker.forFile(song('/x/Justin Bieber MOMENTS_-_J_COLE_RUFF.mp3', 'Moments', 276))!;
    expect(r.song.title, contains('[RUFF]'));
  });

  test('a file is found by its original name, or title and length', () {
    final og = Tracker.forFile(song('/x/Post Malone - No Reason (feat - JB) (Super Rough 1).mp3', 'No Reason', 199))!;
    expect(og.sure, isTrue);
    expect(og.song.version, 'V1');
    final byLen = Tracker.forFile(song('/x/Justin Bieber Hit The Ground [V1].mp3', 'Hit The Ground [V1]', 235))!;
    expect(byLen.song.version, 'V1');
    expect(byLen.sure, isTrue);
  });
}
