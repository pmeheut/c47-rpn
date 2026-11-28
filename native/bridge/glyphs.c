// SPDX-License-Identifier: GPL-3.0-only
// C47 RPN: a list of the glyphs now on the engine's screen, for the app's readable display.
//
// Every glyph the engine draws passes through showGlyphCode; build_engine.sh compiles screen.c so that
// those calls arrive here first. A new glyph replaces the ones under it, and a cleared rectangle
// (lcd_fill_rect) removes the ones it touches, so the list follows the screen. Graphics drawn
// without glyphs (graphs, lines) are not in it; the app compares the list with the picture to see them.
#include "c47.h"
#include "c47rpn.h"
#include "glyphs.h"

uint32_t c47rpn_real_showGlyphCode(uint16_t charCode, const font_t *font, uint32_t x, uint32_t y, videoMode_t videoMode,
                                   bool_t showLeadingCols, bool_t showEndingCols, bool_t noPreClear);
extern bool_t noShow;
extern uint8_t miniC;

#define MAX_GLYPHS 2048
static c47rpn_glyph_t live[MAX_GLYPHS], published[MAX_GLYPHS];
static int liveCount = 0, publishedCount = 0;

// Covered: at least half the glyph's width and half its height lie in the rectangle. Glyphs of a
// compressed label overlap their neighbours by a column or two, and must not wipe each other out.
static int overlaps(const c47rpn_glyph_t *g, int x1, int y1, int x2, int y2) {
  const int ox = (g->x2 < x2 ? g->x2 : x2) - (g->x > x1 ? g->x : x1);
  const int oy = (g->y2 < y2 ? g->y2 : y2) - (g->y > y1 ? g->y : y1);
  return ox > 0 && oy > 0 && 2 * ox >= g->x2 - g->x && 2 * oy >= g->y2 - g->y;
}

static void removeIn(int x1, int y1, int x2, int y2) {
  int n = 0;
  for(int i = 0; i < liveCount; i++) {
    if(!overlaps(&live[i], x1, y1, x2, y2)) {
      live[n++] = live[i];
    }
  }
  liveCount = n;
}

void c47rpnGlyphsCleared(int x, int y, int dx, int dy) {
  if(x <= 0 && y <= 0 && dx >= SCREEN_WIDTH && dy >= SCREEN_HEIGHT) {
    liveCount = 0;
  }
  else {
    removeIn(x, y, x + dx, y + dy);
  }
}

static int fontId(const font_t *font) {
  if(font == &standardFont) return C47RPN_FONT_STANDARD;
  if(font == &numericFont || font == &numericFontBold) return C47RPN_FONT_NUMERIC;
  if(font == &tinyFont) return C47RPN_FONT_TINY;
  return C47RPN_FONT_OTHER;
}

uint32_t c47rpn_hook_showGlyphCode(uint16_t charCode, const font_t *font, uint32_t x, uint32_t y, videoMode_t videoMode,
                                   bool_t showLeadingCols, bool_t showEndingCols, bool_t noPreClear) {
  const uint32_t xEnd = c47rpn_real_showGlyphCode(charCode, font, x, y, videoMode, showLeadingCols, showEndingCols, noPreClear);
  if(noShow || charCode == STD_NOCHAR || xEnd <= x || font == NULL || font->numberOfGlyphs == 0) {
    return xEnd;
  }
  const glyph_t *g0 = font->glyphs;
  int height = g0->rowsAboveGlyph + g0->rowsGlyph + g0->rowsBelowGlyph;
  if(miniC) {
    height >>= 1;
  }
  c47rpn_glyph_t g = {charCode, (uint8_t)fontId(font), (uint8_t)(videoMode != vmNormal),
                      (int16_t)x, (int16_t)(int32_t)y, (int16_t)xEnd, (int16_t)((int32_t)y + height)};
  if(!noPreClear) {
    removeIn(g.x, g.y, g.x2, g.y2);
  }
  if(liveCount == MAX_GLYPHS) {                                         // should not happen: forget the oldest
    memmove(live, live + 1, sizeof(live) - sizeof(live[0]));
    liveCount--;
  }
  live[liveCount++] = g;
  return xEnd;
}

void c47rpnGlyphsPublish(void) {
  memcpy(published, live, sizeof(live[0]) * liveCount);
  publishedCount = liveCount;
}

// Called with the screen's lock held (c47rpn.c).
int c47rpnGlyphsCopy(c47rpn_glyph_t *dest, int max) {
  const int n = publishedCount < max ? publishedCount : max;
  memcpy(dest, published, sizeof(published[0]) * n);
  return n;
}
