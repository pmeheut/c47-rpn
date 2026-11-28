// The family label check (skin_renderer drawnLabelProblems) on C47 RPN's skins, with the
// engine's own legends for each model.
//
// C47 exception to the family's 0.85 rule: the gold label alone above the
// key, the blue one on the face (as the HP-32SII), both clearly smaller than the main legend:
// gold about 0.70 of it, blue about 0.62. A gold label may be drawn at [goldRatio] of the main
// legend; long words a little smaller on their own, down to [goldFloor].
import 'dart:convert';
import 'dart:io';

import 'package:c47rpn/main.dart';
import 'package:c47rpn/src/engine.dart';
import 'package:c47rpn/src/legends.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skin/skin.dart';
import 'package:skin_renderer/skin_renderer.dart';

const goldRatio = (min: 0.69, max: 0.77);
const goldFloor = 0.60;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final app = Directory.current.path, repo = Directory.current.parent.parent.path;
  for (final m in CalcModel.values) {
    Engine.libraryPaths[m.id] = '$repo/build/mac/${m.id}/libc47engine_${m.id}.dylib';
  }
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'];
    final f = File('$root/bin/cache/artifacts/material_fonts/Roboto-Medium.ttf');
    await (FontLoader('Roboto')..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
  });

  for (final layout in AppLayout.values) {
    for (final m in CalcModel.values) {
      test('${layout.skin}, ${m.label}: no label problems', () {
        final engine = Engine.load(m)..start(Directory.systemTemp.createTempSync('c47labels').path);
        final skin = Skin.fromJson(
          jsonDecode(File('$app/assets/skins/${layout.skin}.json').readAsStringSync()) as Map<String, Object?>,
        ).forModel(engine.keyArrangement);
        final ratio = RegExp(r'" above: ([0-9.]+) of the main legend drawn$');
        // A gold label in the C47 range is not a problem; anything else is.
        bool allowed(String p) {
          final r = double.tryParse(ratio.firstMatch(p)?.group(1) ?? '');
          return r != null && r >= goldFloor && r <= goldRatio.max;
        }

        final problems = [
          for (final p in drawnLabelProblems(skin, legendsOf(engine, KeyboardMode.normal)))
            if (!allowed(p)) p,
        ];
        expect(problems, isEmpty);
      });
    }
  }
}
