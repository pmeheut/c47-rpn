// The Mac window: the computer keyboard, mouse clicks on the keys, the menu bar left alone.
import 'dart:convert';
import 'dart:io';

import 'package:c47rpn/main.dart';
import 'package:c47rpn/src/engine.dart';
import 'package:c47rpn/src/readable_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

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
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> start(WidgetTester tester, {AppLayout layout = AppLayout.faithful, CalcModel model = CalcModel.c47}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final data = Directory.systemTemp.createTempSync('c47desk').path;
    File('$data/settings.json').writeAsStringSync(jsonEncode({'layout': layout.name, 'model': model.id}));
    tester.view.physicalSize = const Size(420 * 2, 752 * 2);
    tester.view.devicePixelRatio = 2;
    await tester.pumpWidget(C47App(skins: skins, dataDir: data, firstModel: model));
    await settle(tester, 20);
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    debugDefaultTargetPlatformOverride = null;
    tester.view.reset();
  }

  for (final (layout, digit, digitKey, result) in [
    (AppLayout.faithful, '7', LogicalKeyboardKey.digit7, '0.142 857 142 857 142 857 1'),
    (AppLayout.phone, '6', LogicalKeyboardKey.digit6, '0.166 666 666 666 666 666 7'),
  ]) {
    testWidgets('computer keyboard: Esc $digit Enter \\ gives 1/$digit (${layout.name})', (tester) async {
      await start(tester, layout: layout);
      for (final k in [
        LogicalKeyboardKey.escape,
        digitKey,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.backslash,
      ]) {
        await tester.sendKeyEvent(k);
        await settle(tester, 4);
      }
      await settle(tester);
      expect(shown(tester), contains(result));
      await end(tester);
    });
  }

  // The R47's shift keys are f and g (10, 11), not the C47's f/g (27, the R47's ↓): its typed
  // f functions pressed ↓ first (2026-11-28).
  testWidgets('computer keyboard on the R47: Esc 3 0 J gives SIN 30 = 0.5', (tester) async {
    await start(tester, model: CalcModel.r47);
    for (final k in [
      LogicalKeyboardKey.escape,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit0,
      LogicalKeyboardKey.keyJ,
    ]) {
      await tester.sendKeyEvent(k);
      await settle(tester, 4);
    }
    await settle(tester);
    expect(shown(tester), contains('0.5'));
    await end(tester);
  });

  testWidgets('mouse clicks on the keys: 3 ENTER 1/x gives 1/3', (tester) async {
    await start(tester);
    for (final legend in ['EXIT', '3', 'ENTER', '1/x']) {
      final g = await tester.startGesture(tester.getCenter(find.text(legend).last),
          kind: PointerDeviceKind.mouse, buttons: kPrimaryButton);
      await settle(tester, 2);
      await g.up();
      await settle(tester, 3);
    }
    await settle(tester);
    expect(shown(tester), contains('0.333 333 333 333 333 333 3'));
    await end(tester);
  });

  // On a foldable iPhone, unfolding once switched the screen to the pixels. The display style is
  // one setting, Readable unless chosen in MENU, whatever the size.
  testWidgets('unfolding a phone keeps the readable screen', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final data = Directory.systemTemp.createTempSync('c47fold').path;
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    await tester.pumpWidget(C47App(skins: skins, dataDir: data, firstModel: CalcModel.c47));
    await settle(tester, 20);
    expect(find.byType(ReadableScreen), findsOneWidget);
    tester.view.physicalSize = const Size(820 * 3, 1180 * 3);   // unfolded: tablet width
    await settle(tester, 10);
    expect(find.byType(ReadableScreen), findsOneWidget);
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);    // folded again
    await settle(tester, 10);
    expect(find.byType(ReadableScreen), findsOneWidget);
    await end(tester);
  });
}

String shown(WidgetTester tester) => [
      for (final w in tester.widgetList<RichText>(find.byType(RichText)))
        if (w.text.toPlainText().contains(RegExp(r'[0-9]'))) w.text.toPlainText(),
    ].join(' / ').replaceAll(RegExp('[\u2006-\u200a\u202f\u00a0]'), ' ');
