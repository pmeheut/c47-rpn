// SPDX-License-Identifier: GPL-3.0-only
// A key assigned in USER mode to a program shows the program's name, as on the simulator, not
// "XEQ" (forum t=5087: an R47 key holding the program CREG read "XEQ").
// Run after native/build_mac.sh r47.
@TestOn('mac-os')
library;

import 'dart:io';

import 'package:c47rpn/src/engine.dart';
import 'package:c47rpn/src/legends.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final repo = Directory.current.parent.parent.path;
  Engine.libraryPaths['r47'] = '$repo/build/mac/r47/libc47engine_r47.dylib';

  test('a key holding a program shows its name in USER mode', () async {
    final dir = Directory.systemTemp.createTempSync('user_labels');
    final e = Engine.load(CalcModel.r47)..start(dir.path, factoryReset: true);
    await Future.delayed(const Duration(milliseconds: 300));
    final path = '${dir.path}/s.s47';
    expect(e.saveState(path), isTrue);
    var lines = File(path).readAsLinesSync();
    // The DRG key (34, the tenth) given XEQ ‘CREG’.
    final k = lines.indexOf('KEYBOARD_ASSIGNMENTS') + 2 + 9;
    final row = lines[k].split(' ');
    expect(row[0], '34');
    row[1] = '3';   // ITM_XEQ
    lines[k] = row.join(' ');
    final a = lines.indexOf('KEYBOARD_ARGUMENTS') + 1;
    final n = int.parse(lines[a]);
    lines[a] = '${n + 1}';
    lines.insert(a + 1, '${9 * 6} CREG');
    File(path).writeAsStringSync('${lines.join('\n')}\n');
    expect(e.loadState(path), isTrue);
    await Future.delayed(const Duration(milliseconds: 300));
    expect(legendsOf(e, KeyboardMode.normal)['9']!.primary, 'DRG');   // USER mode off: the key's own
    Future<void> press(int k) async {
      e.keyDown(k);
      await Future.delayed(const Duration(milliseconds: 150));
      e.keyUp(k);
      await Future.delayed(const Duration(milliseconds: 300));
    }
    await press(10);   // f
    await press(9);    // USER

    final l = legendsOf(e, KeyboardMode.normal);
    expect(l['9']!.primary, 'CREG');
    expect(l['9']!.g, 'ASN');
    expect(l['17']!.primary, 'XEQ');   // the XEQ key itself is not assigned: it keeps its name
    e.stop();
    dir.deleteSync(recursive: true);
  });
}
