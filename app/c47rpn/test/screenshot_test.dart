// SPDX-License-Identifier: GPL-3.0-only
// Renders the app off-screen with the real engine (macOS host) and saves pictures in build/shots.
// Run: flutter test test/screenshot_test.dart   (after native/build_mac.sh c47 and r47)
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:c47rpn/main.dart';
import 'package:c47rpn/src/engine.dart';
import 'package:c47rpn/src/state_files.dart';
import 'package:c47rpn/src/state_fix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> loadFont(String family, String path) async {
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

void main() {
  final app = Directory.current.path;   // the engine changes the working folder when it starts
  final repo = Directory.current.parent.parent.path;
  for (final m in ['c47', 'r47']) {
    Engine.libraryPaths[m] = '$repo/build/mac/$m/libc47engine_$m.dylib';
  }

  Future<void> settle(WidgetTester tester, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  const f = AppLayout.faithful, p = AppLayout.phone;
  for (final (name, layout, w, h, model, taps) in [
    ('mac-c47', f, 420.0, 752.0, CalcModel.c47, <String>[]),
    ('mac-c47-typed', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '1/x']),
    ('mac-c47-pixels', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '1/x']),
    ('mac-c47-phone', p, 420.0, 752.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '1/x']),
    ('c47-phone', f, 390.0, 844.0, CalcModel.c47, <String>[]),
    ('c47-typed', f, 390.0, 844.0, CalcModel.c47, ['EXIT', '2', 'ENTER', '3', '+']),
    ('r47-phone', f, 390.0, 844.0, CalcModel.r47, <String>[]),
    ('c47-tablet', f, 820.0, 1180.0, CalcModel.c47, <String>[]),
    ('pf-c47', p, 390.0, 844.0, CalcModel.c47, <String>[]),
    ('pf-c47-typed', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '1', '.', '5', 'ENTER', '3', '÷', '2', 'ENTER', '7', '×']),
    ('pf-c47-menu', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '2', 'ENTER', '3', '+', 'f/g', '9']),
    ('pf-c47-pixels', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '2', 'ENTER', '3', '+']),
    ('pf-c47-entry', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '1', '.', '2', '5', 'EEX', '3']),
    ('pf-c47-error', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '1', 'ENTER', '0', '÷']),
    ('pf-r47', p, 390.0, 844.0, CalcModel.r47, ['EXIT', '2', 'ENTER', '3', '+']),
    ('c47-readable', f, 390.0, 844.0, CalcModel.c47, ['EXIT', '2', 'ENTER', '3', '+', 'f/g', '9']),
    ('pf-c47-plotmenu', p, 390.0, 844.0, CalcModel.c47,
        ['EXIT', '1', 'ENTER', '1', 'Σ+', '2', 'ENTER', '4', 'Σ+', '3', 'ENTER', '9', 'Σ+', '4', 'ENTER', '1', '6', 'Σ+', 'f/g', 'f/g', '÷']),
    ('pf-c47-graph', p, 390.0, 844.0, CalcModel.c47,
        ['EXIT', '1', 'ENTER', '1', 'Σ+', '2', 'ENTER', '4', 'Σ+', '3', 'ENTER', '9', 'Σ+', '4', 'ENTER', '1', '6', 'Σ+', 'f/g', 'f/g', '÷', 'f/g', 'f/g', 'Σy']),
    ('pf-c47-seventh', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '1/x']),
    ('state-c47', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '@load']),
    ('state-c47-after', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '@load', 'x↔y', 'x↔y']),
    ('mac-state', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load']),
    ('mac-state-xeq', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load', 'XEQ']),
    ('mac-state-prog', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load', 'XEQ', '@F2']),
    ('mac-state-prog2', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load', 'XEQ', '@F2', '↓']),
    ('mac-state-prog3', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load', 'XEQ', '@F2', '↓', '↓']),
    ('mac-state-f-pixels', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load', 'f/g']),
    ('mac-state-g', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load', 'f/g', 'f/g']),
    ('state-phone-f', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '@load', 'f/g']),
    ('mac-state-f', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load', 'f/g']),
    ('state-r47-restart', p, 445.0, 626.0, CalcModel.r47, ['EXIT', '@load', '@quit']),
    ('state-r47-loaded', p, 445.0, 626.0, CalcModel.r47, ['EXIT', '@load']),
    ('state-r47-pref-exit', p, 445.0, 626.0, CalcModel.r47, ['EXIT', '@load', 'f', '1', 'EXIT']),
    ('state-r47-from-pref', p, 445.0, 626.0, CalcModel.r47, ['EXIT', 'f', '1', '@load']),
    ('state-r47-from-pref-exit', p, 445.0, 626.0, CalcModel.r47, ['EXIT', 'f', '1', '@load', 'EXIT']),
    ('state-twice', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '@load', '@load']),
    ('state-twice-menu', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '7', 'ENTER', 'MENU', 'Import a state file', '@close', 'MENU', 'Import a state file']),
    ('state-raw-then-import', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '@loadraw', 'EXIT', 'MENU', 'Import a state file']),
    ('switch-r47-c47', p, 390.0, 844.0, CalcModel.r47, ['EXIT', 'MENU', 'Calculator', 'C47', '@close']),
    ('r47-keys-menu', p, 390.0, 844.0, CalcModel.r47, ['EXIT', 'g', '1']),
    ('r47-keys-fg-blank', p, 390.0, 844.0, CalcModel.r47, ['EXIT', 'g', '1', 'f', 'RIBBONS', 'EXIT']),
    // The engine is one per process: put the R47 back to its own arrangement for the cases after.
    ('r47-keys-back', p, 390.0, 844.0, CalcModel.r47, ['EXIT', 'f/g', 'f/g', '1', 'f/g', '@F1', 'EXIT']),
    ('switch-shared', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '3', 'MENU', 'Calculator', 'R47', '@close']),
    ('switch-separate', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '3', 'MENU', 'Calculator', 'One calculator for C47 and R47', 'R47', '@close']),
    ('switch-shared-conv', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '@load', 'MENU', 'Calculator', 'R47', '@close']),
    ('device-c47', p, 445.0, 626.0, CalcModel.c47, <String>[]),
    ('device-r47', p, 445.0, 626.0, CalcModel.r47, <String>[]),
    ('device-r47-exit', p, 445.0, 626.0, CalcModel.r47, ['EXIT']),
    ('mac-light-remembered', f, 420.0, 752.0, CalcModel.c47, ['EXIT']),
    ('mac-r47-remembered', f, 420.0, 752.0, CalcModel.c47, ['EXIT']),
    ('mac-quit', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '1', '2', '3', 'ENTER', '4', '@quit']),
    ('mac-state-10cm', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load', '1', '0', '@F1', '@wait']),
    ('mac-state-F1', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load', '@F1']),
    ('mac-state-ffexit', f, 420.0, 752.0, CalcModel.c47, ['EXIT', '@load', 'f/g', 'f/g', 'f/g', 'f/g', 'EXIT', '7']),
    ('state-import', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '7', 'ENTER', 'MENU', 'Import a state file']),
    ('state-import-r47', p, 390.0, 844.0, CalcModel.r47, ['EXIT', '7', 'ENTER', 'MENU', 'Import a state file']),
    ('state-import-r47-later', p, 390.0, 844.0, CalcModel.r47, ['EXIT', '7', 'ENTER', 'MENU', 'Import a state file', '@wait']),
    ('state-import-closed', p, 390.0, 844.0, CalcModel.r47, ['EXIT', '7', 'ENTER', 'MENU', 'Import a state file', '@close']),
    ('state-saved', p, 390.0, 844.0, CalcModel.c47, ['EXIT', '7', 'ENTER', 'MENU', 'Import a state file', '@close', 'MENU', 'Saved states']),
    ('pf-c47-small', p, 360.0, 740.0, CalcModel.c47, <String>[]),
    // Landscape on large screens: the screen above the keys (never side by
    // side). A foldable phone unfolded is 890 x 626 points sideways, an iPad 1180 x 820.
    ('duo-land-readable', f, 951.0, 669.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '1/x']),
    ('pf-duo-fold', p, 466.0, 610.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '1/x']),
    ('r47-pref-readable', f, 390.0, 844.0, CalcModel.r47, ['EXIT', 'f', '1']),
    ('r47-prefs-f-readable', f, 390.0, 844.0, CalcModel.r47, ['EXIT', 'f', '1', 'f']),
    ('pf-duo-tall', p, 669.0, 951.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '1/x']),
    ('pf-duo-land', p, 951.0, 669.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '1/x']),
    ('ipad-land-readable', f, 1180.0, 820.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '1/x']),
    ('pf-ipad-land', p, 1180.0, 820.0, CalcModel.c47, ['EXIT', '7', 'ENTER', '1/x']),
  ]) {
    testWidgets(name, (tester) async {
      await loadFont('C47Standard', '$app/assets/fonts/C47__StandardFont.ttf');
      await loadFont('Roboto', '/System/Library/Fonts/Supplemental/Arial Unicode.ttf');
      final skins = {
        for (final l in AppLayout.values)
          l: jsonDecode(File('$app/assets/skins/${l.skin}.json').readAsStringSync()) as Map<String, Object?>,
      };
      final data = Directory.systemTemp.createTempSync('c47shot').path;
      File('$data/settings.json').writeAsStringSync(jsonEncode({
        'layout': layout.name,
        if (name.contains('remembered')) 'model': 'r47',   // R47 picked last time, the app starts on C47
        if (name.contains('light')) 'theme': 'light',
        'screen': name.contains('pixels') || (layout == f && !name.contains('readable') && !name.startsWith('mac')) ? 'pixels' : 'readable',
      }));
      // A calculator memory copied from a device (BACKUP=path), to see what that device shows.
      if (Platform.environment['BACKUP'] case final b? when name.startsWith('device-')) {
        Directory('$data/${model.id}').createSync(recursive: true);
        File(b).copySync('$data/${model.id}/${model == CalcModel.c47 ? 'backup.cfg' : 'backupR47.cfg'}');
      }
      tester.view.physicalSize = Size(w * 2, h * 2);
      tester.view.devicePixelRatio = 2;
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key: key, child: C47App(skins: skins, dataDir: data, firstModel: model)));
      await settle(tester, 20);
      if (Platform.environment['STATE'] case final path?) {
        StateFiles.picker = () async => latin1.decode(File(path).readAsBytesSync());
      }
      for (final legend in taps) {
        if (legend == '@wait') {
          await tester.runAsync(() => Future.delayed(const Duration(seconds: 7)));   // the note goes
          await settle(tester, 10);
          continue;
        }
        if (legend == '@close') {
          // The ✕ of the message at the bottom.
          await tester.tap(find.byIcon(Icons.close).hitTestable().first);
          await settle(tester, 10);
          continue;
        }
        if (legend == '@quit') {
          // Cmd-Q on the Mac: the system asks the app to exit, then a new app starts on the same data.
          // The process ends right after, without stopping the engine (which also saves): the
          // memory file must be written by the time the exit is answered.
          final memory = File('$data/${model.id}/${model == CalcModel.c47 ? 'backup.cfg' : 'backupR47.cfg'}');
          final before = memory.existsSync() ? memory.readAsBytesSync() : null;
          await tester.runAsync(() => tester.binding.defaultBinaryMessenger.handlePlatformMessage('flutter/platform',
              const JSONMethodCodec().encodeMethodCall(const MethodCall('System.requestAppExit')), (_) {}));
          await settle(tester, 5);
          expect(memory.existsSync() && (before == null || !listEquals(before, memory.readAsBytesSync())), isTrue,
              reason: 'quitting did not save');
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(RepaintBoundary(key: key, child: C47App(skins: skins, dataDir: data, firstModel: model)));
          await settle(tester, 20);
          continue;
        }
        if (legend.startsWith('@F')) {
          // A menu key typed on the computer keyboard (F1-F6).
          final k = [LogicalKeyboardKey.f1, LogicalKeyboardKey.f2, LogicalKeyboardKey.f3,
            LogicalKeyboardKey.f4, LogicalKeyboardKey.f5, LogicalKeyboardKey.f6][int.parse(legend.substring(2)) - 1];
          await tester.sendKeyDownEvent(k);
          await settle(tester, 2);
          await tester.sendKeyUpEvent(k);
          await settle(tester, 5);
          continue;
        }
        if (legend == '@loadraw') {
          // The state file as the app loaded it before 2026-11-28: no mending of old memory sizes.
          final path = Platform.environment['STATE'];
          if (path == null) return;
          await tester.runAsync(() async => expect(Engine.load(model).loadState(path), isTrue));
          await settle(tester, 10);
          continue;
        }
        if (legend == '@load') {
          // A state file to look at (STATE=path): loaded as the engine's LOADST would.
          final path = Platform.environment['STATE'];
          if (path == null) return;
          final fixed = '${Directory.systemTemp.createTempSync('c47state').path}/state.s47';
          final (mended, dropped) = dropUnreadablePrograms(fixProgramPlace(latin1.decode(File(path).readAsBytesSync())), Engine.load(model).itemParam);
          print('left out: $dropped');
          File(fixed).writeAsBytesSync(latin1.encode(mended));
          await tester.runAsync(() async => expect(Engine.load(model).loadState(fixed), isTrue));
          await settle(tester, 10);
          continue;
        }
        final gesture = await tester.startGesture(tester.getCenter(find.text(legend).last));
        await settle(tester, 2);
        await gesture.up();
        await settle(tester, 3);
      }
      await settle(tester);
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final png = await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        return (await image.toByteData(format: ui.ImageByteFormat.png))!;
      });
      Directory('$repo/build/shots').createSync(recursive: true);
      File('$repo/build/shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    });
  }
}
