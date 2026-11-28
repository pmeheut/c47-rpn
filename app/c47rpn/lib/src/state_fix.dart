// SPDX-License-Identifier: GPL-3.0-only
// Mends state files written by older engines before this one reads them.
import 'dart:typed_data';

import 'glyph_text.dart';

/// The engine's memory in 4-byte blocks (RAM_SIZE_IN_BLOCKS of the builds we ship, defines.h).
const engineRamBlocks = 65534;

/// The line of [lines]' PROGRAMS section header, or null. The engine writes it right after the
/// USER_MENUS records; a line reading PROGRAMS earlier (a string register) is not it.
int? _programsLine(List<String> lines) => _userMenusEnd(lines) ?? _firstProgramsHeader(lines);

/// The line just past the USER_MENUS records when they are followed by PROGRAMS.
int? _userMenusEnd(List<String> lines) {
  for (var i = 0; i < lines.length; i++) {
    if (lines[i] != 'USER_MENUS') continue;
    final end = _userMenus(lines, i)?.$2;
    if (end != null && end < lines.length && lines[end] == 'PROGRAMS') return end;
  }
  return null;
}

/// The USER_MENUS records at line [at]: each menu's (name line, end) and the end of them all.
(List<(int, int)>, int)? _userMenus(List<String> lines, int at) {
  final n = at + 1 < lines.length ? int.tryParse(lines[at + 1].trim()) : null;
  if (n == null || n < 0) return null;
  final menus = <(int, int)>[];
  var i = at + 2;
  for (var k = 0; k < n; k++) {
    if (i + 1 >= lines.length || lines[i + 1].trim() != '18' || i + 20 > lines.length) return null;
    menus.add((i, i + 20));
    i += 20;
  }
  return (menus, i);
}

int? _firstProgramsHeader(List<String> lines) {
  for (var i = 0; i + 6 < lines.length; i++) {
    if (lines[i] == 'PROGRAMS' && [for (var k = 1; k <= 6; k++) int.tryParse(lines[i + k].trim())].every((v) => v != null)) {
      return i;
    }
  }
  return null;
}

/// [text] (a state file) with its program pointers moved to where this engine puts the programs.
///
/// The PROGRAMS section stores the current step and the first free program byte as positions in the
/// whole memory, and programs sit at its end. A file from an engine with another memory size
/// points elsewhere, and the engine only corrects the one older size it knows (16384 blocks): a
/// 2023 file (16144 blocks) loaded its programs but none of their labels, so every menu entry said
/// "No such label". The section itself tells where its end was: first free byte + free bytes =
/// end of memory - 2. Files that already fit come back unchanged.
String fixProgramPlace(String text, {int ramBlocks = engineRamBlocks}) {
  final lines = text.split('\n');
  final at = _programsLine(lines);
  if (at == null || at + 6 >= lines.length) return text;
  final v = [for (var i = 1; i <= 6; i++) int.tryParse(lines[at + i].trim())];
  if (v.contains(null)) return text;
  final [blocks!, stepBlock!, _, freeBlock!, freeOffset!, freeBytes!] = v;
  if (blocks == 0) return text;
  final shift = (ramBlocks * 4 - 2) - (freeBlock * 4 + freeOffset + freeBytes);
  if (shift == 0 || shift % 4 != 0) return text;
  final s = shift ~/ 4;
  if (stepBlock + s < ramBlocks - blocks || freeBlock + s >= ramBlocks) return text;   // not a plain move
  lines[at + 2] = '${stepBlock + s}';
  lines[at + 4] = '${freeBlock + s}';
  return lines.join('\n');
}

