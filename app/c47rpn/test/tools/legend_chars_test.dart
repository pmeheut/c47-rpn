// Lists the unusual characters in the engine's key legends (for font coverage checks).
import 'dart:io';
import 'package:c47rpn/src/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('legend characters', () {
    final repo = Directory.current.parent.parent.path;
    final chars = <int, Set<String>>{};
    for (final m in CalcModel.values) {
      Engine.libraryPaths[m.id] = '$repo/build/mac/${m.id}/libc47engine_${m.id}.dylib';
      final e = Engine.load(m)..start(Directory.systemTemp.createTempSync('lc').path);
      for (var k = 0; k <= 36; k++) {
        for (final l in LabelLayer.values) {
          final s = e.keyLabel(k, l);
          for (final r in s.runes) {
            if (r > 0x7e) (chars[r] ??= {}).add("$s@${m.id}:$k:${l.name}");
          }
        }
      }
      e.stop();
    }
    for (final r in chars.keys.toList()..sort()) {
      print('U+${r.toRadixString(16).padLeft(4, '0')} ${String.fromCharCode(r)}  ${chars[r]!.take(4).join(' | ')}');
    }
  });
}
