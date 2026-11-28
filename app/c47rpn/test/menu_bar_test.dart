// The Mac menu bar (Common's familyMenuBar) carries MENU's entries; View's choices act.
import 'dart:convert';
import 'dart:io';

import 'package:c47rpn/main.dart';
import 'package:c47rpn/src/engine.dart';
import 'package:c47rpn/src/state_files.dart';
import 'package:flutter/foundation.dart';
import 'package:calc_shell/calc_shell.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

String _dump(List<BarItem> items, [String indent = '  ']) => [
      for (final i in items)
        switch (i.kind) {
          BarItemKind.submenu => '$indent${i.title} ▸\n${_dump(i.items, '$indent  ')}',
          BarItemKind.divider => '$indent—',
          BarItemKind.system => '$indent<${i.system!.name}>',
          BarItemKind.choice => '$indent${i.checked ? '✓' : ' '} ${i.title}',
          BarItemKind.action => '$indent${i.title}${i.shortcutText != null ? '  ${i.shortcutText}' : ''}',
        },
    ].join('\n');

void main() {
  final app = Directory.current.path;
  final repo = Directory.current.parent.parent.path;
  for (final m in ['c47', 'r47']) {
    Engine.libraryPaths[m] = '$repo/build/mac/$m/libc47engine_$m.dylib';
  }

  testWidgets('Mac menu bar: MENU entries, View choices switch the model', (tester) async {
    final skins = {
      for (final l in AppLayout.values)
        l: jsonDecode(File('$app/assets/skins/${l.skin}.json').readAsStringSync()) as Map<String, Object?>,
    };
    final data = Directory.systemTemp.createTempSync('c47bar').path;
    await tester.pumpWidget(C47App(skins: skins, dataDir: data, firstModel: CalcModel.c47));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    List<BarMenu> menus() => tester.widget<FamilyMenuBar>(find.byType(FamilyMenuBar, skipOffstage: false)).menus(TargetPlatform.macOS);
    final bar = menus();
    debugPrint([for (final b in bar) '${b.title}\n${_dump(b.items)}'].join('\n'));
    final titles = bar.map((b) => b.title).toList();
    expect(titles, containsAll(['View']));

    Iterable<BarItem> all(List<BarItem> items) sync* {
      for (final i in items) {
        yield i;
        yield* all(i.items);
      }
    }
    final view = bar.firstWhere((b) => b.title == 'View');
    final r47 = all(view.items).firstWhere((i) => i.kind == BarItemKind.choice && i.title == 'R47');
    expect(all(view.items).firstWhere((i) => i.title == 'C47').checked, isTrue);
    r47.onSelect!();
    await tester.pump();
    final again = menus().firstWhere((b) => b.title == 'View');
    expect(all(again.items).firstWhere((i) => i.title == 'R47').checked, isTrue);
    expect(all(again.items).any((i) => i.title == 'Original pixels' || (i.title ?? '').contains('Original pixels')), isTrue);
    expect(all(menus().expand((b) => b.items).toList()).any((i) => (i.title ?? '').startsWith('Import a state file')), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
  });

  // Pioneer's warning: a screen replaced (model switch, import, saved state) must not leave two
  // menu bars mounted at once (PlatformMenuBar asserts there is one).
  testWidgets('Mac platform: one menu bar through model switch, import and saved states', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final skins = {
        for (final l in AppLayout.values)
          l: jsonDecode(File('$app/assets/skins/${l.skin}.json').readAsStringSync()) as Map<String, Object?>,
      };
      final data = Directory.systemTemp.createTempSync('c47bar2').path;
      Future<void> settle([int n = 10]) async {
        for (var i = 0; i < n; i++) {
          await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
      }
      await tester.pumpWidget(C47App(skins: skins, dataDir: data, firstModel: CalcModel.c47));
      await settle(20);
      expect(find.byType(PlatformMenuBar, skipOffstage: false), findsOneWidget);
      List<BarMenu> menus() => tester.widget<FamilyMenuBar>(find.byType(FamilyMenuBar, skipOffstage: false)).menus(TargetPlatform.macOS);
      Iterable<BarItem> all(List<BarItem> items) sync* {
        for (final i in items) {
          yield i;
          yield* all(i.items);
        }
      }
      BarItem item(String title) => all(menus().expand((b) => b.items).toList()).firstWhere((i) => (i.title ?? '').startsWith(title));

      item('R47').onSelect!();
      await settle();
      expect(find.byType(PlatformMenuBar, skipOffstage: false), findsOneWidget);
      item('C47').onSelect!();
      await settle();

      final copy = File('$data/import.s47');
      expect(Engine.load(CalcModel.c47).saveState(copy.path), isTrue);
      StateFiles.picker = () async => latin1.decode(copy.readAsBytesSync());
      item('Import a state file').onSelect!();
      await settle(20);
      expect(find.byType(PlatformMenuBar, skipOffstage: false), findsOneWidget);

      item('Saved states').onSelect!();
      await settle(10);
      final page = tester.widget<SavedStatesScreen>(find.byType(SavedStatesScreen));
      item('R47').onSelect!();          // a saved R47 state, loaded from the C47: model switch and load at once
      await settle();
      final r47 = page.current();
      item('C47').onSelect!();
      await settle();
      page.onLoad(r47);
      await settle(20);
      expect(find.byType(PlatformMenuBar, skipOffstage: false), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle(10);
      expect(find.byType(PlatformMenuBar), findsOneWidget);
      expect(all(menus().firstWhere((b) => b.title == 'View').items).firstWhere((i) => i.title == 'R47').checked, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // Sending the menus to the Mac closes the menu the user has open: the screen's redraws, the
  // keys typed and focus changes must not send them; a change in what they show must.
  testWidgets('Mac platform: the menus are sent once, not at every redraw', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final delegate = _CountingMenus();
    final before = WidgetsBinding.instance.platformMenuDelegate;
    WidgetsBinding.instance.platformMenuDelegate = delegate;
    try {
      final skins = {
        for (final l in AppLayout.values)
          l: jsonDecode(File('$app/assets/skins/${l.skin}.json').readAsStringSync()) as Map<String, Object?>,
      };
      final data = Directory.systemTemp.createTempSync('c47bar3').path;
      Future<void> settle([int n = 10]) async {
        for (var i = 0; i < n; i++) {
          await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
      }
      await tester.pumpWidget(C47App(skins: skins, dataDir: data, firstModel: CalcModel.c47));
      await settle(20);
      // Flutter's PlatformMenuBar sends the menus once more at its first rebuild (its initState
      // does not record what it sent): at most two at startup, before any menu can be open.
      expect(delegate.sent, lessThanOrEqualTo(2));
      final start = delegate.sent;
      // The engine redraws the screen at every key: 30 keys, many refreshes.
      for (var i = 0; i < 10; i++) {
        for (final k in [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.backspace]) {
          await tester.sendKeyEvent(k);
          await settle(2);
        }
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(10);
      expect(delegate.sent, start, reason: 'redraws, keys and focus left the menus alone');

      final bar = tester.widget<FamilyMenuBar>(find.byType(FamilyMenuBar)).menus(TargetPlatform.macOS);
      final view = bar.firstWhere((b) => b.title == 'View');
      Iterable<BarItem> all(List<BarItem> items) sync* {
        for (final i in items) {
          yield i;
          yield* all(i.items);
        }
      }
      expect(all(view.items).firstWhere((i) => i.title == 'C47').checked, isTrue);
      // Chosen as the Mac does it: through the item it was sent, after all those redraws.
      Iterable<PlatformMenuItem> sentItems(List<PlatformMenuItem> l) sync* {
        for (final i in l) {
          yield i;
          if (i is PlatformMenu) yield* sentItems(i.menus);
          if (i is PlatformMenuItemGroup) yield* sentItems(i.members);
        }
      }
      sentItems(delegate.last).firstWhere((i) => i.label.trim() == 'R47').onSelected!();
      await settle(10);
      expect(delegate.sent, start + 1, reason: 'the tick moved to R47');
      expect(sentItems(delegate.last).any((i) => i.label == '✓ R47'), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    } finally {
      WidgetsBinding.instance.platformMenuDelegate = before;
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

class _CountingMenus extends PlatformMenuDelegate {
  int sent = 0;
  List<PlatformMenuItem> last = const [];
  @override
  void setMenus(List<PlatformMenuItem> topLevelMenus) {
    sent++;
    last = topLevelMenus;
  }
  @override
  void clearMenus() {}
  @override
  bool debugLockDelegate(BuildContext context) => true;
  @override
  bool debugUnlockDelegate(BuildContext context) => true;
}
