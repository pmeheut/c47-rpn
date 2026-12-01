// SPDX-License-Identifier: GPL-3.0-only
// The readable screen draws a bold line where the engine marks the menu row f or g would use.
// Labels drawn in reverse (DISP, P.FN, PLOT) were taken for that mark: a bold line as if g (DISP,
// PLOT) or f (P.FN) had been pressed. Run after native/build_mac.sh c47.
@TestOn('mac-os')
library;

import 'dart:io';

import 'package:c47rpn/src/engine.dart';
import 'package:c47rpn/src/screen_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final repo = Directory.current.parent.parent.path;
  Engine.libraryPaths['c47'] = '$repo/build/mac/c47/libc47engine_c47.dylib';

  test('only a pressed f or g marks a menu row', () async {
    final e = Engine.load(CalcModel.c47)..start(Directory.systemTemp.createTempSync('shift_band').path, factoryReset: true);
    await Future.delayed(const Duration(milliseconds: 300));
    Future<void> press(int k) async {
      e.keyDown(k);
      await Future.delayed(const Duration(milliseconds: 80));
      e.keyUp(k);
      await Future.delayed(const Duration(milliseconds: 300));
    }
    int? marked() => ScreenModel.read(e.glyphs(), e.takeScreen()!).shiftRow;
    const fg = 27, exit = 32;
    // Key indices: EEX 15 (f: DISP), 3 is 30 (f: P.FN), ÷ 21 (g: PLOT), 7 is 18 (g: HOME).
    for (final (name, keys) in [
      ('DISP', [fg, 15]),
      ('P.FN', [fg, 30]),
      ('PLOT', [fg, fg, 21]),
      ('HOME', [fg, 18]),
    ]) {
      await press(exit);
      await press(exit);
      for (final k in keys) {
        await press(k);
      }
      expect(marked(), isNull, reason: '$name, nothing pressed');
      await press(fg);
      expect(marked(), 1, reason: '$name, f pressed');
      await press(fg);
      expect(marked(), 2, reason: '$name, g pressed');
      await press(fg);
      expect(marked(), isNull, reason: '$name, shift off again');
    }
    e.stop();
  });
}
