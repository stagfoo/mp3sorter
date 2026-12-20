import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/context.dart';
import 'package:mp3sorter/core/evidence.dart';
import 'package:mp3sorter/core/sidecars.dart';
import 'package:mp3sorter/core/tag_io.dart';
import 'package:mp3sorter/core/tags.dart';

TrackInfo t(String path,
        {TagSet tags = TagSet.empty, int? secs, Map<String, String> extras = const {}, String? cover}) =>
    TrackInfo(path: path, tags: tags, coverCount: cover == null ? 0 : 1, durationSeconds: secs,
        extras: extras, coverKey: cover);

const root = '/sd/Music';

void main() {
  test('album folder inside an artist folder: the album and the artist come from the path', () {
    final dir = '$root/shinedown/attention_attention';
    final ctx = buildFolderContext(FolderInput(
      root: root,
      dir: dir,
      tracks: [t('$dir/devil.mp3'), t('$dir/black_soul.mp3'), t('$dir/monsters.mp3')],
      audioDirs: {dir, '$root/shinedown/us_and_them', '$root/shinedown/leave_a_whisper'},
    ));
    expect(ctx.role, FolderRole.album);
    expect(ctx.clusters, hasLength(1));
    final b = ctx.beliefsFor('$dir/devil.mp3');
    expect(b.best(Field.album)!.value, 'Attention Attention');
    expect(b.best(Field.artist)!.value, 'Shinedown');
    expect(b.best(Field.artist)!.probability, greaterThan(0.7));
    expect(b.best(Field.title)!.value, 'Devil');
  });

  test('the only album in an artist folder still fills the artist, when it is album-shaped', () {
    final dir = '$root/Shinedown/2018 - Attention Attention';
    final ctx = buildFolderContext(FolderInput(
      root: root,
      dir: dir,
      tracks: [t('$dir/01 Devil.mp3'), t('$dir/02 Black Soul.mp3'), t('$dir/03 Monsters.mp3')],
      audioDirs: {dir},
    ));
    final b = ctx.beliefsFor('$dir/01 Devil.mp3');
    expect(b.best(Field.artist)!.value, 'Shinedown');
    expect(b.best(Field.artist)!.probability, greaterThanOrEqualTo(0.6), reason: 'the default fill threshold');
    expect(b.best(Field.year)!.value, 2018);
  });

  test('a flat artist folder with a typo: wolfmothrr is Wolfmother, albums from tags', () {
    final dir = '$root/wolfmothrr';
    TrackInfo w(String name, String album) => t('$dir/$name [abcDEF12345].opus',
        tags: TagSet(title: name, artist: 'Wolfmother', album: album));
    final ctx = buildFolderContext(FolderInput(root: root, dir: dir, tracks: [
      w('Woman', 'Wolfmother'),
      w('Tales', 'Wolfmother'),
      w('Colossal', 'Wolfmother'),
      w('Gypsy Caravan', 'Gypsy Caravan'),
      t('$dir/Untitled thing.opus'),
    ], audioDirs: {dir}));
    expect(ctx.role, FolderRole.artist);
    expect(ctx.roleNote, contains('Wolfmother'));
    // The untagged track gets the artist (folder + every sibling), but no
    // album: an artist folder holds several, and it isn't clustered with any.
    final b = ctx.beliefsFor('$dir/Untitled thing.opus');
    expect(b.best(Field.artist)!.value, 'Wolfmother');
    expect(b.best(Field.album), isNull);
    expect(ctx.albumMates('$dir/Woman [abcDEF12345].opus'), hasLength(2));
    expect(ctx.albumMates('$dir/Untitled thing.opus'), isEmpty);
    // Title comes from the filename with the video id stripped.
    expect(b.best(Field.title)!.value, 'Untitled thing');
  });

  test('the root\'s loose files are a mixed folder: nothing clusters by accident', () {
    final ctx = buildFolderContext(FolderInput(root: root, dir: root, tracks: [
      for (var i = 0; i < 12; i++) t('$root/17393498306$i.mp3'),
      t('$root/arcane-music.mp3', tags: const TagSet(album: 'Arcane')),
    ], audioDirs: {root, '$root/adele'}));
    expect(ctx.role, FolderRole.mixed);
    expect(ctx.clusters.every((c) => c.length == 1), isTrue);
  });

  test('an untagged, numbered album folder with a year in its name', () {
    final dir = '$root/lana/2019_norman-fucking-rockwell_218434';
    final ctx = buildFolderContext(FolderInput(root: root, dir: dir, tracks: [
      t('$dir/01_norman_fucking_rockwell.mp3'),
      t('$dir/02_mariners_apartment_complex.mp3'),
      t('$dir/03_venice_bitch.mp3'),
    ], audioDirs: {dir}));
    expect(ctx.role, FolderRole.album);
    final b = ctx.beliefsFor('$dir/02_mariners_apartment_complex.mp3');
    expect(b.best(Field.album)!.value, 'Norman Fucking Rockwell');
    expect(b.best(Field.year)!.value, 2019);
    expect(b.best(Field.trackNumber)!.value, 2);
    expect(b.best(Field.trackNumber)!.sources, contains(EvidenceSource.filenamePattern));
  });

  test('a picked "shinedown" folder of loose snake-case files is an artist folder', () {
    const dir = '/sd/Download/shinedown';
    final ctx = buildFolderContext(FolderInput(root: dir, dir: dir, tracks: [
      t('$dir/07_shinedown-if_you_only_knew.mp3'),
      t('$dir/shinedown-second_chance.mp3'),
      t('$dir/shinedown-sound_of_madness.mp3'),
    ], audioDirs: {dir}));
    expect(ctx.role, FolderRole.artist);
    final b = ctx.beliefsFor('$dir/shinedown-second_chance.mp3');
    expect(b.best(Field.artist)!.value, 'Shinedown');
    expect(b.best(Field.artist)!.probability, greaterThan(0.95));
    expect(b.best(Field.title)!.value, 'Second Chance');
  });

  test('"Title - Artist" names across a folder are read the right way round', () {
    const dir = '$root/mix';
    final ctx = buildFolderContext(FolderInput(root: root, dir: dir, tracks: [
      t('$dir/Hello - Adele.mp3'),
      t('$dir/Skyfall - Adele.mp3'),
      t('$dir/Rolling in the Deep - Adele.mp3'),
    ], audioDirs: {dir}));
    final b = ctx.beliefsFor('$dir/Skyfall - Adele.mp3');
    expect(b.best(Field.artist)!.value, 'Adele');
    expect(b.best(Field.title)!.value, 'Skyfall');
  });

  test('sibling consensus fills a missing album and year, never as strongly as a tag', () {
    const dir = '$root/shinedown/us_and_them';
    final ctx = buildFolderContext(FolderInput(root: root, dir: dir, tracks: [
      t('$dir/fake.mp3', tags: const TagSet(title: 'Fake', album: 'Us and Them', year: 2005, artist: 'Shinedown')),
      t('$dir/heroes.mp3', tags: const TagSet(title: 'Heroes', album: 'Us and Them', year: 2005, artist: 'Shinedown')),
      t('$dir/save_me.mp3'),
    ], audioDirs: {dir, '$root/shinedown/x'}));
    final b = ctx.beliefsFor('$dir/save_me.mp3');
    expect(b.best(Field.album)!.value, 'Us and Them');
    expect(b.best(Field.album)!.reasons.join(), contains('2 of 2 other tracks'));
    expect(b.best(Field.year)!.value, 2005);
    expect(b.best(Field.artist)!.value, 'Shinedown');
  });

  test('a shared cover or MusicBrainz album id clusters tracks in a mixed folder', () {
    final ctx = buildFolderContext(FolderInput(root: root, dir: root, tracks: [
      t('$root/a.mp3', cover: 'c1'),
      t('$root/b.mp3', cover: 'c1'),
      t('$root/c.mp3', extras: {'MUSICBRAINZ_ALBUMID': 'x'}),
      t('$root/d.mp3', extras: {'MUSICBRAINZ_ALBUMID': 'x'}),
      t('$root/e.mp3'),
    ], audioDirs: {root}));
    expect(ctx.albumMates('$root/a.mp3'), ['$root/b.mp3']);
    expect(ctx.albumMates('$root/c.mp3'), ['$root/d.mp3']);
    expect(ctx.albumMates('$root/e.mp3'), isEmpty);
  });

  test('cue sheet, playlist and YouTube description all become evidence', () {
    const dir = '$root/x';
    final ctx = buildFolderContext(FolderInput(
      root: root,
      dir: dir,
      tracks: [
        t('$dir/track01.flac', secs: 200),
        t('$dir/song.opus', extras: {
          'DESCRIPTION': 'Provided to YouTube by UMG\n\nWoman · Wolfmother\n\nWolfmother\n\n℗ 2005 Modular\n\nReleased on: 2006-01-01'
        }),
      ],
      cueSheets: [
        'PERFORMER "Some Band"\nTITLE "Some Album"\nREM DATE 1999\nFILE "track01.flac" WAVE\n  TRACK 01 AUDIO\n    TITLE "Opening"\n'
      ],
      playlists: parseM3u('#EXTM3U\n#EXTINF:201,Some Band - Opening Theme\n../x/track01.flac\n'),
    ));
    final a = ctx.beliefsFor('$dir/track01.flac');
    expect(a.best(Field.album)!.value, 'Some Album');
    expect(a.best(Field.year)!.value, 1999);
    expect(a.best(Field.trackNumber)!.value, 1);
    expect(a.best(Field.title)!.value, 'Opening', reason: 'the cue sheet outranks the playlist');
    expect(a.byField[Field.title]!.map((b) => b.value), contains('Opening Theme'));
    final s = ctx.beliefsFor('$dir/song.opus');
    expect(s.best(Field.title)!.value, 'Woman');
    expect(s.best(Field.artist)!.value, 'Wolfmother');
    expect(s.best(Field.year)!.value, 2005);
  });

  test('parsers: cue, m3u, video description', () {
    final cue = parseCue('REM GENRE Rock\nPERFORMER "A"\nTITLE "B"\nFILE "x.wav" WAVE\nTRACK 01 AUDIO\nTITLE "One"\nTRACK 02 AUDIO\nTITLE "Two"\nPERFORMER "C"');
    expect(cue.genre, 'Rock');
    expect(cue.tracks.map((t) => t.title), ['One', 'Two']);
    expect(cue.tracks[1].performer, 'C');
    final m = parseM3u('#EXTINF:-1,Just a Title\n/storage/x/a.mp3\nplain.mp3');
    expect(m.first.title, 'Just a Title');
    expect(m.first.seconds, isNull);
    expect(m.last.title, isNull);
    expect(parseVideoDescription('no'), isNull);
  });
}