/// [text] (a state file, already through [fixProgramPlace]) without the programs this engine can
/// no longer read, and the names of the programs left out.
///
/// The engine reads program memory step by step and drops everything from the first step it
/// cannot read (scanLabelsAndPrograms). An operation code the C47 team has since given to another
/// function reads wrong: a 2023 program used one, and the nine programs stored after it were lost.
/// Each unreadable program is cut from its start to the first END after which the next program
/// reads; the programs kept move down, .END. follows them and the rest counts as free program
/// memory, so the file stays consistent. [itemParam] is the engine's [Engine.itemParam]. The
/// reading follows findNextStep() in programming/nextStep.c; memory is read once, so a crafted
/// file costs no more than a real one.
(String, List<String>) dropUnreadablePrograms(String text, int Function(int op) itemParam,
    {int ramBlocks = engineRamBlocks}) {
  final lines = text.split('\n');
  final at = _programsLine(lines);
  if (at == null || at + 6 >= lines.length) return (text, const []);
  final head = [for (var i = 1; i <= 6; i++) int.tryParse(lines[at + i].trim())];
  if (head.contains(null)) return (text, const []);
  final [blocks!, stepBlock!, stepOffset!, freeBlock!, freeOffset!, _] = head;
  if (blocks <= 0 || blocks > ramBlocks || at + 6 + blocks >= lines.length) return (text, const []);
  final begin = ramBlocks - blocks;
  final mem = Uint8List(blocks * 4);
  final words = ByteData.sublistView(mem);
  for (var i = 0; i < blocks; i++) {
    final v = int.tryParse(lines[at + 7 + i].trim());
    if (v == null) return (text, const []);
    words.setUint32(i * 4, v & 0xffffffff, Endian.little);
  }
  final step = (stepBlock - begin) * 4 + stepOffset;
  final free = (freeBlock - begin) * 4 + freeOffset;   // where .END. is
  if (free < 0 || free + 2 > mem.length || step < 0) return (text, const []);

  final read = _Reader(mem, free, itemParam);
  final kept = <(int, int)>[];   // [from, to) of the programs kept
  final dropped = <String>[];
  var s = 0;
  while (s < free && !read.endsHere(s)) {
    if (read.through(s)) {
      final e = read.programEnd(s);
      kept.add((s, e));
      s = e;
      continue;
    }
    dropped.add(read.labelOf(s));
    var e = free;
    for (var c = s + 1; c + 1 < free; c++) {
      if (mem[c] == (0x80 | (_itmEnd >> 8)) && mem[c + 1] == (_itmEnd & 0xff) && read.through(c + 2)) {
        e = c + 2;
        break;
      }
    }
    s = e;
  }
  if (dropped.isEmpty) return (text, const []);

  final out = Uint8List(mem.length);
  var n = 0, newStep = -1;
  for (final (a, b) in kept) {
    if (newStep < 0 && step < a) newStep = n;   // it was in a program left out: where that was
    if (step >= a && step < b) newStep = n + step - a;
    out.setRange(n, n + b - a, mem, a);
    n += b - a;
  }
  final newFree = n;
  if (newStep < 0) newStep = newFree;
  out[n++] = 0xff;   // .END.
  out[n++] = 0xff;
  final o = ByteData.sublistView(out);
  lines[at + 2] = '${begin + newStep ~/ 4}';
  lines[at + 3] = '${newStep % 4}';
  lines[at + 4] = '${begin + newFree ~/ 4}';
  lines[at + 5] = '${newFree % 4}';
  lines[at + 6] = '${mem.length - 2 - newFree}';   // first free byte + free bytes = end - 2, as before
  for (var i = 0; i < blocks; i++) {
    lines[at + 7 + i] = '${o.getUint32(i * 4, Endian.little)}';
  }
  return (lines.join('\n'), dropped);
}

/// Program memory read step by step, each position at most once.
class _Reader {
  _Reader(this.m, this.free, this.itemParam) : _through = Int8List(free + 1);
  final Uint8List m;
  final int free;
  final int Function(int) itemParam;
  final Int8List _through;   // 0 not known, 1 yes, -1 no

  /// Whether .END. (two 0xff bytes) is at [p]. The engine stops reading there, even before the
  /// first free byte the file gives (older files have that past it).
  bool endsHere(int p) => p == free || (p + 1 < free && m[p] == 0xff && m[p + 1] == 0xff);

