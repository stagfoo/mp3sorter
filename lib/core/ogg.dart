/// A comment-preserving tag editor for Ogg Opus and Ogg Vorbis.
///
/// Same rules as the ID3 editor (`id3.dart`): only the comments being changed
/// are touched, every other comment — YouTube's description, ReplayGain,
/// MusicBrainz ids, the embedded cover — is kept in its place, byte for
/// byte, and the vendor string and any trailing data in the packet survive.
///
/// How Ogg is laid out, briefly: the file is a run of pages ("OggS", a
/// sequence number, a CRC, a segment table and data). Packets are spread over
/// pages. The first packet is the codec header (alone on page 0), then the
/// comment packet (OpusTags or \x03vorbis), then for Vorbis the setup
/// packet; audio starts on a fresh page after the last header. Editing the
/// comments means rebuilding the header pages after page 0 and, if their
/// count changed, renumbering every later page (and recomputing its CRC).
///
/// Pure functions on bytes, tested with files made by ffmpeg and with real
/// downloads from the collection.
library;

import 'dart:convert';
import 'dart:typed_data';

class OggUnsupported implements Exception {
  OggUnsupported(this.reason);
  final String reason;
  @override
  String toString() => 'OggUnsupported: $reason';
}

// ---- CRC ------------------------------------------------------------------

final Uint32List _crcTable = () {
  final t = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var r = i << 24;
    for (var k = 0; k < 8; k++) {
      r = (r & 0x80000000) != 0 ? ((r << 1) ^ 0x04c11db7) : (r << 1);
      r &= 0xffffffff;
    }
    t[i] = r;
  }
  return t;
}();

/// Ogg's CRC-32 (polynomial 0x04c11db7, not reflected, no final xor).
int oggCrc(Uint8List b, [int start = 0, int? end]) {
  var crc = 0;
  for (var i = start; i < (end ?? b.length); i++) {
    crc = ((crc << 8) & 0xffffffff) ^ _crcTable[((crc >> 24) & 0xff) ^ b[i]];
  }
  return crc;
}

// ---- pages ----------------------------------------------------------------

class OggPage {
  OggPage({
    required this.offset,
    required this.length,
    required this.headerType,
    required this.granule,
    required this.serial,
    required this.sequence,
    required this.segments,
    required this.dataOffset,
  });

  /// Where the page starts in the file, and its total length.
  final int offset;
  final int length;
  final int headerType;
  final Uint8List granule;
  final int serial;
  final int sequence;
  final List<int> segments;
  final int dataOffset;

  bool get continued => headerType & 1 != 0;
}

