// SPDX-License-Identifier: GPL-3.0-only
// The on-device assistant (as in the family's other apps): the look and the
// settings asked in plain words, with a model on the device or a model server on the computer.
// Calculator work is the AI link's, on a computer. Adapted from Classic RPN's panel.
import 'dart:io';

import 'package:assistant/assistant.dart';
import 'package:material_ui/material_ui.dart';

import 'ai_link.dart';

/// What the assistant does and how the skin is organised, for a small model, and what applies
/// on [device] (no keyboard keys on a phone).
String c47GlossaryFor(AssistantDevice? device) {
  final computer = device == null || device.computer;
  return '''
What you do: change the look (the skin), the settings, and which calculator is shown (select_calculator: c47 or r47). Calculator work is not yours: refuse politely, without calling a tool, a request to compute, press calculator keys, read the result or write, load or run a program, and reply: "I change the look and the settings; to compute or write programs, use the keys, or the AI link in the desktop version of the app."
The look, with change_skin (paths for get_skin / change_skin):
- Colours, as "#RRGGBB": colors.body (the case), colors.key (the faces of the keys), colors.softKey (the six menu keys under the screen), colors.legend (the main labels), colors.gold and colors.blue (the f and g labels), colors.fKey and colors.gKey (the shift keys' faces), colors.lcd and colors.lcdInk (the screen and its text).
- keyStyles.default.primarySize (main label size, a fraction between 0 and 1), keyStyles.default.radius (the key corner radius in pixels: more is rounder).
- Keys are numbered 0 to 36 row by row, 0 top left; F1 to F6 are the menu keys. ENTER is key 12 on both calculators. keys.<n>.primary replaces a key's main label (path "keys.12.primary", value "ENT"); keys.<n>.face gives one key its own colour (path "keys.12.face", value "#FFA500" makes only ENTER orange).
- Where the keys are and what they do cannot be changed: refuse a request to move, swap, add or remove keys, without calling a tool.
${computer ? _computerKeys : _touchOnly}
Settings, with get_settings and change_setting, not in the skin: screen ("readable" smooth type, "pixels" the calculator's own dot-matrix screen), keyboard ("faithful" or "phone", bigger keys), theme (the colour theme: change_setting theme, never change_skin), oneCalculator (C47 and R47 share their memory)${computer ? '' : ', keyClick'}.''';
}

const _computerKeys =
    'Computer-keyboard keys: change_skin with path shortcuts.<function> and a list of keys, e.g. path shortcuts.1/x, value ["k"]. <function> is a label as on the calculator, written as it is, with no quotes: 1/x, SIN, ENTER, x²; a key is a character (k, /) or a chord (ctrl+k, alt+Enter); [] removes its keys. The app runs in a window: it has no orientation and no status bar.';

const _touchOnly =
    'This device has no computer keyboard: refuse a request to assign computer keys or shortcuts, without calling a tool, and reply: "This device has no computer keyboard; keyboard keys can be set in the desktop version of the app (macOS, Windows, Linux)."';

/// The tools the on-device assistant may use: the look, the settings and the calculator shown.
/// No keys, programs or registers: those are the AI link's, on a computer.
const assistantToolNames = {
  'get_skin',
  'change_skin',
  'undo_skin_change',
  'redo_skin_change',
  'get_settings',
  'change_setting',
  'select_calculator',
};

/// The assistant for C47 RPN: the shared one, with the AI link's tools it may use, told what it
/// runs on ([device], the host's unless given).
Assistant c47Assistant(ChatModel model, AiHost host, {AssistantDevice? device}) {
  final d = device ?? host.device;
  return Assistant(
    model,
    tools: [
      for (final t in c47Tools(host, author: 'Assistant'))
        if (assistantToolNames.contains(t.name)) t,
    ],
    role: 'You edit the look and the settings of C47 RPN, an app that runs the C47 and R47 RPN '
        'calculators, for its user, and show the calculator they ask for.',
    glossary: c47GlossaryFor(d),
    device: d,
    hiddenSettings: {
      if (device == null) ...host.settingsNotHere,
      if (d.computer) 'keyClick',
    },
  );
}

/// Settings → Assistant: changes of the look and the settings asked in
/// plain words. A panel over the lower part of the screen, so the
/// calculator shows each change as it is made.
Future<void> showAssistant(BuildContext context, AiHost host) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      barrierColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (_) => _AssistantPage(host),
    );

class _AssistantPage extends StatefulWidget {
  const _AssistantPage(this.host);
  final AiHost host;

  @override
  State<_AssistantPage> createState() => _AssistantPageState();
}

class _Exchange {
  _Exchange(this.request);
  final String request;
  AssistantTurn? turn;
  Object? error;
  bool undone = false;
}

class _AssistantPageState extends State<_AssistantPage> {
  // One assistant for the life of the app: reopening the panel keeps the
  // conversation and the loaded model.
  static Assistant? _assistant;
  // The calculator screen it works on: a new one (after a change of
  // model) gets the same model, with its own tools and a new conversation.
  static AiHost? _host;
  static final List<_Exchange> _exchanges = [];
  static String _serverUrl = 'http://127.0.0.1:8080/v1/chat/completions';

