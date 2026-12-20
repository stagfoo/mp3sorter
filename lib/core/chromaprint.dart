/// A Dart port of Chromaprint's default fingerprint (algorithm 2, "TEST2"),
/// the one AcoustID looks up, so fingerprinting needs no native library.
///
/// Pipeline, as in Chromaprint: 11025 Hz mono → 4096-sample Hamming frames
/// every 1365 samples → power spectrum → 12 chroma bands (28–3520 Hz) →
/// 5-tap smoothing → unit length → an integral image scanned by 16 Haar-like
/// classifiers → one 32-bit word per frame (2 Gray-coded bits each).
///
/// The classifier table was read out of libchromaprint 1.6.0's binary, and
/// tool/checks/chromaprint_check_test.dart compares the output with
/// ffmpeg's chromaprint muxer on real files.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

const kChromaprintRate = 11025;
const _frame = 4096;
const _hop = _frame ~/ 3; // Chromaprint's overlap is frame - frame/3
const _minFreq = 28.0;
const _maxFreq = 3520.0;
const _bands = 12;

/// (type, y, height, width, t0, t1, t2) for TEST2.
const _classifiers = <(int, int, int, int, double, double, double)>[
  (0, 4, 3, 15, 1.98215, 2.35817, 2.63523),
  (4, 4, 6, 15, -1.03809, -0.651211, -0.282167),
  (1, 0, 4, 16, -0.298702, 0.119262, 0.558497),
  (3, 8, 2, 12, -0.105439, 0.0153946, 0.135898),
  (3, 4, 4, 8, -0.142891, 0.0258736, 0.200632),
  (4, 0, 3, 5, -0.826319, -0.590612, -0.368214),
  (1, 2, 2, 9, -0.557409, -0.233035, 0.0534525),
  (2, 7, 3, 4, -0.0646826, 0.00620476, 0.0784847),
  (2, 6, 2, 16, -0.192387, -0.029699, 0.215855),
  (2, 1, 3, 2, -0.0397818, -0.00568076, 0.0292026),
  (5, 10, 1, 15, -0.53823, -0.369934, -0.190235),
  (3, 6, 2, 10, -0.124877, 0.0296483, 0.139239),
  (2, 1, 1, 14, -0.101475, 0.0225617, 0.231971),
  (3, 5, 6, 4, -0.0799915, -0.00729616, 0.063262),
  (1, 9, 2, 12, -0.272556, 0.019424, 0.302559),
  (3, 4, 2, 14, -0.164292, -0.0321188, 0.0846339),
];
const _maxWidth = 16;
const _chromaTaps = [0.25, 0.5, 1.0, 0.5, 0.25];

/// In-place iterative radix-2 FFT.
void _fft(Float64List re, Float64List im) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; j & bit != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      var t = re[i];
      re[i] = re[j];
      re[j] = t;
      t = im[i];
      im[i] = im[j];
      im[j] = t;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final ang = -2 * math.pi / len;
    final wr = math.cos(ang), wi = math.sin(ang);
    for (var i = 0; i < n; i += len) {
      var cr = 1.0, ci = 0.0;
      for (var k = 0; k < len ~/ 2; k++) {
        final a = i + k, b = a + len ~/ 2;
        final xr = re[b] * cr - im[b] * ci;
        final xi = re[b] * ci + im[b] * cr;
        re[b] = re[a] - xr;
        im[b] = im[a] - xi;
        re[a] += xr;
        im[a] += xi;
        final nr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = nr;
      }
    }
  }
}

/// The normalised, smoothed chroma rows of [pcm] (11025 Hz mono).
List<Float64List> chromaImage(Int16List pcm) {
  final window = Float64List(_frame);
  for (var i = 0; i < _frame; i++) {
    window[i] = (0.54 - 0.46 * math.cos(2 * math.pi * i / (_frame - 1))) / 32767.0;
  }
  int freqToIndex(double f) => (_frame * f / kChromaprintRate).round();
  final minI = math.max(1, freqToIndex(_minFreq));
  final maxI = math.min(_frame ~/ 2, freqToIndex(_maxFreq));
  final notes = Int32List(_frame ~/ 2 + 1);
  for (var i = minI; i < maxI; i++) {
    final freq = i * kChromaprintRate / _frame;
    final octave = math.log(freq / (440.0 / 16.0)) / math.ln2;
    notes[i] = (_bands * (octave - octave.floorToDouble())).toInt();
  }

  final raw = <Float64List>[];
  final re = Float64List(_frame), im = Float64List(_frame);
  for (var start = 0; start + _frame <= pcm.length; start += _hop) {
    for (var i = 0; i < _frame; i++) {
      re[i] = pcm[start + i] * window[i];
      im[i] = 0;
    }
    _fft(re, im);
    final f = Float64List(_bands);
    for (var i = minI; i < maxI; i++) {
      f[notes[i]] += re[i] * re[i] + im[i] * im[i];
    }
    raw.add(f);
  }

  final rows = <Float64List>[];
  for (var r = 0; r + _chromaTaps.length <= raw.length; r++) {
    final f = Float64List(_bands);
    for (var k = 0; k < _chromaTaps.length; k++) {
      final src = raw[r + k];
      for (var b = 0; b < _bands; b++) {
        f[b] += _chromaTaps[k] * src[b];
      }
    }
    var norm = 0.0;
    for (final v in f) {
      norm += v * v;
    }
    norm = math.sqrt(norm);
    if (norm < 0.01) {
      f.fillRange(0, _bands, 0);
    } else {
      for (var b = 0; b < _bands; b++) {
        f[b] /= norm;
      }
    }
    rows.add(f);
  }
  return rows;
}

