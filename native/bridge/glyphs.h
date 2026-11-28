// SPDX-License-Identifier: GPL-3.0-only
// C47 RPN: the text on the engine's screen, kept as it is drawn (see glyphs.c).
#pragma once
#include <stdint.h>

void c47rpnGlyphsCleared(int x, int y, int dx, int dy);   // lcd_fill_rect: what lay there is gone
void c47rpnGlyphsPublish(void);                           // with the screen picture, under its lock
