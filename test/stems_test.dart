import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/features/stems/stems.dart';

void main() {
  test('stem parts are named without the song, mix left out', () {
    final d = Directory.systemTemp.createTempSync('stems');
    for (final n in ['_allinit_mix.mp3', 'allinit_backingvocals.mp3', 'allinit_synthbass.mp3', 'allinit_vocals.mp3', 'allinit_synth2.mp3', 'source.txt']) {
      File('${d.path}/$n').writeAsStringSync('x');
    }
    expect(Stems.list(d.path).map((s) => s.label), ['Backing vocals', 'Synth 2', 'Synth bass', 'Vocals']);
    final g = Directory.systemTemp.createTempSync('stems');
    for (final n in ['Ghost Bass.wav', 'Ghost Piano Guitar.wav', 'Ghost Vocals.wav']) {
      File('${g.path}/$n').writeAsStringSync('x');
    }
    expect(Stems.list(g.path).map((s) => s.label), ['Bass', 'Piano guitar', 'Vocals']);
    expect(Stems.key('What Do You Mean? (Acoustic Version)'), Stems.key('What Do You Mean (Acoustic Version)'));
  });
}
