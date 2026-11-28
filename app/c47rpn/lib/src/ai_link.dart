// SPDX-License-Identifier: GPL-3.0-only
// The AI link (as in the family's other apps): an MCP server on this computer
// through which an AI reads and drives the calculator. The engine side is native/bridge/ai.c
// (c47rpn_ai); this file turns its replies into the family's tools.
import 'dart:convert';

import 'package:assistant/assistant.dart' show AssistantDevice;
import 'package:mcp_server/contract.dart' show familyDebugActions;
import 'package:mcp_server/family_tools.dart';
import 'package:mcp_server/mcp_server.dart';
import 'package:skin_renderer/skin_renderer.dart' show KeyLegend;

import 'engine.dart';
import 'glyph_table.dart';
import 'glyph_text.dart';
import 'screen_model.dart';

/// C47 RPN's own port; Voyager has 47615, Pioneer 47616, Classic 47617.
const aiPort = 47618;

/// The line that connects Claude Code to the AI link at [url].
String claudeAddCommand(String url) => 'claude mcp add --transport http c47-rpn $url';

/// What the AI link needs from the calculator screen.
abstract interface class AiHost implements SkinTarget {
  Engine get engine;

  /// Shows [m] (MENU › Calculator does the same).
  void selectModel(CalcModel m);

  /// The keys' legends on the normal keyboard, '0'..'36'.
  Map<String, KeyLegend> get keyLegends;

  /// The screen as it is now (read again if the engine drew since).
  ScreenModel? readScreen();

  /// The MENU settings the AI may change.
  Map<String, McpSetting> get aiSettings;

  /// The functions computer-keyboard keys can be given (change_skin shortcuts).
  Iterable<String> keyboardFunctions();

  AssistantDevice get device;

  /// Settings that do nothing on this device, hidden from the assistant.
  Set<String> get settingsNotHere;
}

McpServer c47McpServer(AiHost h, {String version = '1.0'}) =>
    McpServer(name: 'c47-rpn', version: version, instructions: _instructions, tools: c47Tools(h));

const _instructions = '''
C47 RPN runs the C47 and R47 calculators' own software (the SwissMicros-based community
firmware): one is shown at a time, select_calculator switches (c47, r47). They are RPN
calculators with a stack X, Y, Z, T (8 levels A–D more when set), complex numbers, matrices,
programs with named labels and about 1,500 functions, most of them in menus.

Read with get_state (stack with every digit, display, menu labels, mode), get_program,
get_registers and get_variables. Act with press_keys (the user sees each key), load_program,
debug, and get_settings / change_setting for the app's MENU settings.

Keys are named by their legends: "7", "ENTER", "+", "-", "×", "÷", "STO", "RCL", "SIN",
"x⇄y", "R↓", "CHS", "EEX", "←", "↑", "↓", "EXIT", "R/S", "XEQ". A shifted function is written
with its shift: "f yˣ", "g π" (or its name alone, "π"). The C47 has one shift key, f/g:
"f/g" once is f, twice is g; the R47 has separate "f" and "g" keys. A number such as "3.14"
or "-2e5" is keyed as a number; "#12" presses key 12 (keys are numbered 0 to 36, row by row);
"F1" to "F6" press the menu keys under the screen, whose labels get_state gives in "menu".
"P/R" enters and leaves program entry (PRGM). Registers take two digits: "STO 05".
Read get_state's "calculator" before keying: the keys of the C47 and the R47 differ.

Programs: the calculator holds several, each from its label to END. get_program lists the
current one (or [program] n), with its steps written as the calculator lists them. load_program
replaces the current program (or adds one, add true) with listing text, one step a line:
"LBL 'AREA'", "x²", "π", "×", "STO 05", "RCL →X" (indirect), "x=? 0.", "GTO 01", "VIEW 'abc'",
"'Hello'" (a text), numbers ("1.5", "-2.5e-3"); "; " starts a comment and line numbers are
skipped. Use the calculator's own characters (x², √x, yˣ, π, ×, ÷, →, ≠, ≤); find_command
gives a function's exact name. A listing with a wrong line is refused whole, saying which.
''';

