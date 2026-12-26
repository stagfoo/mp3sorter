// How many bytes each step of reading one track pulls from disk (via /proc/self/io).
import 'dart:io';
import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/tag_io.dart';

int rchar() => int.parse(RegExp(r'rchar: (\d+)').firstMatch(File('/proc/self/io').readAsStringSync())!.group(1)!);
void main() {
  final root = Platform.environment['SCAN_BENCH_DIR'];
  test('bytes', () {
    if (root == null) return;
    final f = Directory(root).listSync(recursive: true).whereType<File>().firstWhere((f) => f.path.endsWith('.mp3'));
    print('file ${f.lengthSync()} bytes');
    var r = rchar(); readMetadata(f, getImage: true); print('readMetadata(getImage): ${rchar() - r}');
    r = rchar(); readMetadata(f, getImage: false); print('readMetadata(no image): ${rchar() - r}');
    r = rchar(); readAllMetadata(f, getImage: false); print('readAllMetadata: ${rchar() - r}');
    r = rchar(); readTrackInfo(f.path, withCover: false); print('readTrackInfo total: ${rchar() - r}');
  });
}
