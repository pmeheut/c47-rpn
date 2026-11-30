// SPDX-License-Identifier: GPL-3.0-only
// The readable display: the engine's screen redrawn in smooth type at a size a phone can read.
// The text comes from ScreenModel; where the engine draws more than text (graphs), its picture.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:skin_renderer/skin_renderer.dart' show legendFontFallback;

import 'engine.dart';
import 'screen_model.dart';

class ReadableScreen extends StatelessWidget {
  const ReadableScreen({
    super.key,
    required this.model,
    required this.image,
    required this.ink,
    required this.paper,
    this.menuFrom = 0,
  });
  final ScreenModel model;
  final ui.Image? image;
  final Color ink, paper;

  /// The first menu row drawn on the screen: 0 all (plain, f, g), 1 only the f and g rows
  /// (the phone layout's menu keys carry the plain row), 3 none.
  final int menuFrom;

  TextStyle _style(double size, {FontWeight weight = FontWeight.w400}) => TextStyle(
        color: ink,
        fontSize: size,
        height: 1.0,
        fontWeight: weight,
        fontFeatures: const [ui.FontFeature.tabularFigures()],
        fontFamilyFallback: legendFontFallback,
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final menuRows = model.menu.lastIndexWhere((r) => r.any((l) => l.text.isNotEmpty)) + 1;
        final statusH = (box.maxHeight * 0.09).clamp(14.0, 26.0);
        final menuH = (box.maxHeight * 0.1).clamp(16.0, 30.0);
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: box.maxWidth * 0.02, vertical: 2),
          child: Column(children: [
            if (!model.drawnOverStatus) SizedBox(height: statusH, child: _status(statusH)),
            Expanded(child: model.graphic ? _picture() : _lines()),
            if (menuRows > menuFrom)
              Builder(builder: (context) {
                final size = _menuSize(context, box.maxWidth * 0.96, menuH, [for (var r = menuFrom; r < menuRows; r++) model.menu[r]]);
                return Column(children: [
                  for (var r = menuRows - 1; r >= menuFrom; r--)
                    SizedBox(height: menuH, child: _marked(r, _menuRow(model.menu[r], size))),
                ]);
              }),
          ]),
        );
      });

  Widget _status(double h) => LayoutBuilder(builder: (context, box) {
        final sx = box.maxWidth / Engine.width;
        return Stack(clipBehavior: Clip.hardEdge, children: [
          for (final r in model.status)
            Positioned(
              left: r.x * sx,
              top: 0,
              bottom: 0,
              child: Center(child: Text(r.text, style: _style(h * 0.72), maxLines: 1, softWrap: false)),
            ),
        ]);
      });

  Widget _lines() {
    final lines = model.lines;
    if (lines.isEmpty) return const SizedBox.expand();
    return LayoutBuilder(builder: (context, box) {
      final total = lines.fold<int>(0, (s, l) => s + l.height + 4);
      final digits = _digitSize(context, box.maxWidth);
      return Column(children: [
        for (final l in lines)
          SizedBox(
            height: box.maxHeight * (l.height + 4) / total,
            child: _line(l, box.maxHeight * (l.height + 4) / total, digits),
          ),
      ]);
    });
  }

  /// The height the screen needs at [width] for the status line and four stack lines at normal
  /// spacing (the phone layout sizes its screen to this, the keys take the rest).
  static double neededHeight(BuildContext context, double width) {
    final digits = digitSize(context, width * 0.96 - 0);
    return 4 + 18 + 4 * digits / 0.82 + 6;
  }

  /// One size for every stack line, as on the calculator ("no need for
  /// variable size"): the size at which a full-precision number such as 1/7 fills the width.
  /// Short numbers stay at that size rather than growing.
  static const _widest = '-0.142 857 142 857 142 857 1';
  double _digitSize(BuildContext context, double width) => digitSize(context, width);

  static double digitSize(BuildContext context, double width) {
    const probe = 100.0;
    final p = TextPainter(
      text: TextSpan(
        text: _widest,
        style: DefaultTextStyle.of(context).style.merge(const TextStyle(
              fontSize: probe,
              height: 1.0,
              fontWeight: FontWeight.w500,
              fontFeatures: [ui.FontFeature.tabularFigures()],
              fontFamilyFallback: legendFontFallback,
            )),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final w = p.width;
    p.dispose();
    return probe * width * 0.97 / w;
  }

  /// Text at the left edge stays left, text reaching the right edge goes right, the rest centres.
  Widget _line(ScreenLine l, double slot, double digits) {
    final size = math.min(digits, slot * (l.numeric ? 0.82 : 0.74));
    final weight = l.numeric ? FontWeight.w500 : FontWeight.w400;
    final left = l.runs.where((r) => r.x < 60 && r.x2 < 300).toList();
    final right = l.runs.where((r) => !left.contains(r) && r.x2 >= 340).toList();
    final middle = l.runs.where((r) => !left.contains(r) && !right.contains(r)).toList();
    Widget part(List<TextRun> rs, Alignment a, double scale) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: a,
          child: Text(rs.map((r) => r.text).join('  '), style: _style(size * scale, weight: weight), maxLines: 1),
        );
    int width(List<TextRun> rs) => rs.isEmpty ? 0 : rs.last.x2 - rs.first.x;
    if (middle.isNotEmpty && left.isEmpty && right.isEmpty) {
      return Center(child: part(middle, Alignment.center, 1));
    }
    final all = [...left, ...middle];
    return Row(children: [
      if (all.isNotEmpty)
        Flexible(
          flex: width(all).clamp(1, 400),
          child: Align(alignment: Alignment.centerLeft, child: part(all, Alignment.centerLeft, left.isNotEmpty && right.isNotEmpty ? 0.6 : 1)),
        ),
      if (right.isNotEmpty)
        Expanded(
          flex: width(right).clamp(1, 400) * 2,
          child: Align(alignment: Alignment.centerRight, child: part(right, Alignment.centerRight, 1)),
        ),
    ]);
  }

  /// One size for every menu label shown ("kg→lbm" was once smaller than its
  /// neighbours): the largest at which the widest label fits its sixth of [width].
  double _menuSize(BuildContext context, double width, double h, List<List<SoftLabel>> rows) {
    final base = DefaultTextStyle.of(context).style;
    var size = h * 0.7;
    final cell = width / 6 - 5;
    for (final row in rows) {
      for (final l in row) {
        if (l.text.isEmpty) continue;
        final p = TextPainter(
          text: TextSpan(text: l.text, style: base.merge(_style(h * 0.7))),
          textDirection: TextDirection.ltr,
        )..layout();
        if (p.width > cell) size = math.min(size, h * 0.7 * cell / p.width);
        p.dispose();
      }
    }
    return size;
  }

  /// The band the engine draws when f or g is pressed, between the marked row and the one below
  /// it, or over the marked row when the row below is not on the screen (phone layout: the f row
  /// sits at the screen's bottom edge, where a band under it covered its labels).
  Widget _marked(int r, Widget row) {
    final s = model.shiftRow;
    if (s == null) return row;
    final band = BorderSide(color: ink, width: 2.5);
    if (r == s - 1) return DecoratedBox(decoration: BoxDecoration(border: Border(top: band)), child: row);
    if (r == s && s - 1 < menuFrom) return DecoratedBox(decoration: BoxDecoration(border: Border(top: band)), child: row);
    return row;
  }

  Widget _menuRow(List<SoftLabel> row, double size) => Row(children: [
        for (final l in row)
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 1.5, vertical: 1),
              decoration: BoxDecoration(
                color: l.reverse ? ink : null,
                border: l.text.isEmpty ? null : Border(top: BorderSide(color: ink.withValues(alpha: 0.5))),
              ),
              alignment: Alignment.center,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(l.text, style: _style(size).copyWith(color: l.reverse ? paper : ink), maxLines: 1),
              ),
            ),
          ),
      ]);

  /// The engine's own picture of the main area, scaled smoothly.
  Widget _picture() => CustomPaint(
        size: Size.infinite,
        painter: _SmoothCrop(image, Rect.fromLTRB(0, model.drawnOverStatus ? 0 : ScreenModel.statusHeight.toDouble(), 400, model.menuTop.toDouble())),
      );
}

class _SmoothCrop extends CustomPainter {
  _SmoothCrop(this.image, this.src);
  final ui.Image? image;
  final Rect src;

  @override
  void paint(Canvas canvas, Size size) {
    final i = image;
    if (i == null) return;
    final scale = (size.width / src.width) < (size.height / src.height) ? size.width / src.width : size.height / src.height;
    final dst = Rect.fromCenter(center: size.center(Offset.zero), width: src.width * scale, height: src.height * scale);
    canvas.drawImageRect(i, src, dst, Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(_SmoothCrop old) => old.image != image || old.src != src;
}
