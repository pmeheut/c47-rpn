// SPDX-License-Identifier: GPL-3.0-only
// The Windows engine DLLs are built on the Mac and committed (native/build_windows.sh): this fails when
// the engine or our C changed since, so a Windows package never ships an old engine.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native/prebuilt matches the sources', () {
    final repo = Directory.current.parent.parent.path;
    final r = Process.runSync('$repo/native/build_windows.sh', ['--check']);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
  }, skip: Platform.isMacOS ? false : 'the DLLs are built on the Mac');
}
