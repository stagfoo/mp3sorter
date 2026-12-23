import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/assign.dart';
import 'package:mp3sorter/core/discography.dart';
import 'package:mp3sorter/core/discography_tree.dart';

void main() {
  const artist = MbArtist('a1', 'Shinedown');
  MbReleaseGroup g(String id, String title, String type, int year) =>
      MbReleaseGroup(id, title, type: type, year: year);

  test('songKey drops version tails', () {
    expect(songKey('Second Chance (Radio Edit)'), songKey('Second Chance'));
    expect(songKey('Devour - Single Version'), songKey('Devour'));
    expect(songKey('Sound of Madness [Remastered]'), songKey('sound of madness'));
    expect(songKey('Simple Man'), isNot(songKey('Second Chance')));
  });

  test('singles from albums are told apart from non-album singles', () {
    final tree = DiscographyTree(artist, [
      g('al', 'The Sound of Madness', 'Album', 2008),
      g('s1', 'Second Chance (Radio Edit)', 'Single', 2008),
      g('s2', 'Sound of Madness', 'Single', 2009),
      g('s3', 'Diamond Eyes (Boom-Lay Boom-Lay Boom)', 'Single', 2010),
      g('s4', 'Atlas Falls', 'Single', 2021),
      g('s5', 'Devour / Junkies for Fame', 'Single', 2008),
    ]);
    tree.markAlbumSingles({
      'al': ['Devour', 'Second Chance', 'Sound of Madness'],
    });
    bool of(String id) => tree.nodeFor(id)!.albumSingle;
    expect(of('s1'), isTrue); // a track on the album
    expect(of('s2'), isTrue); // the title track
    expect(of('s3'), isFalse); // brackets dropped, still not on it
    expect(of('s4'), isFalse);
    expect(of('s5'), isTrue); // double A-side, one side on the album
  });

  test('an edition shows only when the matched release differs from the group', () {
    final tree = DiscographyTree(artist, [g('al', 'Amaryllis', 'Album', 2012)]);
    const none = Assignment({}, [], 0);
    tree.place('Amaryllis', const AlbumMatch(
        release: MbRelease('r1', 'Amaryllis', releaseGroupId: 'al'), assignment: none, confidence: 0.9));
    tree.place('Amaryllis Deluxe', const AlbumMatch(
        release: MbRelease('r2', 'Amaryllis (Deluxe Edition)', releaseGroupId: 'al'),
        assignment: none,
        confidence: 0.8));
    final n = tree.nodeFor('al')!;
    expect(n.folders.keys, ['Amaryllis', 'Amaryllis Deluxe']);
    expect(n.editions, {'Amaryllis Deluxe': 'Amaryllis (Deluxe Edition)'});
  });
}
