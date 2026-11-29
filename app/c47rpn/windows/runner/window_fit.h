// SPDX-License-Identifier: GPL-3.0-only
// Where a saved window frame may reopen: the family's rule, shared by the Windows and Linux
// runners (the macOS runner has the same rule in Swift, WindowShape.fit). Plain C, no system
// headers, so a test can compile it anywhere.
//
// The work area (screen minus menu bar, dock, taskbar) that overlaps the saved frame the most
// is chosen; if none overlaps, the frame is not used and the window opens at its default. The
// size is kept between the minimum and that area, and the window is moved fully inside it.
#ifndef RUNNER_WINDOW_FIT_H_
#define RUNNER_WINDOW_FIT_H_

typedef struct {
  long x, y, w, h;
} WindowFitRect;

static inline long WindowFitOverlap(long a, long al, long b, long bl) {
  long lo = a > b ? a : b;
  long hi = a + al < b + bl ? a + al : b + bl;
  return hi > lo ? hi - lo : 0;
}

// Returns 1 and sets *out when the saved frame can be used, 0 for the default frame.
static inline int WindowFit(WindowFitRect saved, const WindowFitRect* areas, int count, long min_w,
                     long min_h, WindowFitRect* out) {
  if (saved.w <= 0 || saved.h <= 0) return 0;
  int best = -1;
  double best_area = 0;
  for (int i = 0; i < count; i++) {
    double o = (double)WindowFitOverlap(saved.x, saved.w, areas[i].x, areas[i].w) *
               (double)WindowFitOverlap(saved.y, saved.h, areas[i].y, areas[i].h);
    if (o > best_area) {
      best_area = o;
      best = i;
    }
  }
  if (best < 0) return 0;
  const WindowFitRect a = areas[best];
  WindowFitRect r = saved;
  if (r.w > a.w) r.w = a.w;
  if (r.h > a.h) r.h = a.h;
  if (r.w < min_w) r.w = min_w;
  if (r.h < min_h) r.h = min_h;
  if (r.x + r.w > a.x + a.w) r.x = a.x + a.w - r.w;
  if (r.y + r.h > a.y + a.h) r.y = a.y + a.h - r.h;
  if (r.x < a.x) r.x = a.x;
  if (r.y < a.y) r.y = a.y;
  *out = r;
  return 1;
}

#endif  // RUNNER_WINDOW_FIT_H_
