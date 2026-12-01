// SPDX-License-Identifier: GPL-3.0-only
// What the engine's screen says, rebuilt from the glyphs it drew (native/bridge/glyphs.c).
import 'dart:typed_data';

import 'engine.dart';
import 'glyph_text.dart';

/// A stretch of text on one screen line: glyphs drawn next to each other.
class TextRun {
  TextRun(this.text, this.x, this.x2, this.font, this.reverse);
  final String text;
  final int x, x2;
  final ScreenFont font;
  final bool reverse;
}

/// One line of the screen, top to bottom, with its runs left to right.
class ScreenLine {
  ScreenLine(this.y, this.y2, this.runs);
  final int y, y2;
  final List<TextRun> runs;
  int get height => y2 - y;
  bool get numeric => runs.any((r) => r.font == ScreenFont.numeric);
  String get text => runs.map((r) => r.text).join(' ');
}

/// A menu key's label, as the engine drew it in the menu rows above the keys.
class SoftLabel {
  const SoftLabel(this.text, {this.reverse = false});
  final String text;
  final bool reverse;
}

class ScreenModel {
  ScreenModel({
    required this.status,
    required this.lines,
    required this.menu,
    required this.menuTop,
    required this.graphic,
    this.drawnOverStatus = false,
    this.shiftRow,
  });

  /// The status line (top 20 pixels), runs left to right.
  final List<TextRun> status;

  /// The lines between the status line and the menu rows.
  final List<ScreenLine> lines;

  /// menu[row][key]: row 0 is the plain menu, 1 and 2 its f and g rows; '' where blank.
  final List<List<SoftLabel>> menu;

  /// The top of the menu rows in screen pixels (240 when there is no menu).
  final int menuTop;

  /// The main area shows more than text (a graph, a drawing): show the engine's picture there.
  final bool graphic;

  /// A drawing reaches into the status line's rows (a program plotting on the whole screen, the
  /// forum's spiral): the picture then starts at the top, and no status line is drawn over it.
  final bool drawnOverStatus;

  /// The menu row f or g would use (1 or 2), which the engine marks with a dotted band just above
  /// the row below it; null when neither is pressed (the small underline).
  final int? shiftRow;

  static const statusHeight = 20;
  static const _menuRowTop = 217, _menuRowHeight = 23;
  static const keyX = [0, 66, 133, 200, 267, 333, 400];

  static ScreenModel read(List<ScreenGlyph> glyphs, Uint8List pixels) {
    final status = <ScreenGlyph>[], main = <ScreenGlyph>[];
    final menuGlyphs = [<ScreenGlyph>[], <ScreenGlyph>[], <ScreenGlyph>[]];
    final hasMenu = glyphs.any((g) => g.y >= _menuRowTop && g.font != ScreenFont.numeric);
    for (final g in glyphs) {
      final row = (_menuRowTop + 2 - g.y) ~/ _menuRowHeight;   // the engine draws labels 2 px below a row's top
      final inMenuRow = hasMenu && g.font != ScreenFont.numeric && g.y >= _menuRowTop - 2 * _menuRowHeight - 2;
      if (g.y2 <= statusHeight + 3 && g.y < statusHeight) {
        if (g.code == _overflowCarry) {
          status.addAll(_overflowCarryMarks(g, pixels));
        } else {
          status.add(g);
        }
      } else if (inMenuRow && row >= 0 && row <= 2) {
        menuGlyphs[row].add(g);
      } else {
        main.add(g);
      }
    }
    final rows = menuGlyphs.lastIndexWhere((r) => r.isNotEmpty) + 1;
    final menuTop = rows == 0 ? 240 : _menuRowTop - (rows - 1) * _menuRowHeight;
    final menu = [
      for (var r = 0; r < 3; r++)
        [
          for (var k = 0; k < 6; k++)
            _label(menuGlyphs[r].where((g) {
              final c = (g.x + g.x2) / 2;
              return c >= keyX[k] && c < keyX[k + 1];
            }).toList()),
        ],
    ];
    final graphic = _graphic(glyphs, pixels, menuTop);
    return ScreenModel(
      status: _runs(status, gap: 4),
      lines: _lines(main),
      menu: menu,
      menuTop: menuTop,
      graphic: graphic,
      drawnOverStatus: graphic && _strayInStatus(status, pixels),
      shiftRow: rows == 0 ? null : _shiftRow(pixels),
    );
  }

  /// The band is three dotted pixel rows ending 2 px above the rule of the row below the marked
  /// one: rows 213-215 for f (over the plain row at 217), 190-192 for g (over the f row at 194).
  /// Dotted: lit pixels across the screen but hardly ever side by side. Labels drawn in reverse
  /// (DISP's IPART, RADIX. and FPART, the set options of P.FN and PLOT) fill those rows too, with
  /// solid runs, and were taken for the band.
  static int? _shiftRow(Uint8List px) {
    bool dotted(int y) {
      var n = 0, together = 0;
      for (var x = 0; x < 400; x++) {
        if (px[y * 400 + x] == 0) continue;
        n++;
        if (x > 0 && px[y * 400 + x - 1] != 0) together++;
      }
      return n >= 150 && together * 4 < n;
    }
    for (final r in [1, 2]) {
      final rule = _menuRowTop - (r - 1) * _menuRowHeight;
      if (dotted(rule - 4) && dotted(rule - 3) && dotted(rule - 2)) return r;
    }
    return null;
  }

