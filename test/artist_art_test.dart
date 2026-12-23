import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/artist_art.dart';
import 'package:mp3sorter/core/discography.dart';
import 'package:mp3sorter/core/discography_tree.dart';
import 'package:mp3sorter/core/net.dart';
import 'package:mp3sorter/ui/radial_view.dart';

const body = '{"data":[{"name":"Elder","picture_big":"https://x/artist/aa/500.jpg"},'
    '{"name":"Black Moon Cult","picture_big":"https://x/artist//500.jpg"},'
    '{"name":"The Shinedown","picture_big":"https://x/artist/bb/500.jpg"}]}';

void main() {
  test('only the artist itself counts, and an empty photo is none', () {
    expect(pickArtistPicture(body, 'Black Moon Cult'), isNull);
    expect(pickArtistPicture(body, 'Shinedown'), 'https://x/artist/bb/500.jpg');
    expect(pickArtistPicture(body, 'Elder'), 'https://x/artist/aa/500.jpg');
    expect(pickArtistPicture(body, 'Nobody'), isNull);
    expect(pickArtistPicture('not json', 'Elder'), isNull);
  });

  test('photos are fetched once, then served from disk; no photo is remembered', () async {
    final dir = await Directory.systemTemp.createTemp('art');
    addTearDown(() => dir.delete(recursive: true));
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(20, 0)]);
    var calls = 0;
    Future<FetchResult> fetch(Uri u) async {
      calls++;
      if (u.host == 'api.deezer.com') return FetchResult(200, Uint8List.fromList(body.codeUnits));
      return FetchResult(200, jpeg);
    }

    final art = ArtistArt(dir: dir, fetch: fetch, pacer: Pacer(interval: Duration.zero));
    expect(await art.artist('Elder'), isNotNull);
    expect(calls, 2);
    expect(await art.artist('elder'), isNotNull);
    expect(calls, 2);
    expect(await art.artist('Black Moon Cult'), isNull);
    expect(await art.artist('Black Moon Cult'), isNull);
    expect(calls, 3);
  });

  test('radial layout groups branches and keeps nodes apart', () {
    final nodes = [
      for (var i = 0; i < 30; i++)
        TreeNode(MbReleaseGroup('g$i', 'Album $i', type: i.isEven ? 'Album' : 'EP', year: 2000 + i)),
    ];
    final l = RadialLayout(nodes);
    expect(l.spots.length, 30);
    expect(l.twoRings, isTrue);
    // Studio albums first, oldest first.
    expect(l.spots.first.$1.group.id, 'g0');
    for (var i = 0; i < l.spots.length; i++) {
      for (var j = i + 1; j < l.spots.length; j++) {
        expect((l.spots[i].$2 - l.spots[j].$2).distance, greaterThan(50));
      }
    }
  });
}