// ------------------------------------------------------------------ text

/// The engine's characters back from readable text. One readable character can stand for several
/// engine ones (π, subscript π, superscript π), so the choice is the one the function names use,
/// learnt from the engine's list of names; then [glyphTable] the other way; the longest first.
List<(String, String)> _toEngineTable(Engine e) => _tables.putIfAbsent(e.model, () {
      final counts = <String, Map<int, int>>{};
      void count(String readable, int rune) {
        final c = counts.putIfAbsent(readable, () => {});
        c[rune] = (c[rune] ?? 0) + 1;
      }

      final names = (jsonDecode(e.ai('names'))['names'] as List).cast<List<Object?>>();
      for (final n in names) {
        for (final r in '${n[1]}'.runes) {
          if (r >= 0x80) count(glyphText(r | 0x8000), r);
        }
      }
      final out = <String, String>{};
      counts.forEach((text, c) {
        final best = c.entries.reduce((a, b) => b.value > a.value ? b : a).key;
        if (text.isNotEmpty) out[text] = String.fromCharCode(best);
      });
      for (final g in glyphTable.entries) {
        final v = g.value;
        if (v.isEmpty || v.runes.every((r) => r < 0x80)) continue;
        out.putIfAbsent(v, () => String.fromCharCode(g.key & 0x7fff));
      }
      return [for (final x in out.entries) (x.key, x.value)]..sort((a, b) => b.$1.length.compareTo(a.$1.length));
    });

final _tables = <CalcModel, List<(String, String)>>{};

/// Readable text as the engine's characters (what c47rpn_ai reads).
String toEngineText(Engine e, String s) {
  final table = _toEngineTable(e);
  final out = StringBuffer();
  var i = 0;
  outer:
  while (i < s.length) {
    if (s.codeUnitAt(i) >= 0x80) {
      for (final (text, code) in table) {
        if (s.startsWith(text, i)) {
          out.write(code);
          i += text.length;
          continue outer;
        }
      }
    }
    out.writeCharCode(s.codeUnitAt(i));
    i++;
  }
  return out.toString();
}

/// ASCII spellings of a whole step, for a listing written without the calculator's characters.
const _asciiSteps = {
  'X^2': 'x²',
  'SQ': 'x²',
  'SQRT': '√x',
  'SQRTX': '√x',
  'PI': 'π',
  '*': '×',
  '/': '÷',
  'X<>Y': 'x⇄y',
  'SWAP': 'x⇄y',
  'Y^X': 'yˣ',
  'E^X': 'eˣ',
  '10^X': '10ˣ',
  'RDN': 'R↓',
  'RUP': 'R↑',
  'ENTER^': 'ENTER',
  'ENTER↑': 'ENTER',
};

/// One engine request, its reply as JSON in readable text.
Map<String, Object?> _ask(Engine e, String request) =>
    jsonDecode(engineToText(e.ai(request))) as Map<String, Object?>;

/// [_ask], or the engine's refusal as the tool's error.
Map<String, Object?> _askOrRefuse(Engine e, String request) {
  final r = _ask(e, request);
  if (r['error'] case final String why when !r.containsKey('mode')) {
    final refused = r['refused'];
    throw McpToolError([
      '${why[0].toUpperCase()}${why.substring(1)}.',
      if (refused is List)
        for (final x in refused.whereType<Map<Object?, Object?>>())
          'Line ${x['line']}${x['text'] != null ? ' "${x['text']}"' : ''}: ${x['why']}.',
      if (refused is List) 'Nothing was loaded.',
    ].join(' '));
  }
  return r;
}

// -------------------------------------------------------------- key names

