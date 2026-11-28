// SPDX-License-Identifier: GPL-3.0-only
// On a simulator or device: import a state file in R47 mode through MENU, as on an iPhone where
// nothing appeared on screen, and report what the screen shows.
// flutter test integration_test/import_r47_test.dart -d <simulator> --dart-define=STATE=<path>
import 'dart:convert';
import 'dart:io';

import 'package:c47rpn/main.dart';
import 'package:c47rpn/src/engine.dart';
import 'package:c47rpn/src/state_files.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final model in [CalcModel.r47, CalcModel.c47]) {
    testWidgets('import in ${model.id}', (tester) async {
      Future<Map<String, Object?>> load(String name) async =>
          jsonDecode(await rootBundle.loadString('assets/skins/$name.json')) as Map<String, Object?>;
      final skins = {for (final l in AppLayout.values) l: await load(l.skin)};
      final data = Directory.systemTemp.createTempSync('c47it').path;
      File('$data/settings.json').writeAsStringSync(jsonEncode({'model': model.id}));
      const path = String.fromEnvironment('STATE');
      StateFiles.picker = () async => latin1.decode(File(path).readAsBytesSync());
      await tester.pumpWidget(C47App(skins: skins, dataDir: data, firstModel: CalcModel.c47));
      Future<void> wait(int frames) async {
        for (var i = 0; i < frames; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }
      await wait(40);
      String texts() => find.byType(Text).evaluate().map((e) => (e.widget as Text).data ?? '').where((t) => t.isNotEmpty).join(' | ');
      print('BEFORE ${model.id}: ${texts()}');
      await tester.tap(find.text('MENU'));
      await wait(20);
      await tester.tap(find.text('Import a state file').first);
      await wait(80);
      print('AFTER ${model.id}: ${texts()}');
    });
  }
}
