// SPDX-License-Identifier: GPL-3.0-only
// The engine bridge under conditions a user can create: a program that loops without drawing
// anything, and a state file made elsewhere with values the engine does not check.
import 'dart:convert';
import 'dart:io';

import 'package:c47rpn/src/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final repo = Directory.current.parent.parent.path;
  Engine.libraryPaths['c47'] = '$repo/build/mac/c47/libc47engine_c47.dylib';
  late Engine e;
  late String data;

  setUpAll(() {
    data = Directory.systemTemp.createTempSync('c47safe').path;
    e = Engine.load(CalcModel.c47)..start(data, factoryReset: true);
  });
  tearDownAll(() => e.stop());

  Future<bool> waitFor(bool Function() done, {int ms = 3000}) async {
    for (var t = 0; t < ms; t += 20) {
      if (done()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return done();
  }

  test('R/S stops a loop that draws nothing; saving and the AI link do not hang meanwhile', () async {
    final loaded = jsonDecode(e.ai("load 1\nLBL 'LOOP'\nLBL 01\n1\n+\nGTO 01")) as Map;
    expect(loaded['error'], isNull, reason: '$loaded');
    e.ai('debug goto 1');
    e.keyDown(35);
    e.keyUp(35);
    expect(await waitFor(() => e.running), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(e.running, isTrue);

    expect(e.save(), isFalse); // skipped, not waited for
    final asked = Stopwatch()..start();
    expect(() => e.ai('state'), throwsStateError); // busy, after its time limit
    expect(asked.elapsed, lessThan(const Duration(seconds: 8)));
    expect(e.running, isTrue);

    e.keyDown(35);
    e.keyUp(35);
    expect(await waitFor(() => !e.running), isTrue);
    expect(jsonDecode(e.ai('state')), isA<Map>()); // answering again
    expect(e.save(), isTrue);

    // EXIT stops it too, and a save of the whole state stops it by itself.
    e.ai('debug goto 1');
    e.keyDown(35);
    e.keyUp(35);
    expect(await waitFor(() => e.running), isTrue);
    e.keyDown(32);
    e.keyUp(32);
    expect(await waitFor(() => !e.running), isTrue);
    e.ai('debug goto 1');
    e.keyDown(35);
    e.keyUp(35);
    expect(await waitFor(() => e.running), isTrue);
    expect(e.saveState('$data/whole.s47'), isTrue);
    expect(e.running, isFalse);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('a state file asking for more program memory than there is, or a day 9, is refused', () {
    final good = File('$data/good.s47');
    expect(e.saveState(good.path), isTrue);
    final text = latin1.decode(good.readAsBytesSync());
    expect(text, contains('\nPROGRAMS\n'));
    expect(text, contains('\nfirstDayOfWeek\n'));

    final huge = File('$data/huge.s47')
      ..writeAsBytesSync(latin1.encode(text.replaceFirstMapped(RegExp(r'\nPROGRAMS\n\d+\n'), (_) => '\nPROGRAMS\n65000\n')));
    expect(e.loadState(huge.path), isFalse); // the engine would have ended the app
    final day = File('$data/day.s47')
      ..writeAsBytesSync(latin1.encode(text.replaceFirstMapped(RegExp(r'\nfirstDayOfWeek\n\d+\n'), (_) => '\nfirstDayOfWeek\n9\n')));
    expect(e.loadState(day.path), isFalse);
    expect(e.loadState(good.path), isTrue);
    expect(jsonDecode(e.ai('state')), isA<Map>());
  });
}
