// SPDX-License-Identifier: GPL-3.0-only
import 'package:c47rpn/src/state_fix.dart';
import 'package:flutter_test/flutter_test.dart';

String file(List<int> p) => 'MYMENU\n0\nPROGRAMS\n${p.join('\n')}\n1\n2\nEQUATIONS\n0\n';

/// A PROGRAMS section holding [prog] (ending with .END.) at the end of a 65534-block memory, free
/// bytes after it. As in the engine, the first free byte is where .END. is (scanLabelsAndPrograms).
String section(List<int> prog, {int blocks = 8}) {
  final bytes = [...prog, ...List.filled(blocks * 4 - prog.length, 0)];
  final words = [for (var i = 0; i < blocks; i++) bytes[i * 4] | bytes[i * 4 + 1] << 8 | bytes[i * 4 + 2] << 16 | bytes[i * 4 + 3] << 24];
  final begin = 65534 - blocks, free = prog.length - 2;
  return 'PROGRAMS\n$blocks\n$begin\n0\n${begin + free ~/ 4}\n${free % 4}\n${blocks * 4 - 2 - free}\n${words.join('\n')}\nEQUATIONS\n0\n';
}

void main() {
  // LBL "A", END / LBL "X", op 5 (unknown here), END / LBL "B", END / .END.
  const a = [1, 253, 1, 65, 0x85, 0xb2], x = [1, 253, 1, 88, 5, 0x85, 0xb2], b = [1, 253, 1, 66, 0x85, 0xb2], end = [0xff, 0xff];
  int param(int op) => op == 5 ? -1 : op == 1 ? 1 : 0;   // LBL declares a label, the rest has none

  test('an unreadable program is left out, the others move down', () {
    final (out, dropped) = dropUnreadablePrograms(section([...a, ...x, ...b, ...end]), param);
    expect(dropped, ['X']);
    expect(out, section([...a, ...b, ...end]));
  });

  test('a readable file is left alone', () {
    final s = section([...a, ...b, ...end]);
    expect(dropUnreadablePrograms(s, param), (s, const <String>[]));
  });

  test('a 2023 file (16144-block memory) is moved to the end of this memory', () {
    // A real 2023 file: 3995 blocks, step at 16139+3, first free byte at 16142+3, 3 bytes free.
    final out = fixProgramPlace(file([3995, 16139, 3, 16142, 3, 3]));
    const s = 65534 - 16144;
    expect(out, file([3995, 16139 + s, 3, 16142 + s, 3, 3]));
  });

  test('a file that already fits, or has no programs, is left alone', () {
    final fits = file([10, 65530, 0, 65532, 2, 4]);   // 65532*4+2+4 = 65534*4-2
    expect(fixProgramPlace(fits), fits);
    expect(fixProgramPlace(file([0, 0, 0, 0, 0, 0])), file([0, 0, 0, 0, 0, 0]));
    expect(fixProgramPlace('no programs here'), 'no programs here');
  });

  test('a file from the 16384-block calculators is moved too', () {
    final out = fixProgramPlace(file([100, 16300, 0, 16382, 0, 6]));   // 16382*4+6 = 16384*4-2
    const s = 65534 - 16384;
    expect(out, file([100, 16300 + s, 0, 16382 + s, 0, 6]));
  });

  /// The menu sections as the engine writes them: MYMENU, MYALPHA, then USER_MENUS, then PROGRAMS.
  List<String> menu(String name, List<String> items) => [name, '18', ...items, ...List.filled(18 - items.length, '0')];
  String menus({List<String> my = const [], Map<String, List<String>> user = const {}, String before = ''}) => [
        if (before.isNotEmpty) before,
        ...menu('MYMENU', my),
        ...menu('MYALPHA', const []),
        'USER_MENUS',
        '${user.length}',
        for (final e in user.entries) ...menu(e.key, e.value),
        'PROGRAMS',
        '0',
        '',
      ].join('\n');

  test('replaceSection takes the other HOME and keeps the rest', () {
    final carried = menus(my: ['3 in'], user: {'TOOLS': ['7'], 'HOME': ['1 A', '1 B']});
    final own = menus(user: {'HOME': ['5 Z']});
    expect(replaceSection(carried, own, 'HOME'), menus(my: ['3 in'], user: {'TOOLS': ['7'], 'HOME': ['5 Z']}));
    expect(replaceSection(carried, menus(), 'HOME'), carried);
  });

  test('a line reading HOME or PROGRAMS elsewhere (a string register) is not taken for the section', () {
    const register = 'R00\nString\nHOME\n18\nPROGRAMS';
    final carried = menus(before: register, user: {'HOME': ['1 A']});
    final own = menus(user: {'HOME': ['5 Z']});
    expect(replaceSection(carried, own, 'HOME'), menus(before: register, user: {'HOME': ['5 Z']}));
    expect(sectionItems(carried, 'HOME')!.first, '1 A');
    final programs = '$register\n${section([1, 253, 1, 65, 0x85, 0xb2, 0xff, 0xff])}';
    expect(fixProgramPlace(programs), programs);
  });

  test('defaultMyMenu: HOME first row and nothing else', () {
    String st(List<String> my) => menus(my: my, user: {'HOME': ['1', '2', '3', '4', '5', '6', '7', '8']});
    expect(defaultMyMenu(st(['1', '2', '3', '4', '5', '6'])), isTrue);
    expect(defaultMyMenu(st(['3 in', '2', '3', '4', '5', '6'])), isFalse);
    expect(defaultMyMenu(st(['1', '2', '3', '4', '5', '6', '7'])), isFalse);
  });

  test('a readable program between two unreadable ones is kept', () {
    final (out, dropped) = dropUnreadablePrograms(section([...x, ...a, ...x, ...b, ...end]), param);
    expect(dropped, ['X', 'X']);
    expect(out, section([...a, ...b, ...end]));
  });

  test('.END. follows the programs kept, the step moves with its program', () {
    final (out, _) = dropUnreadablePrograms(section([...a, ...x, ...end]), param);
    expect(out, section([...a, ...end]));
  });

  test('a crafted memory full of ENDs is read quickly', () {
    const blocks = 60000;
    final prog = [5, for (var i = 0; i < blocks * 2 - 3; i++) ...[0x85, 0xb2]];
    final w = Stopwatch()..start();
    final (_, dropped) = dropUnreadablePrograms(section([...prog.take(blocks * 4 - 4), ...end], blocks: blocks), param);
    expect(dropped, isNotEmpty);
    expect(w.elapsed, lessThan(const Duration(seconds: 5)));
  });
}