/// A key name without case, spaces and typography, so "x<>y", "x⇄y" and "X ⇄ Y" are one name.
String normalizeKeyName(String s) {
  var t = s.trim().toUpperCase();
  const subst = {
    'ENTER↑': 'ENTER',
    '⇄': '<>',
    '↔': '<>',
    '→': '>',
    '->': '>',
    'ˣ': '^X',
    '²': '^2',
    '√': 'SQRT',
    '×': '*',
    '÷': '/',
    '−': '-',
    ' ': '',
    '\t': '',
  };
  subst.forEach((a, b) => t = t.replaceAll(a, b));
  return t;
}

/// A model's key names (from the engine's legends): name → the keys to press.
class KeyNames {
  KeyNames(Map<String, KeyLegend> legends) {
    String? find(String primary) =>
        legends.entries.where((e) => e.value.primary.trim() == primary).firstOrNull?.key;
    final fg = find('f/g');
    final fId = fg ?? find('f'), gId = fg ?? find('g');
    final f = fId == null ? null : [int.parse(fId)];
    final g = gId == null ? null : (fg != null ? [int.parse(fg), int.parse(fg)] : [int.parse(gId)]);
    _shifts = {'F': ?f, 'G': ?g};
    for (final e in legends.entries) {
      final p = e.value.primary.trim();
      if (p.isNotEmpty) _byName.putIfAbsent(normalizeKeyName(p), () => [int.parse(e.key)]);
      codes.add(int.parse(e.key));
    }
    void shifted(String tag, List<int>? shift, String Function(KeyLegend) legend) {
      if (shift == null) return;
      for (final e in legends.entries) {
        final l = legend(e.value).trim();
        if (l.isEmpty) continue;
        final keys = [...shift, int.parse(e.key)];
        final n = normalizeKeyName(l);
        _byName['$tag$n'] = keys;
        _byName.putIfAbsent(n, () => keys);
        labels.add('${tag.toLowerCase()} $l');
      }
    }

    labels.addAll([for (final l in legends.values) if (l.primary.trim().isNotEmpty) l.primary.trim()]);
    shifted('F', f, (l) => l.f);
    shifted('G', g, (l) => l.g);
    // The shift keys themselves, and the family's names for program entry.
    if (fg != null) _byName['F/G'] = f!;
    if (f != null) _byName['F'] = f;
    if (g != null) _byName['G'] = g;
    final prgm = _byName['PRGM'];
    if (prgm != null) _byName['P/R'] = prgm;
    for (final e in const {'XY': 'X<>Y', 'SWAP': 'X<>Y', 'RDN': 'R↓', 'BACKSPACE': '←', 'UP': '↑', 'DOWN': '↓'}.entries) {
      final t = _byName[normalizeKeyName(e.value)];
      if (t != null) _byName.putIfAbsent(e.key, () => t);
    }
  }

  final _byName = <String, List<int>>{};
  late final Map<String, List<int>> _shifts;
  final codes = <int>{};

  /// The keys as printed, shifted ones with their shift, for an error.
  final labels = <String>[];

  /// The keys of one entry: a number, "#n", "F1".."F6", a key or function name, or several words
  /// of these ("STO 05", "f yˣ"); null when some word is not a key.
  List<int>? keysFor(String entry) {
    final text = entry.trim();
    if (text.isEmpty) return null;
    if (RegExp(r'^#(\d+)$').firstMatch(text) case final m?) {
      final code = int.parse(m[1]!);
      return codes.contains(code) ? [code] : null;
    }
    if (RegExp(r'^F([1-6])$').firstMatch(text) case final m?) return [100 + int.parse(m[1]!)];
    final whole = _byName[normalizeKeyName(text)] ?? _numberKeys(text);
    if (whole != null) return whole;
    final words = text.split(RegExp(r'\s+'));
    if (words.length < 2) return null;
    final out = <int>[];
    for (var i = 0; i < words.length; i++) {
      final w = normalizeKeyName(words[i]);
      if (i + 1 < words.length && _shifts.containsKey(w)) {
        final next = normalizeKeyName(words[i + 1]);
        final joined = _byName[w + next];
        if (joined != null) {
          out.addAll(joined);
          i++;
          continue;
        }
        // "g π" where π is not a g function: refused, not pressed as g then π.
        if (!_shifts.containsKey(next) && _byName.containsKey(next)) return null;
      }
      final k = _numberKeys(words[i]) ??
          (RegExp(r'^#\d+$|^F[1-6]$').hasMatch(words[i]) ? keysFor(words[i]) : null) ??
          _byName[w];
      if (k == null) return null;
      out.addAll(k);
    }
    return out;
  }

