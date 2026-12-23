/// Pictures for the library's artist bubbles and the discography's album
/// nodes, fetched only while the person has online lookups on (the explicit
/// "prep" step) and kept on disk, so the library looks the same offline.
///
/// Artist photos come from Deezer's public search (no key, no account);
/// album covers from the Cover Art Archive, into the same cache the swipe
/// card's covers use. Nothing personal is sent: an artist name or a
/// MusicBrainz release-group id.
library;

import 'dart:convert';
import 'dart:io';

import 'fuzzy.dart';
import 'musicbrainz.dart' show releaseGroupCoverUrl;
import 'net.dart';

Uri deezerArtistSearch(String name) =>
    Uri.https('api.deezer.com', '/search/artist', {'q': name, 'limit': '5'});

/// The picture URL of the search result that is this artist, or null: a
/// result counts only if its name folds to the same as [name] (Deezer
/// answers "Black Moon Cult" with Elder too). Deezer gives artists with no
/// photo an empty image hash ("…/artist//500x500…"); those count as none.
String? pickArtistPicture(String body, String name) {
  Object? j;
  try {
    j = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (j is! Map || j['data'] is! List) return null;
  final want = normaliseName(name);
  for (final a in j['data'] as List) {
    if (a is! Map) continue;
    final n = a['name'];
    if (n is! String || normaliseName(n) != want) continue;
    final pic = a['picture_big'] ?? a['picture_medium'];
    if (pic is! String || pic.contains('/artist//')) return null;
    return pic;
  }
  return null;
}

/// The on-disk key for an artist's picture.
String artistArtKey(String name) {
  final n = normaliseName(name);
  // FNV-1a, so the file name is safe whatever the artist is called.
  var h = 0x811c9dc5;
  for (final c in n.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

class ArtistArt {
  ArtistArt({required this.dir, required this.fetch, Pacer? pacer})
      : pacer = pacer ?? Pacer(interval: const Duration(milliseconds: 300));

  final Directory dir;
  final Fetcher fetch;
  final Pacer pacer;

  File _artistFile(String name) => File('${dir.path}/artists/${artistArtKey(name)}.img');
  File _noneFile(String name) => File('${dir.path}/artists/${artistArtKey(name)}.none');
  File coverFile(String groupId) => File('${dir.path}/covers/$groupId.img');

  /// The cached photo of [name], if one was fetched.
  File? artistCached(String name) {
    final f = _artistFile(name);
    return f.existsSync() ? f : null;
  }

  /// The cached front cover of release group [groupId], if fetched.
  File? coverCached(String groupId) {
    final f = coverFile(groupId);
    return f.existsSync() ? f : null;
  }

  /// Fetches [name]'s photo unless it's cached or known to have none.
  /// Returns the file, or null (no photo, offline, busy).
  Future<File?> artist(String name) async {
    final have = artistCached(name);
    if (have != null) return have;
    if (_noneFile(name).existsSync()) return null;
    try {
      await pacer.wait();
      final r = await fetch(deezerArtistSearch(name));
      if (!r.ok) return null;
      final url = pickArtistPicture(r.text, name);
      if (url == null) {
        // Remembered, so the next prep doesn't ask again.
        await _noneFile(name).parent.create(recursive: true);
        await _noneFile(name).writeAsString('');
        return null;
      }
      await pacer.wait();
      final img = await fetch(Uri.parse(url));
      if (!img.ok || sniffImageType(img.bytes) == null) return null;
      final f = _artistFile(name);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(img.bytes);
      return f;
    } catch (_) {
      return null;
    }
  }

  /// Fetches release group [groupId]'s front cover unless it's cached.
  Future<File?> cover(String groupId) async {
    final have = coverCached(groupId);
    if (have != null) return have;
    final none = File('${dir.path}/covers/$groupId.none');
    if (none.existsSync()) return null;
    try {
      await pacer.wait();
      final r = await fetch(releaseGroupCoverUrl(groupId));
      if (r.notFound) {
        await none.parent.create(recursive: true);
        await none.writeAsString('');
        return null;
      }
      if (!r.ok || sniffImageType(r.bytes) == null) return null;
      final f = coverFile(groupId);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(r.bytes);
      return f;
    } catch (_) {
      return null;
    }
  }
}
