// SPDX-License-Identifier: GPL-3.0-only
// C47 RPN: the C47 engine (C47 and R47 models) in the family's skin and MENU.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:assistant/assistant.dart' show AssistantDevice, DeviceKind;
import 'package:calc_shell/calc_shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:mcp_server/family_tools.dart' show McpSetting;
import 'package:mcp_server/mcp_server.dart';
import 'package:path_provider/path_provider.dart';
import 'package:skin/skin.dart';
import 'package:skin_renderer/skin_renderer.dart';


import 'src/ai_link.dart';
import 'src/assistant_screen.dart';
import 'src/notices.dart';
import 'src/app_info.dart';
import 'src/computer_keys.dart';
import 'src/engine.dart';
import 'src/legends.dart';
import 'src/readable_screen.dart';
import 'src/screen_model.dart';
import 'src/screen_view.dart';
import 'src/state_files.dart';
import 'src/state_fix.dart';

const c47Themes = ThemeSet();

/// The keyboard layouts MENU offers. Faithful: the calculator's own keys, a blank menu-key row under
/// the screen as on the hardware. Phone-friendly: bigger keys, the menu labels on the menu keys.
enum AppLayout {
  faithful('c47-default', 'Faithful', 'The calculator as it is'),
  phone('c47-phone', 'Phone-friendly', 'Bigger keys, menu labels on the keys');

  const AppLayout(this.skin, this.label, this.about);
  final String skin, label, about;
}

/// How the screen is drawn: redrawn in smooth type, or the engine's own pixels.
enum ScreenStyle {
  readable('Readable', 'Smooth type, as large as fits'),
  pixels('Original pixels', 'The calculator\'s own dot-matrix screen');

  const ScreenStyle(this.label, this.about);
  final String label, about;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerNotices();
  Future<Map<String, Object?>> load(String name) async =>
      jsonDecode(await rootBundle.loadString('assets/skins/$name.json')) as Map<String, Object?>;
  final skins = {for (final l in AppLayout.values) l: await load(l.skin)};
  final support = await getApplicationSupportDirectory();
  final model = const String.fromEnvironment('MODEL') == 'r47' ? CalcModel.r47 : CalcModel.c47;
  runApp(C47App(skins: skins, dataDir: support.path, firstModel: model));
}

class C47App extends StatefulWidget {
  const C47App({super.key, required this.skins, required this.dataDir, required this.firstModel});
  final Map<AppLayout, Map<String, Object?>> skins;
  final String dataDir;
  final CalcModel firstModel;

  @override
  State<C47App> createState() => _C47AppState();
}

class _C47AppState extends State<C47App> {
  late ThemeData _menuTheme = menuThemeFor(Skin.fromJson(widget.skins[AppLayout.faithful]!));
  late String _menuKey = menuThemeKey(Skin.fromJson(widget.skins[AppLayout.faithful]!));

  void _skinShown(Skin s) {
    final k = menuThemeKey(s);
    if (k == _menuKey || !mounted) return;
    setState(() {
      _menuKey = k;
      _menuTheme = menuThemeFor(s);
    });
  }

  @override
  // Phones upright; larger screens turn, as the family's other apps: a portrait-only
  // app on an unfolded foldable iPhone is shown by iOS in a small phone-shaped box, so the wide
  // layout (screen across, keys under it) is what large screens get when held sideways.
  Widget build(BuildContext context) => PhonePortraitLock(child: MaterialApp(
        title: 'C47 RPN',
        debugShowCheckedModeBanner: false,
        theme: _menuTheme.copyWith(
          textTheme: _menuTheme.textTheme.apply(fontFamilyFallback: legendFontFallback),
        ),
        home: CalculatorScreen(
          skins: widget.skins,
          dataDir: widget.dataDir,
          firstModel: widget.firstModel,
          onSkinShown: _skinShown,
        ),
      ));
}

class CalculatorScreen extends StatefulWidget {
  const CalculatorScreen({
    super.key,
    required this.skins,
    required this.dataDir,
    required this.firstModel,
    this.onSkinShown,
  });
  final Map<AppLayout, Map<String, Object?>> skins;
  final String dataDir;
  final CalcModel firstModel;
  final void Function(Skin)? onSkinShown;

  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

class _CalculatorScreenState extends State<CalculatorScreen> with WidgetsBindingObserver implements AiHost {
  @override
  late Engine engine;
  ui.Image? _screen;
  Uint8List? _pixels;
  Timer? _poll;
  Map<String, KeyLegend> _legends = const {};
  ScreenModel? _model;
  KeyboardMode _mode = KeyboardMode.normal;
  final _menuTick = ValueNotifier(0);

  /// The key each finger is holding, released when it lifts.
  final Map<int, String> _held = {};
  String? _justPressed;

