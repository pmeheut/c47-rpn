// SPDX-License-Identifier: GPL-3.0-only
// The C47 engine, reached through dart:ffi (native/bridge/c47rpn.h).
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// The two engine builds the app carries: the model is fixed when the engine is compiled.
enum CalcModel {
  c47('c47', 'C47'),
  r47('r47', 'R47');

  const CalcModel(this.id, this.label);
  final String id;
  final String label;
}

/// Which keyboard legends apply, as the engine says.
enum KeyboardMode { normal, alpha, argument }

/// The legend layers of a key (C47RPN_LABEL_* in c47rpn.h).
enum LabelLayer { primary, f, g, alpha, alphaF, alphaG, argument }

class Engine {
  Engine._(this.model, DynamicLibrary lib)
      : _start = lib.lookupFunction<Int32 Function(Pointer<Utf8>, Int32), int Function(Pointer<Utf8>, int)>('c47rpn_start'),
        _stop = lib.lookupFunction<Void Function(), void Function()>('c47rpn_stop'),
        _save = lib.lookupFunction<Int32 Function(), int Function()>('c47rpn_save'),
        _interrupt = lib.lookupFunction<Void Function(), void Function()>('c47rpn_interrupt'),
        _keyDown = lib.lookupFunction<Void Function(Int32, Int32), void Function(int, int)>('c47rpn_key_down'),
        _keyUp = lib.lookupFunction<Void Function(Int32, Int32), void Function(int, int)>('c47rpn_key_up'),
        _screenSerial = lib.lookupFunction<Uint32 Function(), int Function()>('c47rpn_screen_serial'),
        _screenCopy = lib.lookupFunction<Uint32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('c47rpn_screen_copy'),
        _clipSerial = lib.lookupFunction<Uint32 Function(), int Function()>('c47rpn_clipboard_serial'),
        _clipCopy = lib.lookupFunction<Int32 Function(Pointer<Utf8>, Int32), int Function(Pointer<Utf8>, int)>('c47rpn_clipboard_copy'),
        _keyboardMode = lib.lookupFunction<Int32 Function(), int Function()>('c47rpn_keyboard_mode'),
        _running = lib.lookupFunction<Int32 Function(), int Function()>('c47rpn_running'),
        _keyLabel = lib.lookupFunction<Int32 Function(Int32, Int32, Pointer<Utf8>, Int32), int Function(int, int, Pointer<Utf8>, int)>('c47rpn_key_label'),
        _glyphs = lib.lookupFunction<Int32 Function(Pointer<Uint8>, Int32), int Function(Pointer<Uint8>, int)>('c47rpn_screen_glyphs'),
        _loadState = lib.lookupFunction<Int32 Function(Pointer<Utf8>), int Function(Pointer<Utf8>)>('c47rpn_load_state'),
        _saveState = lib.lookupFunction<Int32 Function(Pointer<Utf8>), int Function(Pointer<Utf8>)>('c47rpn_save_state'),
        _version = lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('c47rpn_version'),
        _itemParam = lib.lookupFunction<Int32 Function(Int32), int Function(int)>('c47rpn_item_param'),
        _calcModel = lib.lookupFunction<Int32 Function(), int Function()>('c47rpn_calc_model'),
        _ai = lib.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32), int Function(Pointer<Utf8>, Pointer<Utf8>, int)>('c47rpn_ai');

  static const width = 400;
  static const height = 240;

  final CalcModel model;
  final int Function(Pointer<Utf8>, int) _start;
  final void Function() _stop;
  final int Function() _save;
  final void Function() _interrupt;
  final void Function(int, int) _keyDown;
  final void Function(int, int) _keyUp;
  final int Function() _screenSerial;
  final int Function(Pointer<Uint8>) _screenCopy;
  final int Function() _clipSerial;
  final int Function(Pointer<Utf8>, int) _clipCopy;
  final int Function() _keyboardMode;
  final int Function() _running;
  final Pointer<Utf8> Function() _version;
  final int Function(int) _itemParam;
  final int Function() _calcModel;
  final int Function(Pointer<Utf8>, Pointer<Utf8>, int) _ai;
  final int Function(Pointer<Uint8>, int) _glyphs;
  final int Function(Pointer<Utf8>) _loadState;
  final int Function(Pointer<Utf8>) _saveState;
  static const _maxGlyphs = 2048;
  final Pointer<Uint8> _glyphBuf = calloc<Uint8>(_maxGlyphs * 12);
  final int Function(int, int, Pointer<Utf8>, int) _keyLabel;
  final Pointer<Utf8> _label = calloc<Uint8>(64).cast();

  final Pointer<Uint8> _pixels = calloc<Uint8>(width * height);
  int _lastSerial = -1;
  int _lastClip = 0;
  bool _started = false;

  static final Map<CalcModel, Engine> _loaded = {};

  /// The engine library of [model], loaded once per run.
  static Engine load(CalcModel model) =>
      _loaded.putIfAbsent(model, () => Engine._(model, _open(model)));

  /// Tests on the Mac load the libraries from the build folder: model id -> path.
  static Map<String, String> libraryPaths = {};

  static DynamicLibrary _open(CalcModel model) {
    if (libraryPaths[model.id] case final path?) return DynamicLibrary.open(path);
    final name = 'c47engine_${model.id}';   // the asset name in hook/build.dart
    if (Platform.isMacOS) {
      final contents = File(Platform.resolvedExecutable).parent.parent;   // .app/Contents
      return DynamicLibrary.open('${contents.path}/Frameworks/$name.framework/$name');
    }
    if (Platform.isIOS) return DynamicLibrary.open('$name.framework/$name');
    if (Platform.isWindows) return DynamicLibrary.open('$name.dll');
    return DynamicLibrary.open('lib$name.so');
  }

  String get version => _version().toDartString();

  /// How a program step of operation [op] carries its parameter (c47rpn_item_param): the PTP_*
  /// kind 0..15, plus 0x100 for the old 16-bit forms; -1 when [op] is no operation.
  int itemParam(int op) => _itemParam(op);

  /// The skin's key settings for the engine's key arrangement: an id in the skin's modelKeys.
  /// KEYS (g 1) changes the arrangement, and so can a loaded state or memory file: the R47 can
  /// be set to the C47 one (COS and TAN were then once coloured as f and g).
  String get keyArrangement => switch (_calcModel()) {
        45 || 46 => 'keys-c47',      // USER_DM42, USER_C47: one shift key, f/g
        62 => 'keys-r47bk_fg',       // USER_R47bk_fg
        63 => 'keys-r47fg_bk',       // USER_R47fg_bk
        64 => 'keys-r47fg_g',        // USER_R47fg_g
        _ => 'keys-r47f_g',          // USER_R47f_g, the R47's own
      };

  /// Starts the engine with its files in [dataDir] (created if needed).
  void start(String dataDir, {bool factoryReset = false}) {
    if (_started) return;
    Directory(dataDir).createSync(recursive: true);
    final dir = dataDir.toNativeUtf8();
    final result = _start(dir, factoryReset ? 1 : 0);
    calloc.free(dir);
    if (result != 0) throw StateError('C47 engine did not start ($result)');
    _started = true;
  }

  /// Saves the backup. Not while a program runs (it is neither stopped nor waited for): false then.
  bool save() => _started && _save() == 0;

  /// Stops a running program, as R/S does between two steps.
  void interrupt() {
    if (_started) _interrupt();
  }

  /// Loads a state file (.s47), as the engine's LOADST: it replaces the current state, and stops a
  /// running program first. False if the file can't be read or the engine refused it (it then
  /// shows its own message).
  bool loadState(String path) {
    if (!_started) return false;
    final p = path.toNativeUtf8();
    final r = _loadState(p);
    calloc.free(p);
    return r == 0;
  }

  /// Writes the whole state to [path] as a .s47 file (the engine's SAVEST), stopping a running
  /// program first; false if not written.
  bool saveState(String path) {
    if (!_started) return false;
    final p = path.toNativeUtf8();
    final r = _saveState(p);
    calloc.free(p);
    return r == 0;
  }

  /// The AI link's request to the engine (c47rpn_ai: state, registers, program, load, debug…),
  /// run on the engine's thread; its JSON reply, text in the engine's own characters.
  String ai(String request) {
    if (!_started) throw StateError('C47 engine not started');
    final r = request.toNativeUtf8();
    var size = 1 << 20;
    try {
      while (true) {
        final out = calloc<Uint8>(size).cast<Utf8>();
        try {
          final n = _ai(r, out, size);
          if (n == -2) throw StateError('the calculator is busy running a program; stop it (R/S) and try again');
          if (n < 0) throw StateError('C47 engine refused the AI request');
          if (n < size) return out.toDartString(length: n);
          size = n + 1;
        } finally {
          calloc.free(out);
        }
      }
    } finally {
      calloc.free(r);
    }
  }

  void stop() {
    if (_started) _stop();
    _started = false;
  }

  /// [key]: 0..36 for the keys row by row, 101..106 for the softkeys.
  void keyDown(int key) => _keyDown(key, 1);
  void keyUp(int key) => _keyUp(key, 1);

  /// The legend of key [key] (0..36) in [layer], '' when it has none.
  String keyLabel(int key, LabelLayer layer) =>
      _keyLabel(key, layer.index, _label, 64) > 0 ? _label.toDartString() : '';

  KeyboardMode get keyboardMode => KeyboardMode.values[_keyboardMode().clamp(0, 2)];
  bool get running => _running() != 0;

  /// The current screen if it changed since the last call, else null: 400 x 240, 1 = dark pixel.
  Uint8List? takeScreen() {
    if (_screenSerial() == _lastSerial) return null;
    _lastSerial = _screenCopy(_pixels);
    return Uint8List.fromList(_pixels.asTypedList(width * height));
  }

  /// The glyphs on the screen picture last published (c47rpn_glyph_t), in drawing order.
  List<ScreenGlyph> glyphs() {
    final n = _glyphs(_glyphBuf, _maxGlyphs);
    final b = ByteData.sublistView(_glyphBuf.asTypedList(n * 12));
    return [
      for (var i = 0; i < n; i++)
        ScreenGlyph(
          code: b.getUint16(i * 12, Endian.host),
          font: ScreenFont.values[b.getUint8(i * 12 + 2).clamp(0, 3)],
          reverse: b.getUint8(i * 12 + 3) != 0,
          x: b.getInt16(i * 12 + 4, Endian.host),
          y: b.getInt16(i * 12 + 6, Endian.host),
          x2: b.getInt16(i * 12 + 8, Endian.host),
          y2: b.getInt16(i * 12 + 10, Endian.host),
        ),
    ];
  }

  /// Text the engine copied, if new since the last call.
  String? takeClipboard() {
    final serial = _clipSerial();
    if (serial == _lastClip) return null;
    _lastClip = serial;
    var size = 4096;
    while (true) {
      final out = calloc<Uint8>(size).cast<Utf8>();
      try {
        final n = _clipCopy(out, size);
        if (n < 0) return null;
        if (n < size) return out.toDartString(length: n);
        size = n + 1;
      } finally {
        calloc.free(out);
      }
    }
  }
}

enum ScreenFont { standard, numeric, tiny, other }

/// One glyph the engine drew: its character code (the engine's, see glyph_text.dart) and its box.
class ScreenGlyph {
  const ScreenGlyph({
    required this.code,
    required this.font,
    required this.reverse,
    required this.x,
    required this.y,
    required this.x2,
    required this.y2,
  });
  final int code;
  final ScreenFont font;
  final bool reverse;
  final int x, y, x2, y2;

  @override
  String toString() => '${String.fromCharCode(code)}@$x,$y-$x2,$y2 ${font.name}${reverse ? ' rev' : ''}';
}
