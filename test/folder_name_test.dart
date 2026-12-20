import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/guess.dart';

void main() {
  // Real folder names from the collection.
  test('disc folders', () {
    expect(parseFolderName('CD_1_L_').disc, 1);
    expect(parseFolderName('CD_2_320_').disc, 2);
    expect(parseFolderName('Disc 2').disc, 2);
    expect(parseFolderName('CD1').disc, 1);
  });

  test('category shelves inside an artist folder', () {
    expect(parseFolderName('singles_ep_s').category, isTrue);
    expect(parseFolderName('albums').category, isTrue);
    expect(parseFolderName('Singles & EPs').category, isTrue);
  });

  test('scene noise, years and ids come off', () {
    final a = parseFolderName('2009_Sigh_No_More_2CD_');
    expect(a.name, 'Sigh No More');
    expect(a.year, 2009);
    expect(parseFolderName('2012_Babel_L_').name, 'Babel');
    final e = parseFolderName('2008_Lend_Me_Your_Eyes_EP_VBR_173-192_');
    expect(e.name, 'Lend Me Your Eyes EP');
    expect(e.year, 2008);
    expect(parseFolderName('2022_planet-zero_293263').name, 'Planet Zero');
    expect(parseFolderName('zomg_').name, 'Zomg');
  });

  test('artist and album in one name', () {
    final b = parseFolderName('bliss_n_eso-2013-circus_in_the_sky');
    expect(b.artist, 'Bliss N Eso');
    expect(b.year, 2013);
    expect(b.name, 'Circus In The Sky');
    final f = parseFolderName('frank_sinatra-my_way_50th_anniversary_edition_2019_mp3_320kbps_hunter_');
    expect(f.artist, 'Frank Sinatra');
    expect(f.year, 2019);
    expect(f.name, startsWith('My Way 50th Anniversary Edition'));
    final d = parseFolderName('Wolfmother - Cosmic Egg (2009)');
    expect(d.artist, 'Wolfmother');
    expect(d.name, 'Cosmic Egg');
    expect(d.year, 2009);
  });

  test('an artist folder with a year range', () {
    final m = parseFolderName('mumford_and_sons_2008-2012_');
    expect(m.name, 'Mumford And Sons');
    expect(m.year, 2008);
  });

  test('plain names are left as typed', () {
    expect(parseFolderName('AC/DC').name, 'AC/DC');
    expect(parseFolderName('shinedown').name, 'Shinedown');
    expect(parseFolderName('Music').name, isNull);
  });

  test('a leading year before " - " is the year, not the artist', () {
    final f = parseFolderName('2018 - Attention Attention');
    expect(f.artist, isNull);
    expect(f.year, 2018);
    expect(f.name, 'Attention Attention');
    expect(parseFolderName('(2005) - Us and Them').year, 2005);
    expect(parseFolderName('Shinedown - Us and Them').artist, 'Shinedown');
  });
}
