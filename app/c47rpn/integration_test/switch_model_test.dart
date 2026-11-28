// SPDX-License-Identifier: GPL-3.0-only
// On a device: start in R47, switch to C47 through MENU, and hold the screen for a screenshot
// (on an Android phone, after the switch, COS and TAN were coloured as R47's f and g).
// flutter test integration_test/switch_model_test.dart -d <device>
import 'dart:convert';
import 'dart:io';

import 'package:c47rpn/main.dart';
import 'package:c47rpn/src/engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('switch r47 to c47', (tester) async {
    Future<Map<String, Object?>> load(String name) async =>
        jsonDecode(await rootBundle.loadString('assets/skins/$name.json')) as Map<String, Object?>;
    final skins = {for (final l in AppLayout.values) l: await load(l.skin)};
    final data = Directory.systemTemp.createTempSync('c47it').path;
    File('$data/settings.json').writeAsStringSync(jsonEncode({'model': 'r47'}));
    await tester.pumpWidget(C47App(skins: skins, dataDir: data, firstModel: CalcModel.c47));
    Future<void> wait(int frames) async {
      for (var i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
    await wait(40);
    print('SHOT r47');
    await wait(100);
    await tester.tap(find.text('MENU'));
    await wait(20);
    await tester.tap(find.text('Calculator').first);
    await wait(20);
    await tester.tap(find.text('C47').last);
    await wait(20);
    print('SHOT c47');
    await wait(300);
  });
}