  /// Whether the steps from [p] read up to and including an END, or up to .END.
  bool through(int p) {
    final path = <int>[];
    var q = p;
    bool result;
    for (;;) {
      if (endsHere(q)) {
        result = true;
        break;
      }
      if (q > free) {
        result = false;
        break;
      }
      if (_through[q] != 0) {
        result = _through[q] > 0;
        break;
      }
      final (op, next) = _nextStep(m, q, free, itemParam);
      if (next == null || next <= q) {
        _through[q] = -1;
        result = false;
        break;
      }
      path.add(q);
      if (op == _itmEnd) {
        result = true;
        break;
      }
      q = next;
    }
    for (final x in path) {
      _through[x] = result ? 1 : -1;
    }
    return result;
  }

  /// Just past the END of the readable program starting at [p] (or .END.'s place).
  int programEnd(int p) {
    var q = p;
    while (q < free && !endsHere(q)) {
      final (op, next) = _nextStep(m, q, free, itemParam);
      if (next == null) return free;
      if (op == _itmEnd) return next;
      q = next;
    }
    return q;
  }

  /// The first label name of the program at [p] that reads, '' if none before it stops reading.
  String labelOf(int p) {
    var q = p;
    while (q + 1 < free) {
      final (op, next) = _nextStep(m, q, free, itemParam);
      if (next == null || next <= q) break;
      if (op == _itmLbl && m[q + 1] == 253) return _labelName(m, q + 2);
      if (op == _itmEnd) break;
      q = next;
    }
    return '';
  }
}

const _itmLbl = 1, _itmEnd = 1458, _itmKey = 1497, _itm42Key = 2794;

String _labelName(Uint8List m, int at) {
  final n = m[at];
  final out = StringBuffer();
  for (var i = at + 1; i < at + 1 + n && i < m.length; i++) {
    if (m[i] & 0x80 != 0 && i + 1 < at + 1 + n) {
      out.write(glyphText((m[i] << 8) | m[i + 1]));
      i++;
    } else {
      out.write(glyphText(m[i]));
    }
  }
  return out.toString();
}

/// The operation at [s] and the start of the next step (null: not readable), as findNextStep().
(int, int?) _nextStep(Uint8List m, int s, int limit, int Function(int) itemParam) {
  final (op, after) = _oneOp(m, s, limit, itemParam);
  if ((op == _itmKey || op == _itm42Key) && after != null) return (op, _oneOp(m, after, limit, itemParam).$2);
  return (op, after);
}

(int, int?) _oneOp(Uint8List m, int s, int limit, int Function(int) itemParam) {
  if (s >= limit) return (-1, null);
  var op = m[s++];
  if (op & 0x80 != 0) {
    if (s >= limit) return (op, null);
    op = ((op & 0x7f) << 8) | m[s++];
  }
  final p = itemParam(op);
  if (p < 0) return (op, null);
  final kind = p & 0xff;
  int? next;
  switch (kind) {
    case 0 || 15:   // PTP_NONE, PTP_DISABLED
      next = s;
    case 13 || 14:  // PTP_LITERAL, PTP_REM
      next = _literal(m, s, limit);
    case 8:         // PTP_KEYG_KEYX: a number
      next = _param(m, s, limit, 5, p);
    default:
      next = _param(m, s, limit, kind, p);
  }
  return (op, next != null && next <= limit ? next : null);
}

int? _literal(Uint8List m, int s, int limit) {
  if (s >= limit) return null;
  final t = m[s++];
  if (s >= limit) return null;
  switch (t) {
    case 1: return s + 9;                     // BINARY_SHORT_INTEGER
    case 3: return s + 16;                    // BINARY_REAL34
    case 4: return s + 32;                    // BINARY_COMPLEX34
    case 7: return s + 1 >= limit ? null : s + m[s + 1] + 2;   // STRING_SHORT_INTEGER: base, then text
    case 8 || 9 || 10 || 11 || 12 || 18 || 19 || 20 || 21 || 22 || 253: return s + m[s] + 1;
    default: return null;
  }
}

