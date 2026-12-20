import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/batch.dart';
import 'package:mp3sorter/core/context.dart';
import 'package:mp3sorter/core/evidence.dart';
import 'package:mp3sorter/core/library.dart';
import 'package:mp3sorter/core/tag_io.dart';
import 'package:mp3sorter/core/tags.dart';

TrackInfo t(String p, [TagSet tags = TagSet.empty]) => TrackInfo(path: p, tags: tags, coverCount: 0);

void main() {
  test('the bug: swipe up on the opened folder\'s loose files no longer reaches 102 tracks', () {
    const root = '/sd/Music';
    final loose = [for (var i = 0; i < 103; i++) '$root/track_$i.mp3'];
    final ctx = buildFolderContext(FolderInput(
      root: root,
      dir: root,
      tracks: [for (final p in loose) t(p)],
      audioDirs: {root, '$root/shinedown/attention_attention'},
    ));
    final queue = orderTracks(loose);
    final before = batchTargets(queue, 0, (_) => true);
    expect(before, hasLength(102), reason: 'what the old rule did');
    final mates = ctx.albumMates(queue[0]).toSet();
    final after = batchTargets(queue, 0, (_) => true, sameAlbum: mates.contains);
    expect(after, isEmpty);
  });

  test('in an album folder the batch is the album, and only the waiting tracks', () {
    const dir = '/sd/Music/shinedown/attention_attention';
    final paths = ['$dir/01 a.mp3', '$dir/02 b.mp3', '$dir/03 c.mp3'];
    final ctx = buildFolderContext(FolderInput(
        root: '/sd/Music', dir: dir, tracks: [for (final p in paths) t(p)], audioDirs: {dir}));
    final mates = ctx.albumMates(paths[0]).toSet();
    final got = batchTargets(paths, 0, (p) => p != paths[1], sameAlbum: mates.contains);
    expect(got, [2]);
  });

  test('a batch fills empty fields and never overwrites a different album unless asked', () {
    final plan = planBatch(
      shared: const TagSet(album: 'Us and Them', albumArtist: 'Shinedown', year: 2005),
      current: {
        'a': const TagSet(title: 'Fake'),
        'b': const TagSet(title: 'Heroes', album: 'Leave a Whisper'),
      },
      own: {'a': const TagSet(trackNumber: 12, title: 'Not This')},
    );
    final a = plan.firstWhere((c) => c.path == 'a');
    expect(a.after.album, 'Us and Them');
    expect(a.after.trackNumber, 12);
    expect(a.after.title, 'Fake', reason: 'a suggestion never replaces a tag');
    final b = plan.firstWhere((c) => c.path == 'b');
    expect(b.after.album, 'Leave a Whisper');
    expect(b.conflicts[Field.album], ('Leave a Whisper', 'Us and Them'));
    expect(b.after.year, 2005);

    final replace = planBatch(
      shared: const TagSet(album: 'Us and Them'),
      current: {'b': const TagSet(album: 'Leave a Whisper')},
      replaceDifferent: true,
    );
    expect(replace.single.after.album, 'Us and Them');
  });

  test('nothing to do is a no-op', () {
    final plan = planBatch(
        shared: const TagSet(album: 'X'), current: {'a': const TagSet(album: 'X')});
    expect(plan.single.isNoop, isTrue);
  });

  test('other spellings of the same name are brought into line', () {
    final plan = planBatch(
      shared: const TagSet(album: 'Blurryface', albumArtist: 'Twenty One Pilots'),
      artist: 'Twenty One Pilots',
      current: {
        'a': const TagSet(album: 'blurryface', albumArtist: 'twenty one pilots', artist: 'twenty one pilots'),
        'b': const TagSet(album: 'Vessel', artist: 'Halsey'),
      },
    );
    final a = plan.firstWhere((c) => c.path == 'a');
    expect(a.after.album, 'Blurryface');
    expect(a.after.albumArtist, 'Twenty One Pilots');
    expect(a.after.artist, 'Twenty One Pilots');
    expect(a.respelled.keys, containsAll([Field.album, Field.albumArtist, Field.artist]));
    expect(a.conflicts, isEmpty);
    final b = plan.firstWhere((c) => c.path == 'b');
    expect(b.after.album, 'Vessel', reason: 'a different album is a real difference');
    expect(b.after.artist, 'Halsey', reason: 'a different artist is left alone');
    expect(b.conflicts.keys, [Field.album]);
  });
}
