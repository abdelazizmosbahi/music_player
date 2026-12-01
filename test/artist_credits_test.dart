import 'package:flutter_test/flutter_test.dart';
import 'package:localwave/data/models/artist_credits.dart';

void main() {
  void check(String artist, String title, String main, List<String> feat) {
    final c = ArtistCredits.parse(artist, title);
    expect(c.main, main, reason: artist);
    expect(c.featured, feat, reason: artist);
  }

  test('credits', () {
    check('Justin Bieber ft. Poo Bear', 'Hard 2 Face Reality', 'Justin Bieber', ['Poo Bear']);
    check('Justin Bieber feat. Future & Gunna', 'x', 'Justin Bieber', ['Future', 'Gunna']);
    check('Justin Bieber, Daniel Caesar, Giveon', 'Peaches', 'Justin Bieber', ['Daniel Caesar', 'Giveon']);
    check('Justin Bieber', 'Peaches (feat. Daniel Caesar & Giveon)', 'Justin Bieber', ['Daniel Caesar', 'Giveon']);
    check('Justin Bieber (Featuring Chance the Rapper)', 'x', 'Justin Bieber', ['Chance the Rapper']);
    check('AC/DC', 'Thunderstruck', 'AC/DC', []);
    check('Lil Nas X', 'Montero', 'Lil Nas X', []);
    check('Simon and Garfunkel', 'x', 'Simon and Garfunkel', []);
    check('Skrillex x Justin Bieber', 'x', 'Skrillex', ['Justin Bieber']);
    check('Justin Bieber ft. Poo Bear', 'Song (feat. Poo Bear)', 'Justin Bieber', ['Poo Bear']);
    check('<unknown>', 'x', 'Unknown Artist', []);
  });
}