/// paramTailBytes() in nextStep.c, for the parameter kinds 1..12 (PARAM_*).
int? _param(Uint8List m, int s, int limit, int kind, int item) {
  if (s >= limit) return null;
  final p = m[s++];
  const prefixed = -2;
  int? tail;
  switch (kind) {
    case 1:  // DECLARE_LABEL
      tail = p <= 123 ? 0 : (p == 253 || p == 249) ? prefixed : null;
    case 2:  // LABEL
      tail = p <= 123 ? 0 : (p == 253 || p == 255 || p == 249) ? prefixed : p == 254 ? 1 : null;
    case 3:  // REGISTER
      tail = p <= 224 ? 0 : (p == 253 || p == 255) ? prefixed : p == 254 ? 1 : null;
    case 7:  // COMPARE
      tail = (p <= 224 || p == 251 || p == 252) ? 0 : (p == 253 || p == 255) ? prefixed : p == 254 ? 1 : null;
    case 4:  // FLAG
      tail = (p <= 143 || (211 <= p && p <= 224)) ? 0 : (p == 254 || p == 250) ? 1 : p == 255 ? prefixed : null;
    case 5:  // NUMBER_8
      tail = p <= 249 ? 0 : p == 254 ? 1 : p == 255 ? prefixed : null;
    case 10: // NUMBER_8_16
      tail = p <= 249 ? 0 : (p == 250 || p == 254) ? 1 : p == 255 ? prefixed : null;
    case 6:  // NUMBER_16
      tail = item & 0x100 != 0 ? 1 : p == 255 ? prefixed : 1;
    case 9 || 11:  // SKIP_BACK, SHUFFLE
      tail = 0;
    case 12: // MENU
      tail = (p == 253 || p == 255) ? prefixed : p == 254 ? 1 : null;
  }
  if (tail == null) return null;
  if (tail == prefixed) return s >= limit ? null : s + m[s] + 1;
  return s + tail;
}

/// Where [name]'s 18 items are in [lines]: (its name line, the line after its last item). MYMENU
/// and MYALPHA are sections of their own, in that order before USER_MENUS; any other name is a
/// menu among the USER_MENUS records (HOME is one). A line that merely reads like the name
/// elsewhere (a string register) is not taken for it.
(int, int)? _menuSection(List<String> lines, String name) {
  if (name == 'MYMENU' || name == 'MYALPHA') {
    final after = name == 'MYMENU' ? 'MYALPHA' : 'USER_MENUS';
    for (var i = 0; i + 20 < lines.length; i++) {
      if (lines[i] == name && lines[i + 1].trim() == '18' && lines[i + 20] == after) return (i, i + 20);
    }
    return null;
  }
  for (var i = 0; i < lines.length; i++) {
    if (lines[i] != 'USER_MENUS') continue;
    final menus = _userMenus(lines, i);
    if (menus == null) continue;
    for (final (from, to) in menus.$1) {
      if (lines[from] == name) return (from, to);
    }
    return null;
  }
  return null;
}

/// [text] with its [name] menu (MYMENU, or a user menu such as HOME) replaced by the one in
/// [from]. Unchanged when either lacks it. Used when C47 and R47 share one memory: each keeps the
/// HOME menu made for its own keys.
String replaceSection(String text, String from, String name) {
  final a = text.split('\n'), b = from.split('\n');
  final (ra, rb) = (_menuSection(a, name), _menuSection(b, name));
  if (ra == null || rb == null) return text;
  return [...a.sublist(0, ra.$1), ...b.sublist(rb.$1, rb.$2), ...a.sublist(ra.$2)].join('\n');
}

/// The items of [text]'s [name] menu (as [replaceSection]), or null when it has none.
List<String>? sectionItems(String text, String name) {
  final l = text.split('\n');
  final r = _menuSection(l, name);
  return r == null ? null : l.sublist(r.$1 + 2, r.$2);
}

/// Whether [text]'s MyMenu is still the model's default: its HOME menu's first row and nothing
/// else (C47 and R47 each start that way, with the row made for their own keys).
bool defaultMyMenu(String text) {
  final my = sectionItems(text, 'MYMENU'), home = sectionItems(text, 'HOME');
  if (my == null || home == null || my.length != home.length || my.length < 6) return false;
  for (var i = 0; i < my.length; i++) {
    if (my[i].trim() != (i < 6 ? home[i] : '0').trim()) return false;
  }
  return true;
}
