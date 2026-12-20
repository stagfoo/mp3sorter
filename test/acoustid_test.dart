import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/acoustid.dart';
import 'package:mp3sorter/core/chromaprint.dart';
import 'package:mp3sorter/core/evidence.dart';

// In the shape of AcoustID's documented v2/lookup answer.
const body = '''
{"status": "ok", "results": [{"score": 0.93, "id": "x",
  "recordings": [
   {"id": "r0"},
   {"id": "r1", "title": "Devil", "duration": 228,
    "artists": [{"id": "a", "name": "Shinedown"}],
    "releasegroups": [{"id": "g1", "title": "Attention Attention", "type": "Album"},
                      {"id": "g2", "title": "Devil", "type": "Single"}]}
  ]}]}
''';

void main() {
  test('parses the named recording first, with its studio album', () {
    final m = parseAcoustId(body);
    expect(m.first.title, 'Devil');
    expect(m.first.artist, 'Shinedown');
    expect(m.first.albums, ['Attention Attention']);
    final ev = acoustIdEvidence(m);
    expect(ev.map((e) => e.field), containsAll([Field.title, Field.artist, Field.album]));
    expect(ev.first.source, EvidenceSource.acoustId);
  });

  test('a weak or failed answer says nothing', () {
    expect(parseAcoustId('{"status":"error","error":{"message":"invalid API key"}}'), isEmpty);
    expect(acoustIdEvidence(parseAcoustId(body.replaceFirst('0.93', '0.3'))), isEmpty);
  });

  test('fingerprints a signal to the expected number of words', () {
    final n = kChromaprintRate * 12;
    final pcm = Int16List(n);
    for (var i = 0; i < n; i++) {
      pcm[i] = ((i * 7919) % 20000 - 10000) ~/ (1 + (i ~/ 5000) % 3);
    }
    final fp = fingerprint(pcm);
    // frames = (n - 4096) ~/ 1365 + 1; minus 4 for the chroma filter, minus 15 for the classifiers.
    expect(fp.length, (n - 4096) ~/ 1365 + 1 - 4 - 15);
    final c = compressFingerprint(fp);
    expect(c, startsWith('AQAA'), reason: 'algorithm byte 1, then the length');
  });

  test('compression packs bit deltas 3 bits at a time, low bit first', () {
    // Worked by hand: header 01 00 00 02; words [0, 1] give deltas
    // [0 | 1, 0] → bits 000 100 000 → bytes 08 00. (Checked against
    // libchromaprint on real files by tool/checks/chromaprint_check_test.)
    expect(compressFingerprint([0, 1]), 'AQAAAggA');
  });
}