int _u32le(Uint8List b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

void _put32le(Uint8List b, int o, int v) {
  b[o] = v & 0xff;
  b[o + 1] = (v >> 8) & 0xff;
  b[o + 2] = (v >> 16) & 0xff;
  b[o + 3] = (v >> 24) & 0xff;
}

/// Reads the page at [o], or null if there isn't a whole one there.
OggPage? readPage(Uint8List b, int o) {
  if (o + 27 > b.length) return null;
  if (b[o] != 0x4f || b[o + 1] != 0x67 || b[o + 2] != 0x67 || b[o + 3] != 0x53) {
    return null;
  }
  if (b[o + 4] != 0) throw OggUnsupported('unknown Ogg version');
  final n = b[o + 26];
  if (o + 27 + n > b.length) return null;
  final segs = [for (var i = 0; i < n; i++) b[o + 27 + i]];
  final dataLen = segs.fold(0, (a, s) => a + s);
  final len = 27 + n + dataLen;
  if (o + len > b.length) return null;
  return OggPage(
    offset: o,
    length: len,
    headerType: b[o + 5],
    granule: Uint8List.sublistView(b, o + 6, o + 14),
    serial: _u32le(b, o + 14),
    sequence: _u32le(b, o + 18),
    segments: segs,
    dataOffset: o + 27 + n,
  );
}

enum OggCodec { opus, vorbis }

/// The header packets of a stream and where the audio starts.
class OggHeaders {
  OggHeaders(this.codec, this.packets, this.firstPage, this.headerEnd,
      this.serial, this.headerPageCount);

  final OggCodec codec;

  /// All header packets, in order (Opus: head, tags; Vorbis: id, comment,
  /// setup).
  final List<Uint8List> packets;
  final OggPage firstPage;

  /// Byte offset of the first audio page.
  final int headerEnd;
  final int serial;

  /// Pages used by the headers, including page 0.
  final int headerPageCount;

  Uint8List get commentPacket => packets[1];
}

/// Parses the header packets. Needs only the start of the file (up to the
/// end of the headers), so a reader can pass a prefix.
OggHeaders parseOggHeaders(Uint8List b) {
  final first = readPage(b, 0);
  if (first == null) throw OggUnsupported('not an Ogg file');
  if (first.headerType & 2 == 0) throw OggUnsupported('first page is not a stream start');
  final serial = first.serial;

  // Page 0 holds the identification packet alone.
  final id = Uint8List.sublistView(b, first.dataOffset, first.offset + first.length);
  OggCodec codec;
  int needed;
  if (id.length >= 8 && ascii.decode(id.sublist(0, 8), allowInvalid: true) == 'OpusHead') {
    codec = OggCodec.opus;
    needed = 2;
  } else if (id.length >= 7 && id[0] == 1 && ascii.decode(id.sublist(1, 7), allowInvalid: true) == 'vorbis') {
    codec = OggCodec.vorbis;
    needed = 3;
  } else {
    throw OggUnsupported('only Opus and Vorbis streams are edited');
  }
  if (first.segments.isNotEmpty && first.segments.last == 255) {
    throw OggUnsupported('identification packet spans pages');
  }

  final packets = <Uint8List>[Uint8List.fromList(id)];
  final cur = BytesBuilder(copy: false);
  var o = first.length;
  var pages = 1;
  while (packets.length < needed) {
    final p = readPage(b, o);
    if (p == null) throw OggUnsupported('headers are cut short');
    if (p.serial != serial) throw OggUnsupported('more than one stream in the file');
    pages++;
    var d = p.dataOffset;
    for (var i = 0; i < p.segments.length; i++) {
      final s = p.segments[i];
      cur.add(Uint8List.sublistView(b, d, d + s));
      d += s;
      if (s < 255) {
        packets.add(cur.takeBytes());
        if (packets.length == needed && i != p.segments.length - 1) {
          throw OggUnsupported('audio shares a page with the headers');
        }
      }
    }
    o = p.offset + p.length;
  }
  if (cur.length > 0) throw OggUnsupported('header packet does not end its page');

  final c = packets[1];
  final ok = codec == OggCodec.opus
      ? c.length >= 8 && ascii.decode(c.sublist(0, 8), allowInvalid: true) == 'OpusTags'
      : c.length >= 7 && c[0] == 3 && ascii.decode(c.sublist(1, 7), allowInvalid: true) == 'vorbis';
  if (!ok) throw OggUnsupported('second packet is not a comment header');
  return OggHeaders(codec, packets, first, o, serial, pages);
}

// ---- comments -------------------------------------------------------------

/// The comment header, parsed: vendor, comments in file order, and whatever
/// followed them (Opus allows extra data; Vorbis has a framing bit).
class OggComments {
  OggComments(this.codec, this.vendor, this.comments, this.trailing);

  final OggCodec codec;
  final Uint8List vendor;

  /// "KEY=value" strings, as stored (UTF-8 decoded).
  final List<String> comments;
  final Uint8List trailing;

  String? keyOf(String c) {
    final i = c.indexOf('=');
    return i <= 0 ? null : c.substring(0, i).toUpperCase();
  }

  /// Every value for a key (case-insensitive).
  List<String> values(String key) {
    final k = key.toUpperCase();
    return [
      for (final c in comments)
        if (keyOf(c) == k) c.substring(c.indexOf('=') + 1)
    ];
  }

  String? first(String key) {
    final v = values(key);
    return v.isEmpty ? null : v.first;
  }

  /// All comments as KEY → first value, for the context engine.
  Map<String, String> asMap() {
    final m = <String, String>{};
    for (final c in comments) {
      final k = keyOf(c);
      if (k != null && !m.containsKey(k)) m[k] = c.substring(c.indexOf('=') + 1);
    }
    return m;
  }
}

OggComments parseComments(OggCodec codec, Uint8List p) {
  var o = codec == OggCodec.opus ? 8 : 7;
  int u32() {
    if (o + 4 > p.length) throw OggUnsupported('comment header is cut short');
    final v = _u32le(p, o);
    o += 4;
    return v;
  }

  final vlen = u32();
  if (o + vlen > p.length) throw OggUnsupported('vendor string is cut short');
  final vendor = Uint8List.fromList(p.sublist(o, o + vlen));
  o += vlen;
  final n = u32();
  final comments = <String>[];
  for (var i = 0; i < n; i++) {
    final len = u32();
    if (o + len > p.length) throw OggUnsupported('a comment is cut short');
    comments.add(utf8.decode(p.sublist(o, o + len), allowMalformed: true));
    o += len;
  }
  return OggComments(codec, vendor, comments, Uint8List.fromList(p.sublist(o)));
}

Uint8List buildComments(OggComments c) {
  final b = BytesBuilder(copy: false);
  if (c.codec == OggCodec.opus) {
    b.add(ascii.encode('OpusTags'));
  } else {
    b.add([3, ...ascii.encode('vorbis')]);
  }
  final four = Uint8List(4);
  void u32(int v) {
    _put32le(four, 0, v);
    b.add(Uint8List.fromList(four));
  }

  u32(c.vendor.length);
  b.add(c.vendor);
  u32(c.comments.length);
  for (final s in c.comments) {
    final e = utf8.encode(s);
    u32(e.length);
    b.add(e);
  }
  var trailing = c.trailing;
  if (c.codec == OggCodec.vorbis && trailing.isEmpty) {
    trailing = Uint8List.fromList([1]); // framing bit
  }
  b.add(trailing);
  return b.takeBytes();
}

/// What to change. Null leaves a field alone.
class OggEdit {
  const OggEdit({
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.year,
    this.trackNumber,
    this.genre,
    this.cover,
    this.coverMime,
  });

  final String? title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final int? year;
  final int? trackNumber;
  final String? genre;

  /// Embedded only when the stream has no picture.
  final Uint8List? cover;
  final String? coverMime;
}

/// Replaces the first comment with one of [keys] by `KEY=value` (keeping
/// the spelling of the key that was there), and drops any later duplicates
/// of the same field so a reader can't pick up the stale one. Only for
/// single-valued fields; see [_setFirst] for genre.
void _setSingle(List<String> cs, List<String> keys, String value) {
  final ks = keys.map((k) => k.toUpperCase()).toSet();
  int? at;
  String? keyName;
  for (var i = 0; i < cs.length; i++) {
    final eq = cs[i].indexOf('=');
    if (eq <= 0) continue;
    final k = cs[i].substring(0, eq);
    if (!ks.contains(k.toUpperCase())) continue;
    if (at == null) {
      at = i;
      keyName = k;
    } else {
      cs.removeAt(i);
      i--;
    }
  }
  final line = '${keyName ?? keys.first}=$value';
  if (at == null) {
    cs.add(line);
  } else {
    cs[at] = line;
  }
}

/// Replaces only the first comment of [key] (genre can hold several values,
/// and the others are not this app's to drop).
void _setFirst(List<String> cs, String key, String value) {
  for (var i = 0; i < cs.length; i++) {
    final eq = cs[i].indexOf('=');
    if (eq > 0 && cs[i].substring(0, eq).toUpperCase() == key) {
      cs[i] = '${cs[i].substring(0, eq)}=$value';
      return;
    }
  }
  cs.add('$key=$value');
}

bool hasPicture(OggComments c) =>
    c.values('METADATA_BLOCK_PICTURE').isNotEmpty || c.values('COVERART').isNotEmpty;

/// A FLAC picture block (what METADATA_BLOCK_PICTURE holds, base64).
Uint8List flacPictureBlock(Uint8List image, String mime) {
  final b = BytesBuilder(copy: false);
  void u32be(int v) => b.add([(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff]);
  u32be(3); // front cover
  final m = ascii.encode(mime);
  u32be(m.length);
  b.add(m);
  u32be(0); // description
  u32be(0); // width, height, depth, colours: 0 = unknown, allowed
  u32be(0);
  u32be(0);
  u32be(0);
  u32be(image.length);
  b.add(image);
  return b.takeBytes();
}

/// Applies [e] to parsed comments, in place.
void applyOggEdit(OggComments c, OggEdit e) {
  final cs = c.comments;
  if (e.title != null) _setSingle(cs, ['TITLE'], e.title!);
  if (e.artist != null) _setSingle(cs, ['ARTIST'], e.artist!);
  if (e.album != null) _setSingle(cs, ['ALBUM'], e.album!);
  if (e.albumArtist != null) {
    _setSingle(cs, ['ALBUMARTIST', 'ALBUM ARTIST', 'ALBUM_ARTIST'], e.albumArtist!);
  }
  if (e.year != null) _setSingle(cs, ['DATE', 'YEAR'], '${e.year}');
  if (e.trackNumber != null) {
    // Keep a "/total" if the old value had one.
    final old = c.first('TRACKNUMBER');
    final slash = old?.indexOf('/') ?? -1;
    final total = slash > 0 ? old!.substring(slash) : '';
    _setSingle(cs, ['TRACKNUMBER'], '${e.trackNumber}$total');
  }
  if (e.genre != null) _setFirst(cs, 'GENRE', e.genre!);
  if (e.cover != null && !hasPicture(c)) {
    cs.add('METADATA_BLOCK_PICTURE='
        '${base64.encode(flacPictureBlock(e.cover!, e.coverMime ?? 'image/jpeg'))}');
  }
}

// ---- rewriting ------------------------------------------------------------

/// Lays [packets] out over pages starting at [seq], for the header region:
/// granule 0 on pages where a packet ends, -1 where none does.
List<Uint8List> _paginate(List<Uint8List> packets, int serial, int seq) {
  // Lacing values and data, packet by packet.
  final laces = <(int, bool)>[]; // (lace, endsPacket)
  for (final p in packets) {
    var left = p.length;
    while (left >= 255) {
      laces.add((255, false));
      left -= 255;
    }
    laces.add((left, true));
  }
  final data = BytesBuilder(copy: false);
  for (final p in packets) {
    data.add(p);
  }
  final all = data.takeBytes();

  final pages = <Uint8List>[];
  var li = 0;
  var di = 0;
  var continued = false;
  while (li < laces.length) {
    final n = (laces.length - li) > 255 ? 255 : laces.length - li;
    final segs = laces.sublist(li, li + n);
    final len = segs.fold(0, (a, s) => a + s.$1);
    final ends = segs.any((s) => s.$2);
    final page = Uint8List(27 + n + len);
    page.setAll(0, [0x4f, 0x67, 0x67, 0x53, 0]);
    page[5] = continued ? 1 : 0;
    if (ends) {
      // granule 0
    } else {
      for (var i = 6; i < 14; i++) {
        page[i] = 0xff;
      }
    }
    _put32le(page, 14, serial);
    _put32le(page, 18, seq++);
    page[26] = n;
    for (var i = 0; i < n; i++) {
      page[27 + i] = segs[i].$1;
    }
    page.setRange(27 + n, 27 + n + len, all, di);
    _put32le(page, 22, oggCrc(page));
    pages.add(page);
    di += len;
    li += n;
    continued = !segs.last.$2;
  }
  return pages;
}

/// Swaps the header pages after page 0 for [newHeaderPages] (already
/// numbered from 1). Audio pages are copied; if the header now takes a
/// different number of pages, every later page gets its sequence number and
/// CRC updated.
Uint8List _swapHeaderPages(Uint8List file, OggHeaders h, List<Uint8List> newHeaderPages) {
  final delta = (1 + newHeaderPages.length) - h.headerPageCount;
  final out = BytesBuilder(copy: false);
  out.add(Uint8List.sublistView(file, 0, h.firstPage.length));
  for (final p in newHeaderPages) {
    out.add(p);
  }
  if (delta == 0) {
    out.add(Uint8List.sublistView(file, h.headerEnd));
    return out.takeBytes();
  }
  var o = h.headerEnd;
  while (o < file.length) {
    final p = readPage(file, o);
    if (p == null) {
      // Trailing junk after the last page: keep it as it was.
      out.add(Uint8List.sublistView(file, o));
      break;
    }
    final page = Uint8List.fromList(Uint8List.sublistView(file, o, o + p.length));
    if (p.serial == h.serial) {
      _put32le(page, 18, p.sequence + delta);
      _put32le(page, 22, 0);
      _put32le(page, 22, oggCrc(page));
    }
    out.add(page);
    o += p.length;
  }
  return out.takeBytes();
}

/// Rebuilds the file with [newComment] as its comment packet.
Uint8List replaceOggComment(Uint8List file, Uint8List newComment) {
  final h = parseOggHeaders(file);
  final packets = [newComment, ...h.packets.skip(2)];
  return _swapHeaderPages(file, h, _paginate(packets, h.serial, 1));
}

/// The header pages after page 0, byte for byte: what undo puts back.
/// (Re-paginating the original comment packet would give the same tags but
/// not always the same bytes — encoders lay pages out differently.)
Uint8List originalOggHeaderPages(Uint8List file) {
  final h = parseOggHeaders(file);
  return Uint8List.fromList(file.sublist(h.firstPage.length, h.headerEnd));
}

/// Puts back header pages saved by [originalOggHeaderPages].
Uint8List restoreOggHeaderPages(Uint8List file, Uint8List saved) {
  final h = parseOggHeaders(file);
  final pages = <Uint8List>[];
  var o = 0;
  while (o < saved.length) {
    final p = readPage(saved, o);
    if (p == null || p.serial != h.serial) {
      throw OggUnsupported('saved header pages do not belong to this file');
    }
    pages.add(Uint8List.sublistView(saved, o, o + p.length));
    o += p.length;
  }
  return _swapHeaderPages(file, h, pages);
}

/// Applies [edit] to an Ogg Opus/Vorbis file's bytes.
Uint8List editOggBytes(Uint8List file, OggEdit edit) {
  final h = parseOggHeaders(file);
  final c = parseComments(h.codec, h.commentPacket);
  applyOggEdit(c, edit);
  return replaceOggComment(file, buildComments(c));
}


/// Reads the comments from the start of a file (a prefix is enough).
OggComments readOggComments(Uint8List prefix) {
  final h = parseOggHeaders(prefix);
  return parseComments(h.codec, h.commentPacket);
}