  /// A number as the keys that type it: digits, ".", EEX, CHS.
  List<int>? _numberKeys(String t) {
    final m = RegExp(r'^([+-]?)(\d+\.?\d*|\.\d+)(?:[eE]([+-]?)(\d+))?$').firstMatch(t);
    if (m == null) return null;
    int? key(String name) => _byName[name]?.length == 1 ? _byName[name]!.single : null;
    final out = <int>[];
    for (final ch in m[2]!.split('')) {
      final k = key(ch);
      if (k == null) return null;
      out.add(k);
    }
    final chs = key('CHS');
    if (m[1] == '-') {
      if (chs == null) return null;
      out.add(chs);
    }
    if (m[4] != null) {
      final eex = key('EEX');
      if (eex == null) return null;
      out.add(eex);
      for (final ch in m[4]!.split('')) {
        out.add(key(ch)!);
      }
      if (m[3] == '-') {
        if (chs == null) return null;
        out.add(chs);
      }
    }
    return out;
  }
}

// ------------------------------------------------------------- the state

/// get_state: the engine's state, with what the screen shows.
Map<String, Object?> stateOf(AiHost h) {
  // A running program holds the engine until it draws: only what the app itself knows then.
  final s = h.engine.running ? const <String, Object?>{'mode': 'running'} : _ask(h.engine, 'state');
  final screen = h.readScreen();
  return {
    'calculator': h.engine.model.id,
    'model': h.engine.model.label,
    'display': [
      if (screen != null)
        for (final l in screen.lines)
          if (l.text.trim().isNotEmpty) l.text,
    ],
    'status': screen == null ? '' : screen.status.map((r) => r.text).join(' '),
    'menu': [
      if (screen != null && screen.menu.isNotEmpty)
        for (final l in screen.menu[0]) l.text,
    ],
    'keyboard': h.engine.keyboardMode.name,
    ...s,
  };
}

// ------------------------------------------------------------- the tools

