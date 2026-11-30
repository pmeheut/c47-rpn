// SPDX-License-Identifier: GPL-3.0-only
// The readable screen's reading of a picture: a drawing that reaches the top rows (where the status
// line usually is) is shown from the top, so that nothing of it is cut off.
import 'dart:math';
import 'dart:typed_data';

import 'package:c47rpn/src/engine.dart';
import 'package:c47rpn/src/screen_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// A spiral over the whole screen, as a program plotting with POINT draws it (the forum's SPIRALk).
Uint8List spiral() {
  final px = Uint8List(Engine.width * Engine.height);
  for (var t = 0.0; t < 46; t += 0.002) {
    final r = 2 * exp(0.1 * t);
    final x = (200 + r * cos(t)).round(), y = (120 + r * sin(t)).round();
    if (x >= 0 && x < Engine.width && y >= 0 && y < Engine.height) px[y * Engine.width + x] = 1;
  }
  return px;
}

void main() {
  test('a drawing over the status rows is shown from the top', () {
    final m = ScreenModel.read(const [], spiral());
    expect(m.graphic, isTrue);
    expect(m.drawnOverStatus, isTrue);
  });

  test('a drawing below the status rows keeps the status line', () {
    final px = spiral();
    px.fillRange(0, ScreenModel.statusHeight * Engine.width, 0);
    final m = ScreenModel.read(const [], px);
    expect(m.graphic, isTrue);
    expect(m.drawnOverStatus, isFalse);
  });
}
