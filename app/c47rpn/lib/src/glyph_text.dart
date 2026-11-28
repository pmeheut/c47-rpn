// SPDX-License-Identifier: GPL-3.0-only
// The engine's character codes as text to draw in a normal font.
import 'glyph_table.dart';

/// The text for one engine character code (as showGlyphCode receives it).
String glyphText(int code) {
  if (code < 0x80) return code < 0x20 ? '' : String.fromCharCode(code);
  return glyphTable[code] ?? String.fromCharCode(code & 0x7fff);
}

/// An engine string already converted to Unicode by the engine (stringToUtf8), made drawable.
String engineToText(String s) {
  final out = StringBuffer();
  for (final r in s.runes) {
    out.write(r < 0x80 ? String.fromCharCode(r) : glyphText(r | 0x8000));
  }
  return out.toString();
}
