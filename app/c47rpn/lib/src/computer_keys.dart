// SPDX-License-Identifier: GPL-3.0-only
// The computer keyboard: the family's shortcut table (Common's shortcuts), applied to the C47's
// keys by their legends. The C47 has one shift key, f/g: once for f, twice for g; the R47 has two.
import 'package:shortcuts/shortcuts.dart';
import 'package:skin_renderer/skin_renderer.dart' show KeyLegend;

/// The keys the shortcuts are built around, found by their legends: the C47 has one shift key,
/// f/g (key 27), the R47 an f and a g key (10 and 11), and their arrows differ too (the
/// R47's shortcuts once pressed ↓ as their f shift).
typedef KeyRoles = ({String f, List<String> g, String up, String down});

KeyRoles keyRoles(Map<String, KeyLegend> legends) {
  String? find(String primary) => legends.entries.where((e) => e.value.primary.trim() == primary).firstOrNull?.key;
  final fg = find('f/g');
  return (
    f: fg ?? find('f') ?? '27',
    g: fg != null ? [fg, fg] : [find('g') ?? '27'],
    up: find('↑') ?? '17',
    down: find('↓') ?? '22',
  );
}

/// The shortcuts for [legends] (the normal keyboard's, id → legends).
ShortcutMap computerKeys(Map<String, KeyLegend> legends) {
  final r = keyRoles(legends);
  final shifts = {r.f, ...r.g};
  final keys = [
    for (final e in legends.entries)
      if (!shifts.contains(e.key)) (id: e.key, primary: e.value.primary, f: e.value.f, g: '', h: ''),
  ];
  String fn(String legend) => canonicalFunction(legend) ?? legend.trim();
  final taken = {for (final k in keys) ...[fn(k.primary), fn(k.f)]};
  return ShortcutMap.fromLegends(
    keys,
    fKey: r.f,
    overrides: {
      // g legends: the g shift (f/g twice on the C47), then the key; never in place of a face or
      // f function.
      for (final e in legends.entries)
        if (e.value.g.trim().isNotEmpty && !taken.contains(fn(e.value.g))) fn(e.value.g): [...r.g, e.key],
      'g': r.g,
      'BST': [r.up],
      'SST': [r.down],
    },
  );
}