  /// The app's own settings (the engine keeps its state in its own files).
  late final File _settingsFile = File('${widget.dataDir}/settings.json');
  late final Map<String, Object?> _settingsData = _readSettings();
  // ------------------------------------------------------- the AI link

  static final _desktop = Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  /// Off until the user turns it on, on a computer only (a phone runs no server an AI reaches).
  bool get _aiLinkOn => _settingsData['aiLink'] == true;

  McpServer? _mcp;
  String? _mcpError;

  void _setAiLink(bool on) {
    _settingsData['aiLink'] = on;
    _writeSettings();
    _aiLinkChanged();
    _menuTick.value++;
  }

  /// Starts or stops the server to match the setting: C47 RPN's own port, else any free one.
  Future<void> _aiLinkChanged() async {
    final want = _aiLinkOn && _desktop;
    if (want == (_mcp != null)) return;
    if (!want) {
      final s = _mcp;
      _mcp = null;
      _mcpError = null;
      await s?.stop();
      return;
    }
    final s = c47McpServer(this, version: c47App.version)..onCall = (_, _) => mounted ? setState(() {}) : null;
    try {
      try {
        await s.start(port: aiPort);
      } on Object {
        await s.start();
      }
      _mcp = s;
      _mcpError = null;
    } on Object catch (e) {
      _mcpError = 'The AI link could not start ($e)';
    }
    if (!mounted) {
      await s.stop();
      return;
    }
    _menuTick.value++;
  }

  @override
  void selectModel(CalcModel m) {
    _switchModel(m);
    _menuTick.value++;
  }

  @override
  Map<String, KeyLegend> get keyLegends => legendsOf(engine, KeyboardMode.normal);

  @override
  ScreenModel? readScreen() {
    final px = engine.takeScreen();
    if (px != null) {
      _legendsAgain();
      _pixels = px;
      _model = ScreenModel.read(engine.glyphs(), px);
      _paint();
    }
    return _model;
  }

  @override
  Iterable<String> keyboardFunctions() => _keys.functions.keys;

  @override
  String get layoutShown => layout.name;

  @override
  AssistantDevice get device => AssistantDevice(
        _desktop
            ? DeviceKind.computer
            : MediaQuery.sizeOf(context).shortestSide >= 600
                ? DeviceKind.tablet
                : DeviceKind.phone,
        Platform.isIOS
            ? 'iOS'
            : Platform.isAndroid
                ? 'Android'
                : Platform.isMacOS
                    ? 'macOS'
                    : Platform.isWindows
                        ? 'Windows'
                        : 'Linux',
      );

  @override
  Set<String> get settingsNotHere => _isPhone ? const {} : const {'keyClick'};

  /// MENU's settings, for get_settings / change_setting (not the AI link itself).
  @override
  Map<String, McpSetting> get aiSettings => {
        'screen': McpSetting(
          about: 'readable: smooth type, as large as fits; pixels: the calculator\'s own dot-matrix screen',
          values: const ['readable', 'pixels'],
          get: () => screenStyle.name,
          set: (v) => _setScreenStyle(ScreenStyle.values.byName('$v')),
        ),
        'keyboard': McpSetting(
          about: 'faithful: the calculator\'s keys as they are; phone: bigger keys, the menu labels on the menu keys',
          values: const ['faithful', 'phone'],
          get: () => layout.name,
          set: (v) => _setLayout(AppLayout.values.byName('$v')),
        ),
        'theme': McpSetting(
          about: 'the colour theme; colours changed with change_skin stay on top of it',
          values: [for (final t in c47Themes.all) t.id],
          get: () => exactThemeOf(skinDoc, c47Themes)?.id ?? 'custom',
          set: (v) => _pickTheme(c47Themes.all.firstWhere((t) => t.id == '$v')),
        ),
        'oneCalculator': McpSetting(
          about: 'true: switching between C47 and R47 keeps the stack, registers and programs; false: two calculators, each its own memory',
          values: const [true, false],
          get: () => _shared,
          set: (v) => _setShared(v == true),
        ),
        'keyClick': McpSetting(
          about: 'phones: a light vibration on each key',
          values: const [true, false],
          get: () => _keyClick,
          set: (v) => _setKeyClick(v == true),
        ),
      };

  Map<String, Object?> _readSettings() {
    try {
      return jsonDecode(_settingsFile.readAsStringSync()) as Map<String, Object?>;
    } catch (_) {
      return {};
    }
  }

  void _writeSettings() {
    try {
      _settingsFile.writeAsStringSync(jsonEncode(_settingsData));
    } catch (_) {}
  }

  /// Phones start phone-friendly, bigger screens faithful.
  AppLayout get layout => AppLayout.values.asNameMap()[_settingsData['layout']] ?? _defaultLayout;
  AppLayout get _defaultLayout => _isPhone ? AppLayout.phone : AppLayout.faithful;

