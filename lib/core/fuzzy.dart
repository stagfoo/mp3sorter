/// Fuzzy record linkage for names: is "wolfmothrr" Wolfmother, is
/// "ATTENTION ATTENTION" the album "Attention Attention", is
/// "Simon & Garfunkel" the same artist as "simon and garfunkel"?
///
/// Pure string work. Two layers:
///
///  * [normaliseName] folds the differences that never mean a different
///    record: case, accents, punctuation, "&" vs "and", a leading "The",
///    `snake_case`, and bracketed noise like "(Remastered 2011)".
///  * [nameSimilarity] scores what is left, 0–1, as the best of Jaro–Winkler
///    on the whole string (typos: "wolfmothrr") and a token-set overlap
///    (word order and extra words: "Planet Zero (Deluxe)").
///
/// [clusterNames] groups spelling variants so the most common spelling can
/// stand for all of them.
library;

const Map<String, String> _fold = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a',
  'ç': 'c', 'č': 'c', 'ć': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ę': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i',
  'ñ': 'n', 'ń': 'n',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ō': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u',
  'ý': 'y', 'ÿ': 'y',
  'š': 's', 'ś': 's', 'ß': 'ss',
  'ž': 'z', 'ź': 'z', 'ż': 'z',
  'ł': 'l', 'æ': 'ae', 'œ': 'oe', 'đ': 'd', 'ð': 'd', 'þ': 'th',
};

final RegExp _bracketNoise = RegExp(
  r'[\[(][^\])]*(remaster|deluxe|edition|expanded|anniversary|bonus|explicit|clean|version|mono|stereo|reissue|\d{5,})[^\])]*[\])]',
  caseSensitive: false,
);
final RegExp _ytId = RegExp(r'\s*\[[A-Za-z0-9_-]{11}\]');
final RegExp _feat = RegExp(r'\s+(feat\.?|ft\.?|featuring)\s+.*$', caseSensitive: false);
final RegExp _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Folds a name to the form two spellings of the same record share.
///
/// [dropFeaturing] also cuts "feat. X" off the end (right for artists and
/// titles; never used on albums).
String normaliseName(String raw, {bool dropFeaturing = false}) {
  var s = raw.toLowerCase().replaceAll(_ytId, ' ');
  s = s.replaceAll(_bracketNoise, ' ');
  if (dropFeaturing) s = s.replaceAll(_feat, '');
  final b = StringBuffer();
  for (final r in s.runes) {
    final ch = String.fromCharCode(r);
    b.write(_fold[ch] ?? ch);
  }
  s = b.toString().replaceAll('&', ' and ').replaceAll('+', ' and ');
  s = s.replaceAll(_nonWord, ' ').trim();
  if (s.startsWith('the ')) s = s.substring(4);
  return s.replaceAll(RegExp(r'\s+'), ' ');
}

/// Jaro–Winkler similarity, 0–1. Good at typos and dropped letters in short
/// strings, which is what a hand-typed folder name has.
double jaroWinkler(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  final range = (a.length > b.length ? a.length : b.length) ~/ 2 - 1;
  final am = List<bool>.filled(a.length, false);
  final bm = List<bool>.filled(b.length, false);
  var matches = 0;
  for (var i = 0; i < a.length; i++) {
    final lo = i - range < 0 ? 0 : i - range;
    final hi = i + range + 1 > b.length ? b.length : i + range + 1;
    for (var j = lo; j < hi; j++) {
      if (bm[j] || a.codeUnitAt(i) != b.codeUnitAt(j)) continue;
      am[i] = bm[j] = true;
      matches++;
      break;
    }
  }
  if (matches == 0) return 0;
  var t = 0;
  var k = 0;
  for (var i = 0; i < a.length; i++) {
    if (!am[i]) continue;
    while (!bm[k]) {
      k++;
    }
    if (a.codeUnitAt(i) != b.codeUnitAt(k)) t++;
    k++;
  }
  final m = matches.toDouble();
  final jaro = (m / a.length + m / b.length + (m - t / 2) / m) / 3;
  var prefix = 0;
  while (prefix < 4 &&
      prefix < a.length &&
      prefix < b.length &&
      a.codeUnitAt(prefix) == b.codeUnitAt(prefix)) {
    prefix++;
  }
  return jaro + prefix * 0.1 * (1 - jaro);
}