/// The AI link's tools bound to [h]. [author] marks the skin changes they make.
List<McpTool> c47Tools(AiHost h, {String author = 'AI link'}) {
  final debug = _Debugger(h);
  return [
    McpTool(
      name: 'get_state',
      description: 'What the calculator shows: the calculator (c47 or r47), the display lines, the '
          'menu labels over F1–F6, the mode (run, program, running), the stack X Y Z T (and A B C D '
          'when the stack has 8 levels) and LASTX with every stored digit, their types, the display '
          'format, angle mode, annunciators, any error, and the current program and line.',
      readOnly: true,
      handler: (_) => stateOf(h),
    ),
    McpTool(
      name: 'select_calculator',
      description: 'Shows the other calculator: c47 or r47. With MENU › Calculator\'s "One '
          'calculator" on (the default) the stack, registers and programs come along.',
      properties: {
        'calculator': {
          'type': 'string',
          'enum': [for (final m in CalcModel.values) m.id],
        },
      },
      required: ['calculator'],
      handler: (a) {
        final id = '${a['calculator']}'.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
        final m = CalcModel.values.where((m) => m.id == id).firstOrNull;
        if (m == null) {
          throw McpToolError('No calculator ${a['calculator']} (one of c47, r47)');
        }
        h.selectModel(m);
        return stateOf(h);
      },
    ),
    McpTool(
      name: 'press_keys',
      description: 'Presses keys in order, as the user would; in program entry they record steps. '
          'Each entry is a key or a shifted function as written on the keys ("ENTER", "7", "STO 05", '
          '"f yˣ", "g π", "R/S"), a number ("12.5", "-3e4"), "F1".."F6" (the menu keys), "#n" (key n, '
          '0 to 36) or "P/R" (program entry on/off). A program started by a key runs until it stops '
          '(up to [timeout] seconds). Returns the state after the last key. Nothing is pressed if '
          'one entry is not a key of this calculator.',
      properties: {
        'keys': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'timeout': {'type': 'number', 'description': 'seconds, default 30'},
      },
      required: ['keys'],
      handler: (a) async {
        final list = a['keys'];
        if (list is! List) throw const McpToolError('keys must be a list');
        final names = KeyNames(h.keyLegends);
        final entries = <List<int>>[];
        final bad = <String>[];
        for (final k in list) {
          if (normalizeKeyName('$k') == 'ON') {
            entries.add(const []); // always on
            continue;
          }
          final keys = names.keysFor('$k');
          if (keys == null) {
            bad.add('$k');
          } else {
            entries.add(keys);
          }
        }
        if (bad.isNotEmpty) {
          throw McpToolError('Not a key of the ${h.engine.model.label}: ${bad.join(', ')}. Nothing was '
              'pressed. Its keys: ${names.labels.join(', ')}; F1–F6 are the menu keys.');
        }
        final timeout = toolSeconds(a['timeout'], 30);
        for (final e in entries) {
          for (final k in e) {
            h.engine.keyDown(k);
            h.engine.keyUp(k);
          }
          if (!await _settle(h, timeout)) {
            return {...stateOf(h), 'note': 'The program is still running after ${timeout}s.'};
          }
        }
        return stateOf(h);
      },
    ),
    McpTool(
      name: 'get_program',
      description: 'A program: the current one, or [program] n (1 to the number of programs). Its '
          'lines (line number, the bytes stored, the step as the calculator lists it), the current '
          'line (the next to run), the breakpoints, and the listing in the text load_program reads. '
          'Also the number of programs and each one\'s first line (its label).',
      readOnly: true,
      properties: {
        'program': {'type': 'integer'},
      },
      handler: (a) => debug.programOf(a['program'] is num ? (a['program']! as num).toInt() : null),
    ),
    McpTool(
      name: 'load_program',
      description: 'Replaces the current program with listing text (add true: adds it as a new '
          'program), one step a line: "LBL \'AREA\'", "x²", "STO 05", "GTO 01", "\'text\'", numbers; '
          '"; " starts a comment, line numbers are skipped, END is added if missing. Refused whole '
          'if a line is wrong, saying which. Returns the new program and the listing it replaced, '
          'so it can be put back.',
      properties: {
        'listing': {'type': 'string'},
        'add': {'type': 'boolean'},
      },
      required: ['listing'],
      handler: (a) => debug.load('${a['listing'] ?? ''}', add: a['add'] == true),
    ),
    McpTool(
      name: 'debug',
      description: 'The debugger, on the current program. action: "step" runs the current line '
          '(SST), "back" moves back one line (BST), "goto" moves to [line], "run" runs from the '
          'current line until the program stops or reaches a breakpoint (up to [timeout] seconds), '
          '"stop" stops it, "breakpoint" sets ([on] true, the default) or clears ([on] false) a '
          'breakpoint before [line], "clear_breakpoints" clears them all. Returns the state, the '
          'current line (the next to run) and its step, whether it is at a breakpoint, and the '
          'breakpoints.',
      properties: {
        'action': {'type': 'string', 'enum': familyDebugActions},
        'line': {'type': 'integer'},
        'on': {'type': 'boolean'},
        'timeout': {'type': 'number'},
      },
      required: ['action'],
      handler: debug.act,
    ),
    McpTool(
      name: 'get_registers',
      description: 'The registers that are not zero (R00–R99 and the locals R.00…) with every '
          'digit, the I, J and K registers, and the flags set.',
      readOnly: true,
      handler: (_) => _ask(h.engine, 'registers'),
    ),
    McpTool(
      name: 'get_variables',
      description: 'The named variables (made with STO \'name\'), with their values.',
      readOnly: true,
      handler: (_) => _ask(h.engine, 'variables'),
    ),
    McpTool(
      name: 'find_command',
      description: 'The calculator\'s functions whose name holds [text] (any case, spaces '
          'ignored): their exact names, as a program step writes them, and whether they take a '
          'parameter (a register, label, flag or number).',
      readOnly: true,
      properties: {
        'text': {'type': 'string'},
      },
      required: ['text'],
      handler: (a) => debug.find('${a['text'] ?? ''}'),
    ),
    ...skinTools(h, author: author, keyboardFunctions: h.keyboardFunctions),
    ...settingsTools(h.aiSettings),
  ];
}