  /// Every device starts with the readable screen.
  ScreenStyle get screenStyle => ScreenStyle.values.asNameMap()[_settingsData['screen']] ?? ScreenStyle.readable;

  bool get _isPhone {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return false;
    // A phone, not a narrow window on a computer (a 420-wide Mac window is no phone).
    if (defaultTargetPlatform != TargetPlatform.iOS && defaultTargetPlatform != TargetPlatform.android) return false;
    final v = views.first;
    return v.physicalSize.shortestSide / v.devicePixelRatio < 600;
  }

  void _setScreenStyle(ScreenStyle st) {
    _settingsData['screen'] = st.name;
    _writeSettings();
    setState(() {});
  }

  /// The theme picked last time, as every other setting.
  @override
  late SkinDocument skinDoc = () {
    final doc = _freshSkin();
    final saved = c47Themes.all.where((t) => t.id == _settingsData['theme']).firstOrNull;
    if (saved != null) applyTheme(doc, saved);
    return doc;
  }();

  void _pickTheme(FamilyTheme t) {
    applyTheme(skinDoc, t);
    _settingsData['theme'] = t.id;
    _writeSettings();
    skinDocChanged();
    _paint();
    _menuTick.value++;
  }
  SkinDocument _freshSkin() {
    final base = widget.skins[layout]!;
    return SkinDocument(name: 'C47', baseId: '${base['id']}', base: base);
  }

  void _setLayout(AppLayout l) {
    if (l == layout) return;
    final theme = exactThemeOf(skinDoc, c47Themes);
    _settingsData['layout'] = l.name;
    _writeSettings();
    skinDoc = _freshSkin();
    if (theme != null) applyTheme(skinDoc, theme);
    skinDocChanged();
  }
  Skin get skin => skinDoc.skin;