/// Share of words in common, measured against the shorter name: "planet
/// zero" inside "planet zero deluxe" is 1.0. Only trusted when the shorter
/// side has some substance, or "the" would match everything.
double tokenSetRatio(String a, String b) {
  final ta = a.split(' ').where((w) => w.isNotEmpty).toSet();
  final tb = b.split(' ').where((w) => w.isNotEmpty).toSet();
  if (ta.isEmpty || tb.isEmpty) return 0;
  final common = ta.intersection(tb).length;
  final shorter = ta.length < tb.length ? ta.length : tb.length;
  final longer = ta.length < tb.length ? tb.length : ta.length;
  final containment = common / shorter;
  // Containment alone overrates one shared word in long names; blend in the
  // Jaccard-ish overlap so "the best of" ≠ "the best of everything else".
  return 0.75 * containment + 0.25 * (common / longer);
}

/// How alike two names are, 0–1, after [normaliseName].
double nameSimilarity(String a, String b, {bool dropFeaturing = false}) {
  final na = normaliseName(a, dropFeaturing: dropFeaturing);
  final nb = normaliseName(b, dropFeaturing: dropFeaturing);
  if (na.isEmpty || nb.isEmpty) return 0;
  if (na == nb) return 1;
  // Spaces are often the only difference ("ac dc" / "acdc", "wolfmothrr").
  final sa = na.replaceAll(' ', ''), sb = nb.replaceAll(' ', '');
  if (sa == sb) return 0.98;
  final jw = jaroWinkler(sa, sb);
  final ts = tokenSetRatio(na, nb);
  return jw > ts ? jw : ts;
}

/// Above this, two names are taken to be the same record.
const double kSameName = 0.88;

bool sameName(String? a, String? b) =>
    a != null && b != null && nameSimilarity(a, b) >= kSameName;

/// A group of spellings of one name, most common first.
class NameCluster {
  NameCluster(this.spellings);

  /// Spelling → how many times it was seen.
  final Map<String, int> spellings;

  int get count => spellings.values.fold(0, (a, b) => a + b);

  /// The spelling to show: the most common, and among equals the one with
  /// capitals (someone typed it with care) over all-lower or ALL-CAPS.
  String get best {
    String? pick;
    var pickN = -1;
    var pickCase = -1;
    for (final e in spellings.entries) {
      final c = _caseScore(e.key);
      if (e.value > pickN || (e.value == pickN && c > pickCase)) {
        pick = e.key;
        pickN = e.value;
        pickCase = c;
      }
    }
    return pick!;
  }
}

int _caseScore(String s) {
  if (s == s.toLowerCase()) return 0;
  if (s == s.toUpperCase()) return 1;
  return 2;
}

/// Groups [names] into spelling variants (single linkage at [threshold]),
/// biggest group first. Blank names are ignored.
List<NameCluster> clusterNames(Iterable<String?> names,
    {double threshold = kSameName}) {
  final clusters = <NameCluster>[];
  final reps = <List<String>>[];
  for (final raw in names) {
    final n = raw?.trim();
    if (n == null || n.isEmpty) continue;
    var placed = false;
    for (var i = 0; i < clusters.length && !placed; i++) {
      for (final r in reps[i]) {
        if (nameSimilarity(n, r) >= threshold) {
          clusters[i].spellings.update(n, (v) => v + 1, ifAbsent: () => 1);
          if (!reps[i].contains(n)) reps[i].add(n);
          placed = true;
          break;
        }
      }
    }
    if (!placed) {
      clusters.add(NameCluster({n: 1}));
      reps.add([n]);
    }
  }
  clusters.sort((a, b) => b.count.compareTo(a.count));
  return clusters;
}
