// Compares the Dart Chromaprint port with ffmpeg's chromaprint muxer
// (libchromaprint) on real files:
//
//   CP_FILES="a.mp3:b.opus" flutter test tool/checks/chromaprint_check_test.dart
//
// Both get the same 11025 Hz mono PCM from ffmpeg, so any difference is the
// port's.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/chromaprint.dart';

int popcount(int x) {
  var c = 0;
  for (; x != 0; x &= x - 1) {
    c++;
  }
  return c;
}

void main() {
  final files = (Platform.environment['CP_FILES'] ?? '').split(':').where((s) => s.isNotEmpty);
  for (final f in files) {
    test(f, () async {
      final tmp = Directory.systemTemp.createTempSync('cp');
      final pcmFile = '${tmp.path}/a.pcm', raw = '${tmp.path}/a.raw', b64 = '${tmp.path}/a.b64';
      final base = ['-loglevel', 'error', '-y', '-t', '120', '-i', f, '-ac', '1', '-ar', '11025'];
      await Process.run('ffmpeg', [...base, '-f', 's16le', pcmFile]);
      // Feed the muxer the already-resampled PCM, so neither side resamples.
      final pcmIn = ['-loglevel', 'error', '-y', '-f', 's16le', '-ar', '11025', '-ac', '1', '-i', pcmFile];
      await Process.run('ffmpeg', [...pcmIn, '-f', 'chromaprint', '-fp_format', 'raw', raw]);
      await Process.run('ffmpeg', [...pcmIn, '-f', 'chromaprint', '-fp_format', 'base64', b64]);
      final pcm = File(pcmFile).readAsBytesSync().buffer.asInt16List();
      final ref = File(raw).readAsBytesSync().buffer.asUint32List();
      final mine = fingerprint(Int16List.fromList(pcm));
      var bitErr = 0;
      final n = mine.length < ref.length ? mine.length : ref.length;
      for (var i = 0; i < n; i++) {
        bitErr += popcount(mine[i] ^ ref[i]);
      }
      final perBit = List.filled(32, 0);
      for (var i = 0; i < n; i++) {
        final x = mine[i] ^ ref[i];
        for (var b = 0; b < 32; b++) {
          if ((x >> b) & 1 == 1) perBit[31 - b]++;
        }
      }
      // ignore: avoid_print
      print('errors by bit (classifier = bit ~/ 2): $perBit');
      var firstBad = -1;
      for (var i = 0; i < n; i++) {
        if (mine[i] != ref[i]) { firstBad = i; break; }
      }
      // ignore: avoid_print
      print('first differing word: $firstBad');
      final same = File(b64).readAsStringSync().trim() == compressFingerprint(mine);
      // ignore: avoid_print
      print('$f: ${mine.length} vs ${ref.length} words, bit error ${(bitErr / (n * 32) * 100).toStringAsFixed(3)}%, compressed identical: $same');
      expect(mine.length, ref.length);
      // libchromaprint runs its FFT in single precision; the port uses double,
      // so values near the three classifiers with near-zero thresholds can
      // flip. Measured ≈1.1%; AcoustID matches far looser fingerprints.
      expect(bitErr / (n * 32), lessThan(0.03));
      // The encoder itself must be exact: compressing libchromaprint's own
      // raw words gives its base64 byte for byte.
      expect(compressFingerprint(ref.toList()), File(b64).readAsStringSync().trim());
      // As on the phone: native-rate mono, resampled here.
      final nat = '${tmp.path}/n.pcm';
      await Process.run('ffmpeg', ['-loglevel', 'error', '-y', '-t', '120', '-i', f, '-ac', '1', '-ar', '44100', '-f', 's16le', nat]);
      final res = resampleTo11025(File(nat).readAsBytesSync().buffer.asInt16List(), 44100);
      final mine2 = fingerprint(res);
      var e2 = 0;
      final n2 = mine2.length < ref.length ? mine2.length : ref.length;
      for (var i = 0; i < n2; i++) {
        e2 += popcount(mine2[i] ^ ref[i]);
      }
      // ignore: avoid_print
      print('  resampled here from 44.1 kHz: ${mine2.length} words, bit error ${(e2 / (n2 * 32) * 100).toStringAsFixed(2)}%');
      expect(e2 / (n2 * 32), lessThan(0.06));
      tmp.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
