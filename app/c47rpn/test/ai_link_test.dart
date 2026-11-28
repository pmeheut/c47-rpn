// SPDX-License-Identifier: GPL-3.0-only
// The AI link: the family contract on both models, and the tools on a real engine.
import 'dart:convert';
import 'dart:io';

import 'package:c47rpn/main.dart';
import 'package:c47rpn/src/ai_link.dart';
import 'package:c47rpn/src/engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_server/contract.dart';
import 'package:mcp_server/mcp_server.dart';

void main() {
  final app = Directory.current.path;
  final repo = Directory.current.parent.parent.path;
  for (final m in ['c47', 'r47']) {
    Engine.libraryPaths[m] = '$repo/build/mac/$m/libc47engine_$m.dylib';
  }
  final skins = {
    for (final l in AppLayout.values)
      l: jsonDecode(File('$app/assets/skins/${l.skin}.json').readAsStringSync()) as Map<String, Object?>,
  };

  Future<void> settle(WidgetTester tester, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  Future<AiHost> start(WidgetTester tester, CalcModel model) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final data = Directory.systemTemp.createTempSync('c47ai').path;
    File('$data/settings.json').writeAsStringSync(jsonEncode({'model': model.id}));
    tester.view.physicalSize = const Size(420 * 2, 752 * 2);
    tester.view.devicePixelRatio = 2;
    await tester.pumpWidget(C47App(skins: skins, dataDir: data, firstModel: model));
    await settle(tester, 20);
    return tester.state(find.byType(CalculatorScreen)) as AiHost;
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    debugDefaultTargetPlatformOverride = null;
    tester.view.reset();
  }

  var id = 0;
  Future<Map<String, Object?>> call(WidgetTester tester, McpServer s, String name, [Map<String, Object?> args = const {}]) async {
    final r = await tester.runAsync(() => s.handle({
          'jsonrpc': '2.0',
          'id': ++id,
          'method': 'tools/call',
          'params': {'name': name, 'arguments': args},
        }));
    final result = r!['result']! as Map;
    final text = ((result['content']! as List).first as Map)['text'] as String;
    if (result['isError'] == true) throw StateError(text);
    return jsonDecode(text) as Map<String, Object?>;
  }

  for (final model in CalcModel.values) {
    testWidgets('the family contract (${model.id})', (tester) async {
      final h = await start(tester, model);
      final problems = await tester.runAsync(
        () => familyContractProblems(c47McpServer(h), name: 'c47-rpn', models: ['c47', 'r47']),
      );
      expect(problems, isEmpty);
      await end(tester);
    });

    testWidgets('keys: 2 ENTER 3 yˣ gives 8, f/g shifts, numbers (${model.id})', (tester) async {
      final h = await start(tester, model);
      final s = c47McpServer(h);
      var st = await call(tester, s, 'press_keys', {
        'keys': ['EXIT', '2', 'ENTER', '3', 'yˣ'],
      });
      expect((st['stack']! as Map)['X'], '8');
      st = await call(tester, s, 'press_keys', {
        'keys': ['-1.5e3', 'ENTER', 'π', '+'],
      });
      expect((st['stack']! as Map)['X'], startsWith('-1496.858'));
      expect(st['calculator'], model.id);
      expect(st['display'], isNotEmpty);
      await expectLater(call(tester, s, 'press_keys', {'keys': ['1', 'NO SUCH']}), throwsStateError);
      // π is an f function on both: g π is refused.
      await expectLater(call(tester, s, 'press_keys', {'keys': ['g π']}), throwsStateError);
      st = await call(tester, s, 'press_keys', {'keys': ['f π']});
      expect((st['stack']! as Map)['X'], startsWith('3.14159'));
      await end(tester);
    });

    testWidgets('programs: load, list, load the listing back, step, breakpoints (${model.id})', (tester) async {
      final h = await start(tester, model);
      final s = c47McpServer(h);
      const listing = '''
LBL 'SQ'
x²
π
×
1.5
+
STO 05
x=? 0.
GTO 01
LBL 01
VIEW 'abc'
'Hello'
RTN''';
      final loaded = await call(tester, s, 'load_program', {'listing': listing});
      final lines = loaded['lines']! as List;
      expect(lines, hasLength(14)); // with END
      expect((lines[1] as Map)['step'], 'x²');
      final p = await call(tester, s, 'get_program');
      final again = await call(tester, s, 'load_program', {'listing': p['listing']});
      expect([for (final l in again['lines']! as List) (l as Map)['codes']], [for (final l in lines) (l as Map)['codes']]);
      expect(again['replaced'], p['listing']);

      // ASCII spellings, and a refused listing that changes nothing.
      await expectLater(call(tester, s, 'load_program', {'listing': 'LBL A\nNO SUCH STEP'}), throwsStateError);
      expect((await call(tester, s, 'get_program'))['listing'], p['listing']);

      await call(tester, s, 'press_keys', {'keys': ['EXIT', '2']});
      await call(tester, s, 'debug', {'action': 'goto', 'line': 1});
      var d = await call(tester, s, 'debug', {'action': 'step'});
      d = await call(tester, s, 'debug', {'action': 'step'});
      expect(d['line'], 3);
      expect((d['stack']! as Map)['X'], '4');
      await call(tester, s, 'debug', {'action': 'breakpoint', 'line': 7});
      d = await call(tester, s, 'debug', {'action': 'run'});
      expect(d['line'], 7);
      expect(d['atBreakpoint'], true);
      expect((d['stack']! as Map)['X'], startsWith('14.06637'));
      await call(tester, s, 'debug', {'action': 'clear_breakpoints'});
      d = await call(tester, s, 'debug', {'action': 'run'});
      expect(d['mode'], 'run');
      await end(tester);
    });

    testWidgets('find_command and the readable names (${model.id})', (tester) async {
      final h = await start(tester, model);
      final s = c47McpServer(h);
      final f = await call(tester, s, 'find_command', {'text': 'x²'});
      expect(((f['commands']! as List).first as Map)['name'], 'x²');
      final sto = await call(tester, s, 'find_command', {'text': 'STO'});
      expect((sto['commands']! as List).first, {'name': 'STO', 'parameter': 'register'});
      await end(tester);
    });
  }
}
