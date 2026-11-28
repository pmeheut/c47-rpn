// SPDX-License-Identifier: GPL-3.0-only
// The key legends, read from the engine: they follow the model, USER mode and alpha entry.
import 'package:skin_renderer/skin_renderer.dart';

import 'engine.dart';
import 'glyph_text.dart';

/// The main keys' legends ('0'..'36'), in plain text for the family's legend font.
/// The menu keys ('F1'..'F6') come from the screen (screen_model.dart).
Map<String, KeyLegend> legendsOf(Engine engine, KeyboardMode mode) {
  final (p, f, g) = switch (mode) {
    KeyboardMode.normal => (LabelLayer.primary, LabelLayer.f, LabelLayer.g),
    KeyboardMode.alpha => (LabelLayer.alpha, LabelLayer.alphaF, LabelLayer.alphaG),
    KeyboardMode.argument => (LabelLayer.argument, LabelLayer.f, LabelLayer.g),
  };
  String label(int k, LabelLayer l) => engineToText(engine.keyLabel(k, l));
  return {
    for (var k = 0; k < 37; k++) '$k': KeyLegend(label(k, p), label(k, f), label(k, g)),
  };
}
