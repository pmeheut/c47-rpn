// SPDX-License-Identifier: GPL-3.0-only
// A tool, not a check: prints both models' key legends (normal keyboard), for the AI link's key names.
import 'dart:io';

import 'package:c47rpn/src/engine.dart';
import 'package:c47rpn/src/legends.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final repo = Directory.current.parent.parent.path;
  test('dump', () {
    for (final m in CalcModel.values) {
      Engine.libraryPaths[m.id] = '$repo/build/mac/${m.id}/libc47engine_${m.id}.dylib';
      final dir = Directory.systemTemp.createTempSync('legends');
      final e = Engine.load(m)..start(dir.path, factoryReset: true);
      final l = legendsOf(e, KeyboardMode.normal);
      // ignore: avoid_print
      print('${m.id}: ${[for (final x in l.entries) '${x.key}=${x.value.primary}|${x.value.f}|${x.value.g}'].join('  ')}');
      e.stop();
    }
  });
}