/// The raw fingerprint: one 32-bit word per frame position.
List<int> fingerprint(Int16List pcm) {
  final rows = chromaImage(pcm);
  final n = rows.length;
  if (n < _maxWidth) return const [];
  // Integral image with a zero row and column in front.
  final w = _bands + 1;
  final ii = Float64List((n + 1) * w);
  for (var x = 0; x < n; x++) {
    var rowSum = 0.0;
    for (var y = 0; y < _bands; y++) {
      rowSum += rows[x][y];
      ii[(x + 1) * w + y + 1] = ii[x * w + y + 1] + rowSum;
    }
  }
  double area(int x1, int y1, int x2, int y2) =>
      ii[x2 * w + y2] - ii[x1 * w + y2] - ii[x2 * w + y1] + ii[x1 * w + y1];
  double cmp(double a, double b) => math.log((1.0 + a) / (1.0 + b));
  const gray = [0, 1, 3, 2];

  final out = <int>[];
  for (var x = 0; x + _maxWidth <= n; x++) {
    var bits = 0;
    for (final (type, y, h, wd, t0, t1, t2) in _classifiers) {
      double v;
      switch (type) {
        case 0:
          v = cmp(area(x, y, x + wd, y + h), 0);
        case 1:
          final h2 = h ~/ 2;
          v = cmp(area(x, y + h2, x + wd, y + h), area(x, y, x + wd, y + h2));
        case 2:
          final w2 = wd ~/ 2;
          v = cmp(area(x + w2, y, x + wd, y + h), area(x, y, x + w2, y + h));
        case 3:
          final h2 = h ~/ 2, w2 = wd ~/ 2;
          v = cmp(area(x, y + h2, x + w2, y + h) + area(x + w2, y, x + wd, y + h2),
              area(x, y, x + w2, y + h2) + area(x + w2, y + h2, x + wd, y + h));
        case 4:
          final h3 = h ~/ 3;
          v = cmp(area(x, y + h3, x + wd, y + 2 * h3),
              area(x, y, x + wd, y + h3) + area(x, y + 2 * h3, x + wd, y + h));
        default:
          final w3 = wd ~/ 3;
          v = cmp(area(x + w3, y, x + 2 * w3, y + h),
              area(x, y, x + w3, y + h) + area(x + 2 * w3, y, x + wd, y + h));
      }
      final q = v < t1 ? (v < t0 ? 0 : 1) : (v < t2 ? 2 : 3);
      bits = ((bits << 2) | gray[q]) & 0xFFFFFFFF;
    }
    out.add(bits);
  }
  return out;
}

/// Chromaprint's compressed form, base64url without padding: what AcoustID
/// takes as `fingerprint`.
String compressFingerprint(List<int> fp, {int algorithm = 1}) {
  final normal = <int>[], exceptional = <int>[];
  var prev = 0;
  for (final word in fp) {
    var x = (word ^ prev) & 0xFFFFFFFF;
    prev = word;
    var last = 0;
    for (var bit = 1; x != 0; bit++, x >>= 1) {
      if (x & 1 == 0) continue;
      final d = bit - last;
      last = bit;
      if (d >= 7) {
        normal.add(7);
        exceptional.add(d - 7);
      } else {
        normal.add(d);
      }
    }
    normal.add(0);
  }
  final out = BytesBuilder()
    ..addByte(algorithm)
    ..addByte((fp.length >> 16) & 0xFF)
    ..addByte((fp.length >> 8) & 0xFF)
    ..addByte(fp.length & 0xFF)
    ..add(_pack(normal, 3))
    ..add(_pack(exceptional, 5));
  return base64Url.encode(out.toBytes()).replaceAll('=', '');
}

Uint8List _pack(List<int> values, int bits) {
  final out = Uint8List((values.length * bits + 7) ~/ 8);
  var pos = 0;
  for (final v in values) {
    for (var b = 0; b < bits; b++, pos++) {
      if ((v >> b) & 1 == 1) out[pos >> 3] |= 1 << (pos & 7);
    }
  }
  return out;
}

/// Downmixed PCM at [rate] → 11025 Hz, through a windowed-sinc low-pass
/// (Chromaprint resamples the same way before fingerprinting).
Int16List resampleTo11025(Int16List pcm, int rate) {
  if (rate == kChromaprintRate) return pcm;
  final ratio = kChromaprintRate / rate;
  final cutoff = math.min(1.0, ratio) * 0.9;
  const half = 16;
  final outLen = (pcm.length * ratio).floor();
  final out = Int16List(outLen);
  for (var i = 0; i < outLen; i++) {
    final centre = i / ratio;
    final c = centre.floor();
    var sum = 0.0, wsum = 0.0;
    final span = (half / cutoff).ceil();
    for (var k = c - span + 1; k <= c + span; k++) {
      if (k < 0 || k >= pcm.length) continue;
      final t = (k - centre) * cutoff;
      final sinc = t == 0 ? 1.0 : math.sin(math.pi * t) / (math.pi * t);
      final win = 0.5 + 0.5 * math.cos(math.pi * t / half);
      if (t.abs() >= half) continue;
      final wgt = sinc * win;
      sum += pcm[k] * wgt;
      wsum += wgt;
    }
    out[i] = (wsum == 0 ? 0 : sum / wsum).round().clamp(-32768, 32767);
  }
  return out;
}
