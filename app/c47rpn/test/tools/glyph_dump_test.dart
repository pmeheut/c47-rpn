// Prints the glyph lines the engine has on screen after some keys (for designing the readable display).
import 'dart:io';
import 'package:c47rpn/src/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('glyph dump', () async {
    final repo = Directory.current.parent.parent.path;
    final m = Platform.environment['MODEL'] == 'r47' ? CalcModel.r47 : CalcModel.c47;
    Engine.libraryPaths[m.id] = '$repo/build/mac/${m.id}/libc47engine_${m.id}.dylib';
    final e = Engine.load(m)..start(Directory.systemTemp.createTempSync('gd').path);
    Future<void> key(int k) async {
      e.keyDown(k);
      await Future.delayed(const Duration(milliseconds: 120));
      e.keyUp(k);
      await Future.delayed(const Duration(milliseconds: 250));
    }
    await Future.delayed(const Duration(milliseconds: 800));
    final keys = (Platform.environment['KEYS'] ?? '33').split(',').where((s) => s.isNotEmpty).map(int.parse);
    for (final k in keys) {
      await key(k);
    }
    await Future.delayed(const Duration(milliseconds: 500));
    final gs = e.glyphs();
    final lines = <int, List<ScreenGlyph>>{};
    for (final g in gs) {
      (lines[g.y] ??= []).add(g);
    }
    for (final y in lines.keys.toList()..sort()) {
      final l = lines[y]!..sort((a, b) => a.x.compareTo(b.x));
      final buf = StringBuffer('y=$y h=${l.first.y2 - y}: ');
      var lastX = -1;
      for (final g in l) {
        if (lastX >= 0 && g.x - lastX > 3) buf.write(' [${g.x}] ');
        if (lastX < 0) buf.write('[${g.x}] ');
        buf.write(g.code < 0x20 ? '\\x${g.code}' : String.fromCharCode(g.code)); if (Platform.environment['HEX'] != null) buf.write('<${g.code.toRadixString(16)}>');
        if (g.reverse) buf.write('ʳ');
        lastX = g.x2;
      }
      buf.write(' {${l.map((g) => g.font.name[0]).toSet().join()}} ..$lastX');
      print(buf);
    }
    e.stop();
  });
}
