// SPDX-License-Identifier: GPL-3.0-only
// State files (.s47, the engine's SAVEST/LOADST format): import from and export to other apps,
// the DM42 (through a computer) or another copy of C47 RPN.
import 'dart:convert';
import 'dart:io' show File;
import 'dart:ui' show Rect;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

class StateFiles {
  /// Phones have no type for .s47, so the picker shows every file and the content is checked.
  static const _types = [
    XTypeGroup(label: 'C47 state files', extensions: ['s47']),
  ];
  static const _anyFile = [XTypeGroup(label: 'All files')];

  /// A state file is about 50 KB; refuse anything far bigger.
  static const maxBytes = 4000000;

  static bool get _desktop =>
      !kIsWeb && const {TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux}.contains(defaultTargetPlatform);

  /// The engine writes this first line in every state file.
  static bool isState(String text) => text.startsWith('SAVE_FILE_REVISION');

  static String fileName(String model, DateTime now) =>
      '$model-${now.year}-${_two(now.month)}-${_two(now.day)}.s47';
  static String _two(int n) => n.toString().padLeft(2, '0');

  /// Asks for a file; its text, or null when none was chosen. Throws FormatException when the
  /// file is too large or not a state file. Tests set [picker].
  static Future<String?> pick() => picker();

  @visibleForTesting
  static Future<String?> Function() picker = _pick;

  static Future<String?> _pick() async {
    final f = await openFile(acceptedTypeGroups: _desktop ? _types : _anyFile);
    if (f == null) return null;
    if (await f.length() > maxBytes) throw const FormatException('too large');
    final text = latin1.decode(await f.readAsBytes());
    if (!isState(text)) throw const FormatException('not a state file');
    return text;
  }

  /// Saves to a file (desktop) or opens the share sheet (phones: Files, Drive, mail…).
  static Future<void> export(String text, String name, Rect? origin) async {
    final bytes = Uint8List.fromList(latin1.encode(text));
    if (_desktop) {
      final where = await getSaveLocation(suggestedName: name, acceptedTypeGroups: _types);
      if (where != null) await File(where.path).writeAsBytes(bytes);
      return;
    }
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'application/octet-stream', name: name)],
      fileNameOverrides: [name],
      sharePositionOrigin: origin,
    ));
  }
}