  final _input = TextEditingController();
  final _scroll = ScrollController();
  String? _loading;
  int? _progress;
  String? _failure;
  bool _busy = false;
  bool _installed = false;

  static final _desktop =
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  Assistant _make(ChatModel model) {
    _host = widget.host;
    return c47Assistant(model, widget.host);
  }

  @override
  void initState() {
    super.initState();
    if (_assistant case final a? when !identical(_host, widget.host)) {
      _assistant = _make(a.model);
      _exchanges.clear();
    }
    gemmaInstalled()
        .then((i) {
          if (mounted) setState(() => _installed = i);
        })
        .catchError((Object _) {});
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _open(Future<ChatModel> Function() open, String what) async {
    setState(() {
      _loading = what;
      _progress = null;
    });
    try {
      _assistant = _make(await open());
      _failure = null;
    } on Object catch (e) {
      _failure =
          'Could not get $what: $e. Try again; a download goes on from where '
          'it stopped.';
    }
    if (mounted) setState(() => _loading = null);
  }

  Future<void> _openGemma() async {
    if (!_installed) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Download Gemma 4 E4B?'),
          content: const Text(
            'The assistant runs on this device with this model: 3.7 GB, '
            'downloaded once and kept. Use Wi-Fi.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Download'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _open(
      () => openGemma(
        onProgress: (p) => mounted ? setState(() => _progress = p) : null,
      ),
      'Gemma 4 E4B',
    );
  }

  Future<void> _openServer() async {
    final url = TextEditingController(text: _serverUrl);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('A model server on this computer'),
        content: TextField(
          controller: url,
          decoration: const InputDecoration(
            helperText:
                'An OpenAI-compatible chat address (llama-server, LM Studio, '
                'Ollama)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Use it'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    _serverUrl = url.text.trim();
    final u = Uri.tryParse(_serverUrl);
    if (u == null) return;
    await _open(() async => LocalServerModel(u), 'the server');
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    final a = _assistant;
    if (text.isEmpty || a == null || _busy) return;
    final x = _Exchange(text);
    setState(() {
      _exchanges.add(x);
      _input.clear();
      _busy = true;
    });
    try {
      x.turn = await a.ask(text);
    } on Object catch (e) {
      x.error = e;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await Future<void>.delayed(Duration.zero);
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: h * 0.45,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: const Text('Assistant'),
              subtitle: Text(
                _assistant == null
                    ? 'Ask it to change the look or a setting'
                    : 'With ${_assistant!.model.name}',
              ),
              trailing: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            Expanded(child: _assistant == null ? _choose() : _chat()),
          ],
        ),
      ),
    );
  }

  Widget _choose() => ListView(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    children: [
      if (_loading != null) ...[
        LinearProgressIndicator(
          value: _progress == null ? null : _progress! / 100,
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            _progress == null
                ? 'Preparing $_loading…'
                : 'Downloading $_loading: $_progress %',
          ),
        ),
      ] else ...[
        if (_failure != null)
          Text(
            _failure!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (onDeviceModelSupported)
          ListTile(
            leading: const Icon(Icons.memory),
            title: const Text('Gemma 4 E4B on this device'),
            subtitle: Text(
              _installed ? 'Installed' : '3.7 GB to download once',
            ),
            onTap: _openGemma,
          )
        else
          const ListTile(
            leading: Icon(Icons.memory),
            enabled: false,
            title: Text('No on-device model here'),
            subtitle: Text(
              "The on-device model isn't available on Windows on ARM; use "
              'a model server on this computer instead.',
            ),
          ),
        if (_desktop)
          ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: const Text('A model server on this computer'),
            subtitle: const Text('llama-server, LM Studio, Ollama…'),
            onTap: _openServer,
          ),
      ],
    ],
  );

  Widget _chat() => Column(
    children: [
      Expanded(
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          children: [for (final x in _exchanges) _exchange(x)],
        ),
      ),
      if (_busy) const LinearProgressIndicator(),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: TextField(
          controller: _input,
          enabled: !_busy,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _send(),
          decoration: InputDecoration(
            hintText: 'e.g. "make ENTER orange", "show the original pixels"',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              icon: const Icon(Icons.send),
              onPressed: _send,
            ),
          ),
        ),
      ),
    ],
  );

  Widget _exchange(_Exchange x) {
    final t = x.turn;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(x.request, style: theme.textTheme.titleSmall),
          if (x.error != null)
            Text(
              '${x.error}',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          if (t != null) ...[
            Text(t.reply),
            // What really changed, read from the skin and the settings.
            for (final c in t.changes)
              Text('• $c', style: theme.textTheme.bodySmall),
            if (t.changes.isEmpty)
              Text('Nothing changed.', style: theme.textTheme.bodySmall),
            if (t.changes.isNotEmpty && !x.undone)
              TextButton.icon(
                icon: const Icon(Icons.undo, size: 18),
                label: const Text('Undo'),
                onPressed: () async {
                  await _assistant!.undo(t);
                  setState(() => x.undone = true);
                },
              ),
          ],
        ],
      ),
    );
  }
}
