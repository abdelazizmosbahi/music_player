import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/services/web_lyrics_sources.dart';

/// Item 14: pages with several versions of one song (raw wikitext saved in
/// test/fixtures/bieberpedia, as the pages were on 2026-12-21).
BieberpediaInfo parse(String name) => BieberpediaSource.parseWikitext(
    name, File('test/fixtures/bieberpedia/$name.wiki').readAsStringSync());

void main() {
  test('Supermodel: four tabbed versions, each with lyrics and artists', () {
    final i = parse('Supermodel');
    expect(i.versions.map((v) => v.name).toList(), ['V3 (Tyga)', 'V2 (Tyga)', 'V1 (2014)', 'Demo']);
    for (final v in i.versions) {
      expect(v.lyrics, isNotNull, reason: v.name);
    }
    expect(i.versions[0].artists, 'Tyga feat. Justin Bieber');
    expect(i.versions[2].artists, 'Justin Bieber feat. Tyga');
    // Part headers are kept for item 12.
    expect(i.versions[0].lyrics, contains('[Intro: Justin Bieber]'));
    // Not chosen: no lyrics used yet.
    expect(i.lyrics, isNull);
    final picked = i.pick('V1 (2014)');
    expect(picked.lyrics, i.versions[2].lyrics);
    expect(picked.chosen, 'V1 (2014)');
  });

  test('Children: album + demo tabs, different lyrics', () {
    final i = parse('Children');
    expect(i.versions.map((v) => v.name).toList(), ['Purpose', 'Demo']);
    expect(i.versions[0].lyrics, isNot(i.versions[1].lyrics));
    expect(i.pick('Demo').lyrics, i.versions[1].lyrics);
  });

  test('Single-version pages keep working as before', () {
    for (final name in ['Sorry', 'Yummy']) {
      final i = parse(name);
      expect(i.multi, isFalse, reason: name);
      expect(i.lyrics, isNotNull, reason: name);
      expect(i.description, isNotNull, reason: name);
      expect(i.pick('anything').lyrics, i.lyrics);
    }
  });
}