  /// STD_OVERFLOW_CARRY: the engine draws a two-part mark and blanks the upper half when the
  /// overflow flag is clear, the lower half when carry is clear. Read it from the pixels: O, C or nothing.
  static const _overflowCarry = 0x80a9;
  static Iterable<ScreenGlyph> _overflowCarryMarks(ScreenGlyph g, Uint8List pixels) sync* {
    bool dark(int y0, int y1) {
      for (var y = y0; y < y1; y++) {
        for (var x = g.x; x < g.x + 6 && x < 400; x++) {
          if (pixels[y * 400 + x] != 0) return true;
        }
      }
      return false;
    }
    final o = dark(2, 9), c = dark(12, 19);
    if (o) yield ScreenGlyph(code: 0x4f, font: g.font, reverse: false, x: g.x, y: g.y, x2: g.x2, y2: g.y2);
    if (c) yield ScreenGlyph(code: 0x43, font: g.font, reverse: false, x: g.x2, y: g.y, x2: g.x2 + 6, y2: g.y2);
  }

  static SoftLabel _label(List<ScreenGlyph> gs) {
    if (gs.isEmpty) return const SoftLabel('');
    final runs = _runs(gs, gap: 6);
    return SoftLabel(runs.map((r) => r.text).join(' ').trim(), reverse: gs.where((g) => g.reverse).length * 2 > gs.length);
  }

  /// Glyphs of one line into runs: a gap wider than [gap] pixels starts a new run.
  static List<TextRun> _runs(List<ScreenGlyph> gs, {required int gap}) {
    final sorted = [...gs]..sort((a, b) => a.x.compareTo(b.x));
    final runs = <TextRun>[];
    var buf = StringBuffer();
    ScreenGlyph? first, last;
    void flush() {
      if (first != null && buf.toString().trim().isNotEmpty) {
        final f = first!;
        runs.add(TextRun(buf.toString().trim(), f.x, last!.x2, f.font, f.reverse));
      }
      buf = StringBuffer();
      first = null;
    }

    for (final g in sorted) {
      final prev = last;
      if (prev != null && g.x - prev.x2 > gap) flush();
      first ??= g;
      buf.write(glyphText(g.code));
      last = g;
    }
    flush();
    return runs;
  }

  /// The main area's glyphs grouped into lines: a glyph joins a line it overlaps by half its height.
  static List<ScreenLine> _lines(List<ScreenGlyph> gs) {
    final sorted = [...gs]..sort((a, b) => a.y.compareTo(b.y));
    final groups = <(int, int, List<ScreenGlyph>)>[];
    for (final g in sorted) {
      final h = g.y2 - g.y;
      final i = groups.lastIndexWhere((l) {
        final o = (g.y2 < l.$2 ? g.y2 : l.$2) - (g.y > l.$1 ? g.y : l.$1);
        return o * 2 >= h;
      });
      if (i < 0) {
        groups.add((g.y, g.y2, [g]));
      } else {
        final l = groups[i];
        groups[i] = (l.$1 < g.y ? l.$1 : g.y, l.$2 > g.y2 ? l.$2 : g.y2, l.$3..add(g));
      }
    }
    return [
      for (final l in groups)
        if (_runs(l.$3, gap: 8) case final runs when runs.isNotEmpty) ScreenLine(l.$1, l.$2, runs),
    ];
  }

  /// Dark pixels in the status line's rows that none of its glyphs explains, beyond a few: the
  /// status line's own marks are glyphs; a row dark across most of the width is a rule.
  static bool _strayInStatus(List<ScreenGlyph> status, Uint8List px) {
    const w = Engine.width;
    var stray = 0;
    for (var y = 0; y < statusHeight; y++) {
      var row = 0;
      for (var x = 0; x < w; x++) {
        if (px[y * w + x] == 0) continue;
        if (status.any((g) => x >= g.x && x < g.x2 && y >= g.y && y < g.y2)) continue;
        row++;
      }
      if (row < w / 2) stray += row;
    }
    return stray > 60;
  }

  /// Dark pixels in the main area that no glyph explains: graphs, drawings, matrix frames.
  static bool _graphic(List<ScreenGlyph> gs, Uint8List px, int menuTop) {
    const w = Engine.width;
    final covered = Uint8List(w * Engine.height);
    for (final g in gs) {
      for (var y = g.y.clamp(0, Engine.height); y < g.y2.clamp(0, Engine.height); y++) {
        covered.fillRange(y * w + g.x.clamp(0, w), y * w + g.x2.clamp(0, w), 1);
      }
    }
    var stray = 0;
    for (var y = statusHeight + 2; y < menuTop - 1; y++) {
      var row = 0;
      for (var x = 0; x < w; x++) {
        if (px[y * w + x] != 0 && covered[y * w + x] == 0) row++;
      }
      // A row dark across most of the width is a rule, not a graph: the dotted lines a menu with
      // several pages draws above its keys (R47 PREF) took the screen to the
      // picture each time f lit them.
      if (row < w / 2) stray += row;
    }
    return stray > 600;    // a few separator lines are fine; a graph is thousands of pixels
  }
}