/// The keys just pressed reach the engine before the state is read; then a program they
/// started runs until it stops, up to [seconds].
Future<bool> _settle(AiHost h, int seconds) async {
  try {
    h.engine.ai('state'); // queued after the keys: they have been handled
  } on StateError {
    // busy: a program they started runs without drawing; it is waited for below
  }
  final done = await settleWhile(() => h.engine.running, seconds);
  // The screen is drawn just after.
  await Future<void>.delayed(const Duration(milliseconds: 30));
  return done;
}

/// Programs, the debugger and the breakpoints (kept here, by program number).
class _Debugger {
  _Debugger(this.h);
  final AiHost h;
  final _breakpoints = <int, Set<int>>{};

  Engine get e => h.engine;

  Map<String, Object?> programOf(int? n) {
    final p = _askOrRefuse(e, n == null ? 'program' : 'program $n');
    return _withListing(p);
  }

  Map<String, Object?> _withListing(Map<String, Object?> p) {
    final lines = [for (final l in (p['lines'] as List? ?? const [])) l as Map];
    final n = p['program'] as int? ?? 0;
    return {
      ...p,
      'breakpoints': [...?_breakpoints[n]]..sort(),
      'listing': [for (final l in lines) l['step']].join('\n'),
    };
  }

  /// The listing with ASCII spellings turned into the calculator's names.
  String _listingText(String listing) => [
        for (final line in listing.split(RegExp(r'\r?\n')))
          _asciiSteps[line.trim().toUpperCase()] ?? line,
      ].join('\n');

  Map<String, Object?> load(String listing, {required bool add}) {
    if (e.running) throw const McpToolError('A program is running: stop it first.');
    final before = programOf(null);
    final r = _askOrRefuse(e, 'load ${add ? 0 : 1}\n${toEngineText(e, _listingText(listing))}');
    final replaced = r['replaced'] == null || add ? null : before['listing'];
    final program = r['program'] as Map<String, Object?>?;
    if (program != null) _breakpoints.remove(program['program']);
    return {
      if (program != null) ..._withListing(program),
      'replaced': replaced,
    };
  }

