// SPDX-License-Identifier: GPL-3.0-only
// The engine's 400 x 240 screen, whole or in part, drawn dot by dot (the "Original pixels" screen).
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'engine.dart';

/// The engine draws its menu-key labels in rows of 23 pixels from y = 217 up (softmenus.c).
const softkeyTop = 217;

/// Rows [top, bottom) of the screen, stretched over the widget. Each dark pixel is drawn as its own
/// square at its exact place: stretching the picture by an uneven factor doubles some dot columns
/// and drops others, which made the pixel screen unreadable on the Mac.
class ScreenView extends StatelessWidget {
  const ScreenView({super.key, required this.pixels, required this.ink, required this.top, required this.bottom});
  final Uint8List? pixels;
  final Color ink;
  final int top, bottom;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _Dots(pixels, ink, top, bottom),
        size: Size.infinite,
      );
}

class _Dots extends CustomPainter {
  _Dots(this.pixels, this.ink, this.top, this.bottom);
  final Uint8List? pixels;
  final Color ink;
  final int top, bottom;

  @override
  void paint(Canvas canvas, Size size) {
    final px = pixels;
    if (px == null) return;
    const w = Engine.width;
    final sx = size.width / w, sy = size.height / (bottom - top);
    // One path of horizontal runs, filled once, so neighbouring dots join without seams.
    final path = Path();
    for (var y = top; y < bottom; y++) {
      var x = 0;
      while (x < w) {
        if (px[y * w + x] == 0) {
          x++;
          continue;
        }
        final start = x;
        while (x < w && px[y * w + x] != 0) {
          x++;
        }
        path.addRect(Rect.fromLTRB(start * sx, (y - top) * sy, x * sx, (y - top + 1) * sy));
      }
    }
    canvas.drawPath(path, Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_Dots old) => old.pixels != pixels || old.ink != ink || old.top != top || old.bottom != bottom;
}
