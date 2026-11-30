// SPDX-License-Identifier: GPL-3.0-only
// The rule for where a saved desktop window may reopen, in both of its copies: the C one of the
// Windows and Linux runners (windows/runner/window_fit.h) and the Swift one of the macOS runner
// (WindowShape.fit). Each is compiled with the host's compilers and given the same cases.
@TestOn('mac-os')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Two side-by-side work areas (a laptop and a larger monitor to its right), then a small one.
const areas = [
  [0, 0, 1440, 875],
  [1440, 0, 1920, 1050],
];
const small = [
  [0, 0, 300, 500],
];

/// saved frame, areas, expected frame or null for the default. Minimum 320 x 560.
final cases = <(List<int>, List<List<int>>, List<int>?)>[
  ([100, 50, 420, 780], areas, [100, 50, 420, 780]), // fits: unchanged
  ([1200, 50, 420, 780], areas, [1020, 50, 420, 780]), // across the edge, mostly on the left
  ([1700, 50, 420, 780], areas, [1700, 50, 420, 780]), // on the monitor
  ([5000, 5000, 420, 780], areas, null), // that monitor is gone
  ([0, 0, 3000, 3000], areas, [1440, 0, 1920, 1050]), // larger than any: the one it covers most
  ([100, 100, 100, 100], areas, [100, 100, 320, 560]), // below the minimum
  ([0, 0, 200, 200], small, [0, 0, 320, 560]), // the minimum is kept even on a tiny screen
  ([10, 10, 0, 780], areas, null), // nothing saved
  ([-300, 600, 420, 780], areas, [0, 95, 420, 780]), // partly off the left and bottom
  ([10, 10, 420, 800], [[0, 0, 1280, 732]], [10, 0, 420, 732]), // the default on a small screen
];

String expected() =>
    cases.map((c) => c.$3 == null ? 'default' : c.$3!.join(' ')).join('\n');

void main() {
  final app = Directory.current.path;
  late Directory dir;
  setUpAll(() => dir = Directory.systemTemp.createTempSync('window_fit'));
  tearDownAll(() => dir.deleteSync(recursive: true));

  test('the C rule (Windows and Linux runners)', () async {
    final body = StringBuffer();
    for (final (saved, list, _) in cases) {
      final a = list.map((r) => '{${r.join(',')}}').join(',');
      body.writeln('{ WindowFitRect a[] = {$a}; WindowFitRect r;'
          ' if (WindowFit((WindowFitRect){${saved.join(',')}}, a, ${list.length}, 320, 560, &r))'
          ' printf("%ld %ld %ld %ld\\n", r.x, r.y, r.w, r.h); else printf("default\\n"); }');
    }
    final src = File('${dir.path}/t.c')
      ..writeAsStringSync('#include <stdio.h>\n#include "$app/windows/runner/window_fit.h"\n'
          'int main(void) {\n$body return 0; }\n');
    final build = await Process.run('cc', ['-Wall', '-Werror', '-o', '${dir.path}/tc', src.path]);
    expect(build.exitCode, 0, reason: '${build.stderr}');
    final run = await Process.run('${dir.path}/tc', []);
    expect((run.stdout as String).trim(), expected());
  });

  test('the Swift rule (macOS runner) gives the same frames', () async {
    final runner = File('$app/macos/Runner/MainFlutterWindow.swift').readAsStringSync();
    final start = runner.indexOf('enum WindowShape {');
    final end = runner.indexOf('\n}\n', start) + 3;
    expect(start, greaterThanOrEqualTo(0));
    final body = StringBuffer();
    String rect(List<int> r) => 'NSRect(x: ${r[0]}, y: ${r[1]}, width: ${r[2]}, height: ${r[3]})';
    for (final (saved, list, _) in cases) {
      body.writeln('show(WindowShape.fit(${rect(saved)}, in: [${list.map(rect).join(', ')}],'
          ' min: NSSize(width: 320, height: 560)))');
    }
    final src = File('${dir.path}/t.swift')
      ..writeAsStringSync('import AppKit\n${runner.substring(start, end)}\n'
          'func show(_ r: NSRect?) {\n'
          '  guard let r = r else { print("default"); return }\n'
          '  print([r.minX, r.minY, r.width, r.height].map { String(Int(\$0)) }.joined(separator: " "))\n'
          '}\n$body');
    final build = await Process.run('xcrun', ['swiftc', '-o', '${dir.path}/ts', src.path]);
    expect(build.exitCode, 0, reason: '${build.stderr}');
    final run = await Process.run('${dir.path}/ts', []);
    expect((run.stdout as String).trim(), expected());
  }, timeout: const Timeout(Duration(minutes: 2)));
}
