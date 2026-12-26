import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/ui/critter_clips.dart';
import 'package:mp3sorter/ui/mascot.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

// stagfoo-design's mascot rule: every critter the user sees is the pinned
// one in 3D, never the flat SfCritter.
void main() {
  for (final mood in [...critterClips.keys, 'sleepy', 'surprised']) {
    testWidgets('Critter3D($mood) is the 3D render', (t) async {
      await t.pumpWidget(MaterialApp(home: Center(child: Critter3D(mood: mood))));
      expect(find.byType(SfCritter), findsNothing);
      final img = t.widget<Image>(find.byType(Image));
      final want = critterClips[mood] ?? critterClips[CritterMood.idle]!;
      expect((img.image as AssetImage).assetName, want.asset);
    });
  }
}
