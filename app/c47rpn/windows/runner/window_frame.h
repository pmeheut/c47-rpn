// SPDX-License-Identifier: GPL-3.0-only
// The window reopens where it was: its frame in normal state (not maximised or minimised) is
// kept per user in HKCU\Software\pmeheut\<app>, value "WindowRect" = "x y w h" in physical
// pixels (h without the menu bar, which rpn_menu_bar adds back after launch), saved when a
// move or resize ends and on close (flutter_window.cpp), read back before
// the window is created (win32_window.cpp), so that it is created on the right monitor at that
// monitor's DPI. With nothing usable saved, the default frame is kept on the screen the same
// way. The same pattern in all the family's apps; only kWindowFrameKey differs.
#ifndef RUNNER_WINDOW_FRAME_H_
#define RUNNER_WINDOW_FRAME_H_

#include <flutter_windows.h>
#include <windows.h>

#include <cwchar>

#include "window_fit.h"

static const wchar_t kWindowFrameKey[] = L"Software\\pmeheut\\C47 RPN";
static const wchar_t kWindowFrameValue[] = L"WindowRect";

inline void SaveWindowFrame(HWND window) {
  if (window == nullptr || IsIconic(window) || IsZoomed(window)) return;
  RECT r, client, frame = {};
  if (!GetWindowRect(window, &r) || !GetClientRect(window, &client)) return;
  // The height without the menu bar: Common's rpn_menu_bar adds the bar's height once after
  // launch (MenuBarPlugin::Grow), so a height saved with it would grow at every start.
  AdjustWindowRectExForDpi(&frame, static_cast<DWORD>(GetWindowLongPtr(window, GWL_STYLE)), FALSE,
                           static_cast<DWORD>(GetWindowLongPtr(window, GWL_EXSTYLE)),
                           GetDpiForWindow(window));
  const LONG height = (client.bottom - client.top) + (frame.bottom - frame.top);
  wchar_t text[64];
  swprintf_s(text, 64, L"%ld %ld %ld %ld", r.left, r.top, r.right - r.left, height);
  RegSetKeyValueW(HKEY_CURRENT_USER, kWindowFrameKey, kWindowFrameValue, REG_SZ, text,
                  static_cast<DWORD>((wcslen(text) + 1) * sizeof(wchar_t)));
}

struct WorkAreas {
  WindowFitRect rects[16];
  int count = 0;
};

inline BOOL CALLBACK AddWorkArea(HMONITOR monitor, HDC, LPRECT, LPARAM list) {
  auto areas = reinterpret_cast<WorkAreas*>(list);
  MONITORINFO info = {sizeof(info)};
  if (areas->count < 16 && GetMonitorInfo(monitor, &info)) {
    const RECT& w = info.rcWork;
    // The saved height leaves out the menu bar, which rpn_menu_bar adds after launch: the
    // frame is fitted into the work area less one bar's height, so that it still fits then.
    const LONG bar = GetSystemMetricsForDpi(SM_CYMENU, FlutterDesktopGetDpiForMonitor(monitor));
    areas->rects[areas->count++] = {w.left, w.top, w.right - w.left, w.bottom - w.top - bar};
  }
  return TRUE;
}

// A frame fitted onto today's monitors (window_fit.h); false when it overlaps none.
inline bool FitWindowFrame(WindowFitRect frame, DWORD style, RECT* out) {
  WorkAreas areas;
  EnumDisplayMonitors(nullptr, nullptr, AddWorkArea, reinterpret_cast<LPARAM>(&areas));

  // The minimum is 320 x 560 logical pixels of client area (WM_GETMINMAXINFO), plus the frame.
  RECT probe = {frame.x, frame.y, frame.x + frame.w, frame.y + frame.h};
  const UINT dpi = FlutterDesktopGetDpiForMonitor(MonitorFromRect(&probe, MONITOR_DEFAULTTONEAREST));
  RECT least = {0, 0, MulDiv(320, dpi, 96), MulDiv(560, dpi, 96)};
  AdjustWindowRectExForDpi(&least, style, FALSE, 0, dpi);

  WindowFitRect r;
  if (!WindowFit(frame, areas.rects, areas.count, least.right - least.left, least.bottom - least.top, &r)) {
    return false;
  }
  *out = {r.x, r.y, r.x + r.w, r.y + r.h};
  return true;
}

// Where the window opens: *frame holds the default on entry, and the saved frame fitted onto
// today's monitors on return, else the default fitted the same way (a small screen).
inline void PlaceWindowFrame(DWORD style, RECT* frame) {
  wchar_t text[64];
  DWORD size = sizeof(text);
  WindowFitRect saved;
  if (RegGetValueW(HKEY_CURRENT_USER, kWindowFrameKey, kWindowFrameValue, RRF_RT_REG_SZ,
                   nullptr, text, &size) == ERROR_SUCCESS &&
      swscanf_s(text, L"%ld %ld %ld %ld", &saved.x, &saved.y, &saved.w, &saved.h) == 4 &&
      FitWindowFrame(saved, style, frame)) {
    return;
  }
  const WindowFitRect fallback = {frame->left, frame->top, frame->right - frame->left,
                                  frame->bottom - frame->top};
  FitWindowFrame(fallback, style, frame);
}

#endif  // RUNNER_WINDOW_FRAME_H_