  Map<String, Object?> find(String text) {
    final want = normalizeKeyName(text);
    if (want.isEmpty) throw const McpToolError('text is empty');
    final names = (_ask(e, 'names')['names'] as List).cast<List<Object?>>();
    const kinds = {
      1: 'label to declare',
      2: 'label',
      3: 'register',
      4: 'flag',
      5: 'number',
      6: 'number',
      7: 'register or 0./1.',
      8: 'key, then GTO or XEQ and a label',
      9: 'number of steps',
      10: 'number',
      11: 'four of X Y Z T',
      12: 'menu',
      14: 'text',
    };
    final found = [
      for (final n in names)
        if (normalizeKeyName('${n[1]}').contains(want))
          {'name': n[1], if (kinds[n[2]] case final k?) 'parameter': k},
    ];
    final exact = [for (final f in found) if (normalizeKeyName('${f['name']}') == want) f];
    final rest = [for (final f in found) if (!exact.contains(f)) f];
    return {
      'commands': [...exact, ...rest].take(40).toList(),
      if (found.length > 40) 'note': '${found.length} found, the first 40 shown: ask for more letters.',
    };
  }

  Future<Map<String, Object?>> act(Map<String, Object?> a) async {
    int? line() => a['line'] is num ? (a['line']! as num).toInt() : null;
    final busy = e.running;
    String? note;
    Map<String, Object?> at() => _ask(e, 'debug where');
    switch (a['action']) {
      case 'step':
        if (busy) throw const McpToolError('A program is running.');
        _askOrRefuse(e, 'debug step');
      case 'back':
        if (busy) throw const McpToolError('A program is running.');
        _askOrRefuse(e, 'debug back');
      case 'goto':
        if (busy) throw const McpToolError('A program is running.');
        final n = line();
        if (n == null) throw const McpToolError('goto needs a line.');
        _askOrRefuse(e, 'debug goto $n');
      case 'run':
        if (busy) throw const McpToolError('Already running.');
        final t = toolSeconds(a['timeout'], 30);
        final p = at();
        final stops = _breakpoints[p['program']] ?? const <int>{};
        if (stops.isEmpty) {
          _pressRunStop();
          if (!await _settle(h, t)) note = 'Still running after ${t}s.';
        } else {
          // Breakpoints: one line at a time, so it stops before them.
          final end = DateTime.now().add(Duration(seconds: t));
          var first = true;
          while (true) {
            final now = at();
            if (!first && now['program'] == p['program'] && stops.contains(now['line'])) break;
            final step = '${now['lineStep'] ?? ''}'.trim();
            first = false;
            final after = _askOrRefuse(e, 'debug step');
            if (const {'END', 'RTN', 'STOP', 'R/S'}.contains(step.toUpperCase()) ||
                _ask(e, 'state')['error'] != null ||
                (after['line'] == now['line'] && after['program'] == now['program'])) {
              break;
            }
            if (DateTime.now().isAfter(end)) {
              note = 'Stopped after ${t}s without reaching a breakpoint.';
              break;
            }
            await Future<void>.delayed(Duration.zero);
          }
        }
      case 'stop':
        if (busy) {
          _pressRunStop();
          await _settle(h, 5);
        }
      case 'breakpoint':
        final p = at();
        final n = line();
        final count = p['programLines'] as int? ?? 0;
        if (n == null || n < 1 || n > count) {
          throw McpToolError('line must be 1 to $count (the lines of the current program).');
        }
        final set = _breakpoints.putIfAbsent(p['program'] as int, () => {});
        if (a['on'] != false) {
          set.add(n);
        } else {
          set.remove(n);
        }
      case 'clear_breakpoints':
        _breakpoints.clear();
      default:
        throw McpToolError('Unknown action ${a['action']}: step, back, goto, run, stop, breakpoint '
            'or clear_breakpoints.');
    }
    final w = at();
    final stops = _breakpoints[w['program']] ?? const <int>{};
    return {
      ...stateOf(h),
      'line': w['line'],
      'lineStep': w['lineStep'],
      'atBreakpoint': stops.contains(w['line']),
      'breakpoints': [...stops]..sort(),
      'note': ?note,
    };
  }

  /// R/S: the key under the menu keys' right, 35 on both models.
  void _pressRunStop() {
    final k = KeyNames(h.keyLegends).keysFor('R/S') ?? const [35];
    for (final c in k) {
      e.keyDown(c);
      e.keyUp(c);
    }
  }
}
