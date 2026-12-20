/// Planning a swipe-up batch: what giving the rest of an album this card's
/// album fields would change on each track, before anything is written.
///
/// The rule is the same as everywhere else in the app: a batch fills empty
/// fields; a track that already says something different keeps it unless
/// the person ticks "replace different values" on the review sheet.
library;

import 'evidence.dart';
import 'fuzzy.dart';
import 'tags.dart';

const List<Field> kAlbumFields = [Field.album, Field.albumArtist, Field.year, Field.genre];

/// Two spellings of one name: "Blurryface" and "blurryface", "Californication"
/// and "Californication (Remastered)". Music apps group an album by its exact
/// album and album artist text, so these split one album in two; a batch
/// brings them to the card's spelling without asking (it is the same name).
bool sameSpelling(Object? a, Object? b) =>
    a is String && b is String && a != b && normaliseName(a).isNotEmpty &&
    normaliseName(a) == normaliseName(b);

/// What one track would get.
class BatchChange {
  BatchChange({
    required this.path,
    required this.before,
    required this.after,
    required this.conflicts,
    this.respelled = const {},
  });

  final String path;
  final TagSet before;
  final TagSet after;

  /// Album fields where the track already has a different value:
  /// field → (what it has, what the batch would give it).
  final Map<Field, (Object, Object)> conflicts;

  /// Fields brought to the card's spelling of the same name (see
  /// [sameSpelling]): field → (old spelling, new spelling).
  final Map<Field, (Object, Object)> respelled;

  /// Fields that would change.
  List<Field> get changed => [
        for (final f in Field.values)
          if (fieldOf(after.normalised(), f) != fieldOf(before.normalised(), f)) f
      ];

  bool get isNoop => changed.isEmpty;
}

/// Plans the batch. [own] gives each target its own suggested fills
/// (title, track number from the discography…), applied to empty fields
/// only; [shared] is the album-level fields of the card being swiped.
/// [artist] is the card's artist: a track with another spelling of it is
/// brought into line, so the album sorts as one (a different artist, on a
/// compilation, is left alone).
List<BatchChange> planBatch({
  required TagSet shared,
  required Map<String, TagSet> current,
  Map<String, TagSet> own = const {},
  bool replaceDifferent = false,
  String? artist,
}) {
  final s = shared.normalised();
  final out = <BatchChange>[];
  for (final e in current.entries) {
    final before = e.value.normalised();
    var after = before;
    // The track's own suggestions first, only where it is empty.
    final mine = own[e.key]?.normalised();
    if (mine != null) {
      for (final f in Field.values) {
        if (fieldOf(after, f) == null && fieldOf(mine, f) != null) {
          after = withField(after, f, fieldOf(mine, f));
        }
      }
    }
    final conflicts = <Field, (Object, Object)>{};
    final respelled = <Field, (Object, Object)>{};
    final a = after.artist;
    if (artist != null && sameSpelling(a, artist)) {
      after = withField(after, Field.artist, artist);
      respelled[Field.artist] = (a!, artist);
    }
    for (final f in kAlbumFields) {
      final want = fieldOf(s, f);
      if (want == null) continue;
      final have = fieldOf(before, f);
      if (have == null || fieldOf(after, f) == null) {
        after = withField(after, f, want);
      } else if (sameSpelling(have, want)) {
        after = withField(after, f, want);
        respelled[f] = (have, want);
      } else if (have != want) {
        conflicts[f] = (have, want);
        if (replaceDifferent) after = withField(after, f, want);
      }
    }
    out.add(BatchChange(
        path: e.key, before: before, after: after, conflicts: conflicts, respelled: respelled));
  }
  return out;
}

/// Above this many tracks a batch asks first, on the review sheet.
const int kConfirmBatchOver = 12;
