/// What the library scan found in each folder, kept between runs, so opening
/// a big library doesn't read every folder again (tk-328d: 291 of 653
/// folders in over an hour, every time the folder was opened).
///
/// Each folder is keyed by a signature of what's in it: every audio file's
/// name, size and modified time, plus the cue sheets and playlists beside
/// them. A folder whose signature is unchanged keeps the artists it had; any
/// change (a file added, retagged, renamed or removed) reads it again.
library;

import 'dart:convert';
import 'dart:io';

import 'library.dart' show splitPath;
import 'tag_io.dart' show isAudioFile;

/// Bump when what the scan derives from a folder changes, so old entries
/// are read again rather than trusted.
const int kScanCacheVersion = 1;

/// A folder's signature: what's in it, cheaply (a directory listing and a
/// stat per file, no file contents). Null when the folder can't be read.
String? folderSignature(String dir) {
  try {
    final parts = <String>[];
    for (final e in Directory(dir).listSync(followLinks: false)) {
      if (e is! File) continue;
      final name = splitPath(e.path).$2;
      final lower = name.toLowerCase();
      final sidecar = lower.endsWith('.cue') || lower.endsWith('.m3u') || lower.endsWith('.m3u8');
      if (!sidecar && !isAudioFile(e.path)) continue;
      final s = e.statSync();
      parts.add('$name|${s.size}|${s.modified.millisecondsSinceEpoch}');
    }
    parts.sort();
    return parts.join('\n');
  } catch (_) {
    return null;
  }
}

/// Signatures for many folders at once (run it in a background isolate).
Map<String, String?> folderSignatures(List<String> dirs) => {for (final d in dirs) d: folderSignature(d)};

class ScanCache {
  ScanCache(this.file, [Map<String, ({String sig, Map<String, String> artists})>? entries])
      : _entries = entries ?? {};

  final File file;
  final Map<String, ({String sig, Map<String, String> artists})> _entries;
  bool _dirty = false;

  /// The cache for one opened folder, under [dir].
  static Future<ScanCache> load(Directory dir, String root) async {
    final key = _fnv(root);
    final file = File('${dir.path}/scan_cache/$key.json');
    try {
      final raw = jsonDecode(await file.readAsString()) as Map<String, Object?>;
      if (raw['v'] != kScanCacheVersion || raw['root'] != root) return ScanCache(file);
      final entries = <String, ({String sig, Map<String, String> artists})>{};
      for (final MapEntry(key: d, value: v) in (raw['folders'] as Map<String, Object?>).entries) {
        final m = v as Map<String, Object?>;
        entries[d] = (
          sig: m['sig'] as String,
          artists: (m['artists'] as Map<String, Object?>).map((k, v) => MapEntry(k, v as String)),
        );
      }
      return ScanCache(file, entries);
    } catch (_) {
      return ScanCache(file); // none yet, or unreadable: start over
    }
  }

  /// The artist per track path for [dir], if its signature still matches.
  Map<String, String>? lookup(String dir, String? sig) {
    if (sig == null) return null;
    final e = _entries[dir];
    return e != null && e.sig == sig ? e.artists : null;
  }

  void put(String dir, String? sig, Map<String, String> artists) {
    if (sig == null) return;
    _entries[dir] = (sig: sig, artists: artists);
    _dirty = true;
  }

  /// Drops folders that aren't in the library any more.
  void keepOnly(Set<String> dirs) {
    final before = _entries.length;
    _entries.removeWhere((d, _) => !dirs.contains(d));
    if (_entries.length != before) _dirty = true;
  }

  Future<void> save(String root) async {
    if (!_dirty) return;
    _dirty = false;
    try {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode({
        'v': kScanCacheVersion,
        'root': root,
        'folders': {
          for (final MapEntry(key: d, value: e) in _entries.entries) d: {'sig': e.sig, 'artists': e.artists},
        },
      }));
      await tmp.rename(file.path);
    } catch (_) {
      // A cache that can't be written just means the next open reads again.
    }
  }

  static String _fnv(String s) {
    var h = 0xcbf29ce484222325;
    for (final c in utf8.encode(s)) {
      h ^= c;
      h *= 0x100000001b3; // wraps at 64 bits
    }
    return h.toUnsigned(64).toRadixString(16);
  }
}