  @override
  void skinDocChanged() => setState(() {});

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The model picked last time (R47 was once forgotten after quitting).
    _startModel(CalcModel.values.where((m) => m.id == _settingsData['model']).firstOrNull ?? widget.firstModel);
    _poll = Timer.periodic(const Duration(milliseconds: 16), (_) => _refresh());
    _aiLinkChanged();
    // Answers to feedback sent from the app: asked for once per launch, silent when offline or
    // when nothing was sent in the last 90 days.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkFeedbackReplies(context, app: c47App, replies: _feedbackReplies);
    });
  }

  /// The feedback conversations this copy of the app keeps (its reply codes and the answers).
  late final FeedbackReplies _feedbackReplies = feedbackRepliesIn(widget.dataDir);

  void _startModel(CalcModel model) {
    engine = Engine.load(model)..start('${widget.dataDir}/${model.id}');
    _pixels = null;
    _legends = legendsOf(engine, KeyboardMode.normal);
    _mode = KeyboardMode.normal;
    _arrangement = engine.keyArrangement;
  }

  /// The engine's key arrangement, which picks the shift keys' colours (Engine.keyArrangement).
  String _arrangement = 'keys-c47';

  void _switchModel(CalcModel model, {bool carry = true}) {
    if (model == engine.model) return;
    // One calculator (the default): the stack, registers, programs and
    // settings go across through a state file. What is tied to the keyboard stays with each
    // model: key assignments (the engine keeps them) and the HOME menu (kept here).
    final state = carry && _shared ? _stateText() : null;
    _settingsData['model'] = model.id;
    _writeSettings();
    engine.stop();
    setState(() => _startModel(model));
    if (state != null) {
      // The HOME menu holds what this model's keys lack, so it stays the model's own; so does
      // MyMenu while it is still the default, which is HOME's first row.
      final own = _stateText();
      var carried = state;
      if (own != null) {
        if (defaultMyMenu(state)) carried = replaceSection(carried, own, 'MYMENU');
        carried = replaceSection(carried, own, 'HOME');
      }
      _loadStateText(carried);
      if (_droppedPrograms.isNotEmpty) {
        _note('Left out, as the ${model.label} cannot read it: ${_droppedPrograms.map((n) => '"$n"').join(', ')}.');
      }
    }
    _refresh();
  }

  /// A light vibration on each key touched (Android had none), phones only.
  bool get _keyClick => _settingsData['keyClick'] != false;

  void _setKeyClick(bool on) {
    _settingsData['keyClick'] = on;
    _writeSettings();
    setState(() {});
    _menuTick.value++;
  }

  /// C47 and R47 are one calculator: switching carries the state across. Off: two calculators,
  /// each with its own memory.
  bool get _shared => _settingsData['shared'] != false;

  void _setShared(bool on) {
    _settingsData['shared'] = on;
    _writeSettings();
    setState(() {});
    _menuTick.value++;
  }

  @override
  void dispose() {
    _poll?.cancel();
    _mcp?.stop();
    WidgetsBinding.instance.removeObserver(this);
    engine.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A phone may end an app in the background without warning: a running program stops there,
    // so that the state is saved. Elsewhere it keeps running and the save waits for a later turn.
    if (state == AppLifecycleState.paused && !_desktop) engine.interrupt();
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) engine.save();
    if (state == AppLifecycleState.detached) engine.stop();
  }

  /// Cmd-Q, the Quit menu and closing the last window on a computer: the app ends without passing
  /// through inactive or paused, so the stack and programs were lost, even
  /// the stack. Save before letting it go.
  @override
  Future<ui.AppExitResponse> didRequestAppExit() async {
    engine.interrupt();
    engine.save();
    return ui.AppExitResponse.exit;
  }

  Future<void> _refresh() async {
    final clip = engine.takeClipboard();
    if (clip != null) Clipboard.setData(ClipboardData(text: clip));
    final mode = engine.keyboardMode;
    final arrangement = engine.keyArrangement;
    if (mode != _mode || arrangement != _arrangement) {
      setState(() {
        if (arrangement != _arrangement) _shortcuts.remove(engine.model);
        _mode = mode;
        _arrangement = arrangement;
        _legends = legendsOf(engine, mode);
      });
    }
    final px = engine.takeScreen();
    if (px != null) {
      _legendsAgain();
      _pixels = px;
      _model = ScreenModel.read(engine.glyphs(), px);
      await _paint();
    }
  }

  /// The legends change without a change of mode: USER mode on or off, a key assigned (ASN). The
  /// screen is redrawn each time, so they are read again with each new screen.
  void _legendsAgain() {
    final legends = legendsOf(engine, _mode);
    if (!_sameLegends(legends, _legends)) setState(() => _legends = legends);
  }

  static bool _sameLegends(Map<String, KeyLegend> a, Map<String, KeyLegend> b) =>
      a.length == b.length &&
      a.entries.every((e) {
        final o = b[e.key];
        return o != null && o.primary == e.value.primary && o.f == e.value.f && o.g == e.value.g && o.front == e.value.front;
      });

  Future<void> _paint() async {
    final px = _pixels;
    if (px == null) return;
    final on = skin.color('lcdInk', 0xFF1C1F1A), off = skin.color('lcd', 0xFFD4D8CC);
    final rgba = Uint8List(Engine.width * Engine.height * 4);
    for (var i = 0; i < px.length; i++) {
      final c = px[i] != 0 ? on : off;
      rgba[i * 4] = (c >> 16) & 0xFF;
      rgba[i * 4 + 1] = (c >> 8) & 0xFF;
      rgba[i * 4 + 2] = c & 0xFF;
      rgba[i * 4 + 3] = 255;
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(rgba, Engine.width, Engine.height, ui.PixelFormat.rgba8888, completer.complete);
    final image = await completer.future;
    if (!mounted) return;
    setState(() => _screen = image);
  }

  /// The phone layout's menu keys carry the menu's plain row; its f and g rows stay at the bottom of
  /// the screen, which reaches down over the menu keys' label strip (see [_phoneScreen]).
  Map<String, KeyLegend> _allLegends() {
    final m = _model;
    final phone = layout == AppLayout.phone;
    return {
      ..._legends,
      for (var i = 0; i < 6; i++)
        'F${i + 1}': phone && m != null ? KeyLegend(m.menu[0][i].text) : const KeyLegend(''),
    };
  }

  /// The computer keyboard's shortcuts, from the model's normal legends (one map per model).
  final Map<CalcModel, ShortcutMap> _shortcuts = {};
  ShortcutMap get _keys => _shortcuts.putIfAbsent(engine.model, () => computerKeys(legendsOf(engine, KeyboardMode.normal)));

  /// A key typed on the computer: the family's shortcuts, F1–F6 for the menu keys.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (focusedTextField() != null) return KeyEventResult.ignored;
    final c = chordOf(e);
    if (c == null) return KeyEventResult.ignored;
    // The menu bar's own chords (⌘Q, ⌘, …) are the menu bar's.
    if (menuBarUse(c, Platform.operatingSystem) != null) return KeyEventResult.ignored;
    final menuKey = menuKeys.contains(c.key) && !c.ctrl && !c.alt && !c.shift;
    final presses = menuKey ? [c.key] : _keys.pressesFor(c, textEntry: _mode == KeyboardMode.alpha);
    if (presses == null) return KeyEventResult.ignored;
    // Held keys repeat only for ← (deleting) and the arrows.
    final roles = keyRoles(keyLegends);
    if (e is KeyRepeatEvent && !['16', roles.up, roles.down].contains(presses.join())) return KeyEventResult.handled;
    for (final p in presses) {
      final code = _code(p);
      if (code == null) continue;
      engine.keyDown(code);
      engine.keyUp(code);
    }
    return KeyEventResult.handled;
  }

  /// Engine key codes: "0".."36" are the keys, "F1".."F6" the menu keys under the screen.
  int? _code(String id) => id.startsWith('F') ? 100 + int.parse(id.substring(1)) : int.tryParse(id);

  void _down(PointerDownEvent e) {
    final id = _justPressed;
    _justPressed = null;
    if (id == null) return;
    _held[e.pointer] = id;
  }

  void _up(PointerEvent e) {
    final id = _held.remove(e.pointer);
    final code = id == null ? null : _code(id);
    if (code != null) engine.keyUp(code);
  }

  @override
  Widget build(BuildContext context) {
    final shown = skin;
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onSkinShown?.call(shown));
    final body = Color(skin.color('body', 0xFF2E2F33));
    final dark = body.computeLuminance() < 0.4;
    return FamilyMenuBar(
      menus: _menuBar,
      // What the items show (model, display, theme) changes with MENU's own tick.
      listenable: _menuTick,
      child: Focus(autofocus: true, onKeyEvent: _onKey, child: _page(dark, body)),
    );
  }

  Widget _page(bool dark, Color body) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(statusBarColor: const Color(0x00000000), systemNavigationBarColor: body),
      child: Scaffold(
        backgroundColor: body,
        body: SafeArea(
          child: Listener(
            onPointerDown: _down,
            onPointerUp: _up,
            onPointerCancel: _up,
            child: _phoneScreen((shown) => SkinView(
                skin: shown,
                model: engine.model.id,
                legends: _allLegends(),
                onKey: (id, _) {
                  final code = _code(id);
                  if (code == null) return;
                  _justPressed = id;
                  if (_isPhone && _keyClick) keyTap();
                  engine.keyDown(code);
                },
                // The screen is drawn over the keyboard (_phoneScreen), down to the menu keys.
                regionBuilder: (context, region, size) => const SizedBox.shrink(),
              )),
          ),
        ),
      ),
    );
  }

  /// The screen and MENU are drawn over the keyboard, from the display region's top down to the
  /// menu keys' faces, so the label strip above the menu keys (empty: they have no f and g
  /// legends; on the phone layout their rows are on the screen) goes to the screen and MENU.
  Widget _phoneScreen(Widget Function(Skin skin) keyboardOf) {
    final base = skin.forModel(_arrangement);
    return LayoutBuilder(builder: (context, box) {
      final info = screenInfoOf(context, box.biggest);
      // The phone layout's screen is sized to its lines; the faithful one keeps the skin's.
      final fit = layout == AppLayout.phone && screenStyle == ScreenStyle.readable;
      final shown = fit ? _fitted(context, box.biggest, info) ?? base : base;
      final keyboard = keyboardOf(shown);
      final r = resolveSkin(shown, info);
      final d = r.regions['display'];
      final f1 = r.keys.where((k) => k.id == 'F1').firstOrNull;
      if (d == null) return keyboard;
      // Only when the menu keys are under the screen (not beside it, sideways).
      final below = f1 != null && f1.cell.top >= d.bottom - 1;
      final bottom = below ? f1.face.top - 4 : d.bottom;
      return Stack(children: [
        Positioned.fill(child: keyboard),
        Positioned.fromRect(rect: Rect.fromLTRB(d.left, d.top, d.right, bottom), child: _display()),
      ]);
    });
  }

  /// The phone skin with its screen just tall enough for the status line and four stack lines
  /// at normal spacing (the lines were once a line apart); the keys take the rest.
  /// Null when the screen is not above the menu keys (sideways).
  Skin? _fitted(BuildContext context, Size size, ScreenInfo info) {
    final key = '${size.width}x${size.height} ${identityHashCode(skin)} $_arrangement';
    if (_fit?.$1 == key) return _fit!.$2;
    Skin? result;
    var f = 0.25;
    for (var i = 0; i < 4; i++) {
      final s = _withScreen(f).forModel(_arrangement);
      final r = resolveSkin(s, info);
      final d = r.regions['display'];
      final f1 = r.keys.where((k) => k.id == 'F1').firstOrNull;
      if (d == null || f1 == null || f1.cell.top < d.bottom - 1) break;
      result = s;
      // The screen runs to the menu keys' faces; MENU and its gap sit under it.
      final has = f1.face.top - 4 - d.top - MenuButton.height - 6;
      // Wide (an unfolded foldable held normally): the digits stay at a phone's
      // size instead of growing with the width; the keys get the height.
      final need = ReadableScreen.neededHeight(
          context, size.width > size.height ? math.min(d.width, _phoneWidth) : d.width);
      if ((has - need).abs() < 2) break;
      f = (f + (need - has) / size.height).clamp(0.12, 0.4);
    }
    _fit = (key, result);
    return result;
  }

  (String, Skin?)? _fit;

  /// A large phone's screen width, in points.
  static const _phoneWidth = 360.0;

  /// The skin with the upright layouts' screen at [fraction] of the height, the keys the rest.
  Skin _withScreen(double fraction) {
    final json = jsonDecode(jsonEncode(skinDoc.json)) as Map<String, Object?>;
    for (final v in (json['variants'] as List? ?? const []).cast<Map<String, Object?>>()) {
      if (!const {'phone-upright', 'large-screen', 'wide'}.contains(v['id'])) continue;
      final children = ((v['layout'] as Map)['children'] as List).cast<Map<String, Object?>>();
      for (final c in children) {
        if (c['type'] == 'display') c['minFraction'] = fraction;
        if (c['type'] == 'keyboard' || c['type'] == 'row') c['maxFraction'] = 1 - fraction;
      }
    }
    return Skin.fromJson(json);
  }

  Widget _display() {
    final paper = Color(skin.color('lcd', 0xFFD4D8CC)), ink = Color(skin.color('lcdInk', 0xFF1C1F1A));
    final phone = layout == AppLayout.phone;
    final m = _model;
    final Widget view;
    if (screenStyle == ScreenStyle.readable && m != null) {
      view = ColoredBox(
        color: paper,
        child: ReadableScreen(model: m, image: _screen, ink: ink, paper: paper, menuFrom: phone ? 1 : 0),
      );
    } else {
      final bottom = phone && m != null && m.menuTop < Engine.height ? softkeyTop : Engine.height;
      view = ColoredBox(
        color: paper,
        child: Center(
          child: AspectRatio(
            aspectRatio: Engine.width / bottom,
            child: ScreenView(pixels: _pixels, ink: ink, top: 0, bottom: bottom),
          ),
        ),
      );
    }
    return displayWithMenu(
      display: GestureDetector(
        onLongPress: _settings,
        child: ClipRRect(borderRadius: BorderRadius.circular(6), child: view),
      ),
      onMenu: _settings,
      face: Color(skin.color('key', 0xFF4C4F54)),
      ink: Color(skin.color('legend', 0xFFFFFFFF)),
    );
  }

  // ------------------------------------------------------------ states

  /// Saved states (Common's SavedStates): each holds the model and the engine's own state file.
  static const _stateFormat = 'c47rpn-state';
  late final SavedStates _states = SavedStates(
    Directory('${widget.dataDir}/states'),
    wrap: (state) => {'format': _stateFormat, 'saved': DateTime.now().toUtc().toIso8601String(), ...state},
    unwrap: (text) {
      try {
        final j = jsonDecode(text);
        return j is Map<String, Object?> && j['format'] == _stateFormat && j['s47'] is String ? j : null;
      } on FormatException {
        return null;
      }
    },
  );

  static const _sharedTitle = 'One calculator for C47 and R47';

  File get _scratchState => File('${widget.dataDir}/exchange.s47');

  /// The engine's whole state now, as a state file's text; null if the engine could not write it.
  String? _stateText() {
    final f = _scratchState;
    try {
      if (f.existsSync()) f.deleteSync();
      if (!engine.saveState(f.path)) return null;
      final text = latin1.decode(f.readAsBytesSync());
      f.deleteSync();
      return text;
    } catch (_) {
      return null;
    }
  }

  /// The current state for Saved states. When the engine cannot write it, nothing is saved: an
  /// empty state saved in its place would look like a backup and hold nothing. Saved states
  /// shows the exception's message ("Not done: …").
  Map<String, Object?> _currentState() {
    final text = _stateText();
    if (text == null) {
      throw const FileSystemException('the current state could not be written, so it was not saved');
    }
    return {'model': engine.model.id, 's47': text};
  }

  /// The programs the last load left out because this engine can no longer read them.
  List<String> _droppedPrograms = const [];

  /// Replaces the engine's state by [text] (a state file), in [model] if given.
  bool _loadStateText(String text, {CalcModel? model}) {
    if (model != null) _switchModel(model, carry: false);
    final f = _scratchState;
    try {
      final (mended, dropped) = dropUnreadablePrograms(fixProgramPlace(text), engine.itemParam);
      _droppedPrograms = dropped;
      f.writeAsBytesSync(latin1.encode(mended));
      final ok = engine.loadState(f.path);
      f.deleteSync();
      _refresh();
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// A message that stays until closed with its ✕ (one that went away by
  /// itself, with no way to close it, was "not a good idea").
  void _note(String text) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(text), showCloseIcon: true, duration: const Duration(days: 1)));
  }

  static String _stamp(DateTime t) =>
      '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}h${_two(t.minute)}m${_two(t.second)}';
  static String _two(int n) => n.toString().padLeft(2, '0');

  void _openSavedStates() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SavedStatesScreen(
        states: _states,
        replaced: 'The calculator\'s registers, programs and settings are replaced by this state. '
            'Save the current one first to keep it.',
        current: _currentState,
        onLoad: (state) {
          final model = CalcModel.values.where((m) => m.id == state['model']).firstOrNull;
          if (!_loadStateText(state['s47']! as String, model: model)) _note('This state could not be loaded.');
        },
      ),
    ));
  }

  /// Import: the current state goes to a saved state first, so nothing is lost.
  Future<void> _importState() async {
    final String? text;
    try {
      text = await StateFiles.pick();
    } on FormatException catch (e) {
      _note(e.message == 'too large' ? 'This file is too large to be a state file.' : 'This is not a C47 state file (.s47).');
      return;
    } catch (_) {
      _note('The file could not be read.');
      return;
    }
    if (text == null || !mounted) return;
    final current = _stateText();
    if (current == null) {
      _note('The current state could not be kept, so nothing was imported.');
      return;
    }
    // To the second, and never over an earlier backup.
    final base = 'Before import ${_stamp(DateTime.now())}';
    var kept = base;
    for (var n = 2; _states.exists(kept); n++) {
      kept = '$base ($n)';
    }
    try {
      _states.save(kept, {'model': engine.model.id, 's47': current});
    } catch (_) {
      _note('The current state could not be kept, so nothing was imported.');
      return;
    }
    final ok = _loadStateText(text);
    final left = _droppedPrograms.map((n) => n.isEmpty ? 'a program without a name' : '"$n"').join(', ');
    _note(!ok
        ? 'The state could not be loaded.'
        : 'State imported. Your previous state is kept in MENU › Saved states as "$kept".'
            '${left.isEmpty ? '' : ' Left out, as this calculator can no longer read it: $left.'}');
  }

  Future<void> _exportState() async {
    final text = _stateText();
    if (text == null) {
      _note('The state could not be written.');
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    try {
      await StateFiles.export(text, StateFiles.fileName(engine.model.id, DateTime.now()), origin);
    } catch (_) {
      _note('The state could not be exported.');
    }
  }

  Future<void> _settings() async {
    await showMenuSheet(context, listenable: _menuTick, entries: _menuEntries());
  }

  /// The menu bar (Mac, Windows): MENU's lines, by platform (the family layout, Common c9fbe4b).
  List<BarMenu> _menuBar(TargetPlatform platform) => familyMenuBar(
        platform: platform,
        appName: c47App.name,
        entries: _menuEntries(),
        settings: _settings,
        saveAndLoad: _openSavedStates,
        // Windows: no Alt letter for a menu where Alt+letter is a calculator key.
        altTaken: {
          for (final f in _keys.functions.values)
            for (final c in f.chords)
              if (c.alt && !c.ctrl && c.isCharacter) c.key.toLowerCase(),
        },
      );

  /// MENU's lines, also the menu bar's items (pages give their choices for View).
  List<MenuEntry> _menuEntries() => [
        MenuEntry.page(
          id: 'calculator',
          slot: MenuSlot.calculator,
          icon: Icons.calculate_outlined,
          title: 'Calculator',
          summary: () => engine.model.label,
          choices: () => [
            for (final m in CalcModel.values)
              MenuChoice(m.label, checked: engine.model == m, onSelect: () {
                _switchModel(m);
                _menuTick.value++;
              }),
            MenuChoice(_sharedTitle, checked: _shared, onSelect: () => _setShared(!_shared)),
          ],
          pageBuilder: (context, nav) => [
            Wrap(spacing: 8, children: [
              for (final m in CalcModel.values)
                ChoiceChip(
                  label: Text(m.label),
                  selected: engine.model == m,
                  onSelected: (_) {
                    _switchModel(m);
                    _menuTick.value++;
                  },
                ),
            ]),
            SwitchListTile(
              title: const Text(_sharedTitle),
              subtitle: Text(_shared
                  ? 'Switching keeps your stack, registers, programs and settings. Key assignments stay with each model.'
                  : 'Two calculators: each model keeps its own memory.'),
              value: _shared,
              onChanged: _setShared,
            ),
          ],
        ),
        MenuEntry.page(
          id: 'display',
          slot: MenuSlot.display,
          icon: Icons.grid_view_outlined,
          title: 'Display',
          summary: () => '${layout.label} · ${screenStyle.label}',
          choices: () => [
            for (final st in ScreenStyle.values)
              MenuChoice('Screen: ${st.label}', checked: screenStyle == st, onSelect: () {
                _setScreenStyle(st);
                _menuTick.value++;
              }),
            for (final l in AppLayout.values)
              MenuChoice('Keyboard: ${l.label}', checked: layout == l, onSelect: () {
                _setLayout(l);
                _menuTick.value++;
              }),
          ],
          pageBuilder: (context, nav) => [
            const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: Text('Screen')),
            for (final st in ScreenStyle.values)
              RadioListTile<ScreenStyle>(
                value: st,
                groupValue: screenStyle,
                title: Text(st.label),
                subtitle: Text(st.about),
                onChanged: (_) {
                  _setScreenStyle(st);
                  _menuTick.value++;
                },
              ),
            const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: Text('Keyboard')),
            for (final l in AppLayout.values)
              RadioListTile<AppLayout>(
                value: l,
                groupValue: layout,
                title: Text(l.label),
                subtitle: Text(l.about),
                onChanged: (_) {
                  _setLayout(l);
                  _menuTick.value++;
                },
              ),
            if (_isPhone)
              SwitchListTile(
                title: const Text('Key click'),
                subtitle: const Text('A light vibration on each key, where the device has one'),
                value: _keyClick,
                onChanged: _setKeyClick,
              ),
          ],
        ),
        MenuEntry.page(
          id: 'theme',
          slot: MenuSlot.theme,
          icon: Icons.palette_outlined,
          title: 'Theme',
          summary: () => exactThemeOf(skinDoc, c47Themes)?.name ?? 'Your own colours',
          choices: () => [
            for (final t in c47Themes.all)
              MenuChoice(t.name, checked: exactThemeOf(skinDoc, c47Themes) == t, onSelect: () {
                _pickTheme(t);
              }),
          ],
          pageBuilder: (context, nav) => [
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final t in c47Themes.all)
                ChoiceChip(
                  label: Text(t.name),
                  selected: exactThemeOf(skinDoc, c47Themes) == t,
                  onSelected: (_) {
                    _pickTheme(t);
                  },
                ),
            ]),
          ],
        ),
        MenuEntry.action(
          id: 'savedStates',
          slot: MenuSlot.backup,
          icon: Icons.bookmarks_outlined,
          title: 'Saved states',
          summary: () {
            final n = _states.list().length;
            return n == 0 ? 'None yet' : '$n saved';
          },
          closeFirst: false,
          onTap: _openSavedStates,
        ),
        MenuEntry.action(
          id: 'importState',
          slot: MenuSlot.backup,
          icon: Icons.file_open_outlined,
          title: 'Import a state file',
          summary: () => 'A .s47 file from a C47, an R47 or this app',
          onTap: _importState,
        ),
        MenuEntry.action(
          id: 'exportState',
          slot: MenuSlot.backup,
          icon: Icons.ios_share_outlined,
          title: 'Export the state',
          summary: () => 'As a .s47 file, for the calculator or another device',
          onTap: _exportState,
        ),
        // The AI link is a desktop feature; off until the user turns it on.
        if (_desktop)
          MenuEntry.page(
            id: 'aiLink',
            slot: MenuSlot.aiLink,
            icon: Icons.hub_outlined,
            title: 'AI link',
            summary: () => _aiLinkOn ? 'On' : 'Off',
            pageBuilder: (context, nav) => [
              SwitchListTile(
                title: const Text('AI link'),
                subtitle: Text(_mcpError ??
                    (_mcp != null
                        ? 'An AI on this computer can use the calculator at ${_mcp!.url}'
                        : 'Lets an AI on this computer (Claude…) use the calculator')),
                value: _aiLinkOn,
                onChanged: _setAiLink,
              ),
              if (_aiLinkOn && _mcp != null)
                ListTile(
                  leading: const Icon(Icons.copy),
                  title: const Text('Copy the Claude Code command'),
                  subtitle: Text(claudeAddCommand('${_mcp!.url}')),
                  onTap: () => Clipboard.setData(ClipboardData(text: claudeAddCommand('${_mcp!.url}'))),
                ),
            ],
          ),
        MenuEntry.action(
          id: 'assistant',
          slot: MenuSlot.assistant,
          icon: Icons.auto_awesome_outlined,
          title: 'Assistant',
          summary: () => 'Change the look and the settings in your own words',
          onTap: () => showAssistant(context, this),
        ),
        MenuEntry.feedback(
          () => showFeedback(
            context,
            app: c47App,
            calculator: engine.model.label,
            replies: _feedbackReplies,
            // The whole state file: what a report needs to reproduce what was seen.
            state: () {
              final text = _stateText();
              if (text == null) throw StateError('the calculator could not write it');
              return {'model': engine.model.id, 'engine': engine.version, 's47': text};
            },
          ),
        ),
        MenuEntry.about(() => showAbout(context, app: c47App)),
      ];
}
