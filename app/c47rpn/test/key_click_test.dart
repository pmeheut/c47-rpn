// SPDX-License-Identifier: GPL-3.0-only
// The key click: a light tap on each key touched on a phone, unless turned off.
import 'dart:convert';
import 'dart:io';

import 'package:c47rpn/main.dart';
import 'package:c47rpn/src/engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final app = Directory.current.path;
  final repo = Directory.current.parent.parent.path;
  for (final m in ['c47', 'r47']) {
    Engine.libraryPaths[m] = '$repo/build/mac/$m/libc47engine_$m.dylib';
  }

  Future<List<String>> taps(WidgetTester tester, {required Map<String, Object?> settings}) async {
    final skins = {
      for (final l in AppLayout.values)
        l: jsonDecode(File('$app/assets/skins/${l.skin}.json').readAsStringSync()) as Map<String, Object?>,
    };
    final data = Directory.systemTemp.createTempSync('c47click').path;
    File('$data/settings.json').writeAsStringSync(jsonEncode(settings));
    final felt = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') felt.add('${call.arguments}');
      return null;
    });
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    await tester.pumpWidget(C47App(skins: skins, dataDir: data, firstModel: CalcModel.c47));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    felt.clear();
    await tester.tap(find.text('7').last);
    await tester.pump(const Duration(milliseconds: 100));
    return felt;
  }

  testWidgets('Android phone: a light impact on each key', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await taps(tester, settings: {}), ['HapticFeedbackType.lightImpact']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Key click off: nothing', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await taps(tester, settings: {'keyClick': false}), isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('A computer: nothing', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(await taps(tester, settings: {}), isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });
}
