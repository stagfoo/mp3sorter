import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/assign.dart';
import 'package:mp3sorter/core/discogs.dart';
import 'package:mp3sorter/core/evidence.dart';

// Hand-written in the shape of Discogs' documented /releases and
// /database/search answers (the API refuses unauthenticated requests, so no
// recorded fixture).
const release = '''
{"id": 12210929, "title": "Attention Attention", "year": 2018, "country": "US",
 "artists": [{"name": "Shinedown", "anv": "", "join": ""}],
 "tracklist": [
  {"position": "", "type_": "heading", "title": "Side A", "duration": ""},
  {"position": "A1", "type_": "track", "title": "Devil", "duration": "3:48"},
  {"position": "A2", "type_": "track", "title": "Kill Your Conscience", "duration": "4:00"},
  {"position": "B1", "type_": "track", "title": "Monsters", "duration": "3:47",
   "artists": [{"name": "Shinedown (2)", "anv": "", "join": ""}]},
  {"position": "B2", "type_": "track", "title": "Pyro", "duration": "4:20"}
 ]}
''';

void main() {
  test('parses a vinyl tracklist in order, skipping headings', () {
    final r = parseDiscogsRelease(release)!;
    expect(r.id, 'discogs:12210929');
    expect(r.artist, 'Shinedown');
    expect(r.year, 2018);
    expect([for (final t in r.tracks) t.position], [1, 2, 3, 4]);
    expect(r.tracks[2].artist, isNull, reason: '"Shinedown (2)" is the album artist');
    expect(r.tracks[3].seconds, 260);
  });

  test('disc prefixes number each disc on its own', () {
    final r = parseDiscogsRelease('''{"id":1,"title":"X","tracklist":[
      {"position":"1-1","type_":"track","title":"a"},{"position":"1-2","type_":"track","title":"b"},
      {"position":"2-1","type_":"track","title":"c"}]}''')!;
    expect([for (final t in r.tracks) (t.disc, t.position)], [(1, 1), (1, 2), (2, 1)]);
  });

  test('search hits split "Artist - Title"', () {
    final h = parseDiscogsSearch(
        '{"results":[{"id":5,"title":"Shinedown (2) - Us And Them","year":"2005"}]}');
    expect(h.single.artist, 'Shinedown');
    expect(h.single.title, 'Us And Them');
    expect(h.single.year, 2005);
  });

  test('a matched release gives Discogs evidence', () {
    final r = parseDiscogsRelease(release)!;
    final files = [
      const FileFacts(path: '/a/01 devil.mp3', title: 'Devil', seconds: 228, trackNumber: 1),
      const FileFacts(path: '/a/04 pyro.mp3', title: 'Pyro', seconds: 261, trackNumber: 4),
    ];
    final a = assignTracks(files, r.tracks);
    expect(a.pairs['/a/04 pyro.mp3']!.$1.title, 'Pyro');
  });

  test('evidence source names Discogs', () {
    expect(EvidenceSource.discogs.offline, isFalse);
  });
}
