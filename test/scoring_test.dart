import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/assign.dart';
import 'package:mp3sorter/core/evidence.dart';
import 'package:mp3sorter/core/fuzzy.dart';

void main() {
  group('fuzzy names', () {
    test('folds case, accents, "&", "The" and snake case', () {
      expect(normaliseName('The Beatles'), 'beatles');
      expect(normaliseName('Simon & Garfunkel'), normaliseName('simon_and_garfunkel'));
      expect(normaliseName('Beyoncé'), 'beyonce');
      expect(normaliseName('Woman [atqUZe2bjWE]'), 'woman');
      expect(normaliseName('Abbey Road (Remastered 2009)'), 'abbey road');
    });

    test('a typo in a folder name still links to the artist', () {
      expect(sameName('wolfmothrr', 'Wolfmother'), isTrue);
      expect(sameName('shinedown', 'Shinedown'), isTrue);
      expect(sameName('ATTENTION ATTENTION', 'Attention Attention'), isTrue);
      expect(sameName('acdc', 'AC/DC'), isTrue);
    });

    test('different artists stay apart', () {
      expect(sameName('Shinedown', 'Sevendust'), isFalse);
      expect(sameName('Muse', 'Mew'), isFalse);
      expect(sameName('Adele', 'Air'), isFalse);
    });

    test('an edition suffix does not make a different album', () {
      expect(sameName('Planet Zero', 'Planet Zero (Deluxe Edition)'), isTrue);
    });

    test('clusters keep the carefully typed spelling', () {
      final c = clusterNames(['shinedown', 'Shinedown', 'SHINEDOWN', 'Shinedown', 'Adele']);
      expect(c.length, 2);
      expect(c.first.best, 'Shinedown');
      expect(c.first.count, 4);
    });
  });

  group('Bayesian combination', () {
    test('a lone filename guess stays unsure; a tag is trusted', () {
      final f = combine(Field.artist, [const Evidence(Field.artist, 'Shinedown', EvidenceSource.filename)]);
      expect(f.single.probability, closeTo(0.6, 0.01));
      final t = combine(Field.artist, [const Evidence(Field.artist, 'Shinedown', EvidenceSource.currentTag)]);
      expect(t.single.probability, closeTo(0.92, 0.01));
    });

    test('independent sources that agree add up', () {
      final b = combine(Field.artist, const [
        Evidence(Field.artist, 'shinedown', EvidenceSource.folderPath),
        Evidence(Field.artist, 'Shinedown', EvidenceSource.filename),
        Evidence(Field.artist, 'Shinedown', EvidenceSource.siblingConsensus),
      ]);
      expect(b.length, 1, reason: 'spelling variants are one value');
      expect(b.first.probability, greaterThan(0.99));
      // The display spelling comes from the most reliable source.
      expect(b.first.value, 'Shinedown');
      expect(b.first.reasons.first, startsWith('Other tracks'));
    });

    test('disagreement splits the vote, the stronger side wins', () {
      final b = combine(Field.album, const [
        Evidence(Field.album, 'Us and Them', EvidenceSource.currentTag),
        Evidence(Field.album, 'Leave a Whisper', EvidenceSource.folderPath),
      ]);
      expect(b.first.value, 'Us and Them');
      expect(b.first.probability, lessThan(0.92));
      expect(b.last.value, 'Leave a Whisper');
    });

    test('one source family voting twice counts once', () {
      final once = combine(Field.year, const [Evidence(Field.year, 2005, EvidenceSource.filename)]);
      final twice = combine(Field.year, const [
        Evidence(Field.year, 2005, EvidenceSource.filename),
        Evidence(Field.year, 2005, EvidenceSource.filename),
      ]);
      expect(twice.first.probability, closeTo(once.first.probability, 1e-9));
    });

    test('titles need an exact match: Fake is not Fade', () {
      final b = combine(Field.title, const [
        Evidence(Field.title, 'Fake', EvidenceSource.currentTag),
        Evidence(Field.title, 'Fade', EvidenceSource.filename),
      ]);
      expect(b.length, 2);
    });

    test('strength scales a source down', () {
      final weak = combine(Field.album, const [
        Evidence(Field.album, 'X', EvidenceSource.discography, strength: 0.5),
      ]);
      expect(weak.first.probability, closeTo(0.45, 0.01));
    });
  });

  group('tracklist assignment', () {
    test('hungarian finds the cheapest one-to-one pairing', () {
      final pick = hungarian([
        [4, 1, 3],
        [2, 0, 5],
        [3, 2, 2],
      ]);
      // Greedy would give row 1 column 1 and leave row 0 worse off.
      expect(pick, [1, 0, 2]);
    });

    test('rectangular: more files than tracks leaves the extra out', () {
      final pick = hungarian([
        [0.1],
        [0.9],
      ]);
      expect(pick, [0, -1]);
    });

    test('files land on the right tracks by title and length', () {
      const tracks = [
        ReleaseTrack(position: 1, title: 'Devil', seconds: 220),
        ReleaseTrack(position: 2, title: 'Black Soul', seconds: 210),
        ReleaseTrack(position: 3, title: 'Monsters', seconds: 211),
      ];
      const files = [
        FileFacts(path: 'monsters.mp3', title: 'monsters', seconds: 212),
        FileFacts(path: 'devil.mp3', title: 'devil', seconds: 219),
        FileFacts(path: 'black_soul.mp3', title: 'black soul', seconds: 210),
        FileFacts(path: 'bonus.mp3', title: 'Something Else', seconds: 400),
      ];
      final a = assignTracks(files, tracks);
      expect(a.pairs['monsters.mp3']!.$1.position, 3);
      expect(a.pairs['devil.mp3']!.$1.position, 1);
      expect(a.pairs['black_soul.mp3']!.$1.position, 2);
      expect(a.unmatchedFiles, ['bonus.mp3']);
      expect(a.confidence, greaterThan(0.6));
      expect(a.confidence, lessThan(0.9), reason: 'one file of four is unexplained');
    });

    test('a few favourites from a big box set are still a confident match', () {
      final tracks = [
        for (var i = 1; i <= 84; i++) ReleaseTrack(position: i, title: 'Song $i', seconds: 150 + i * 3),
      ];
      final files = [
        for (final i in [3, 17, 40, 41, 66, 80])
          FileFacts(path: 's$i.mp3', title: 'song $i', seconds: 150 + i * 3),
      ];
      final a = assignTracks(files, tracks);
      expect(a.pairs.length, 6);
      expect(a.confidence, greaterThan(0.5), reason: 'every file fits its track');
      // Ranking still prefers a release the folder fills.
      final small = assignTracks(files, [
        for (final i in [3, 17, 40, 41, 66, 80]) ReleaseTrack(position: i, title: 'Song $i', seconds: 150 + i * 3),
      ]);
      expect(small.rank, greaterThan(a.rank));
    });

    test('lengths alone tell untitled files apart', () {
      const tracks = [
        ReleaseTrack(position: 1, title: 'A', seconds: 100),
        ReleaseTrack(position: 2, title: 'B', seconds: 300),
      ];
      const files = [
        FileFacts(path: 'x', seconds: 301),
        FileFacts(path: 'y', seconds: 99),
      ];
      final a = assignTracks(files, tracks);
      expect(a.pairs['x']!.$1.position, 2);
      expect(a.pairs['y']!.$1.position, 1);
    });
  });
}
