// SPDX-License-Identifier: GPL-3.0-only
// The window reopens where it was: its frame in normal state (not maximised or full screen) is
// kept per user in $XDG_CONFIG_HOME/<application id>/window.ini, group [window], keys x, y,
// width, height. It is saved once a move or resize has been quiet for 500 ms, and on close; it
// is read back before the window is shown, fitted onto today's monitors by the family's rule
// (window_fit.h, shared with the Windows runner). The position comes back only where GTK can
// set it (X11; Wayland places windows itself), the size always.
#ifndef RUNNER_WINDOW_FRAME_H_
#define RUNNER_WINDOW_FRAME_H_

#include <gtk/gtk.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "../../windows/runner/window_fit.h"

static const int kWindowMinWidth = 320, kWindowMinHeight = 560;

static gchar* window_frame_path() {
  return g_build_filename(g_get_user_config_dir(), APPLICATION_ID, "window.ini", nullptr);
}

static void window_frame_save(GtkWindow* window) {
  GdkWindow* gdk = gtk_widget_get_window(GTK_WIDGET(window));
  if (gdk == nullptr ||
      (gdk_window_get_state(gdk) &
       (GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN | GDK_WINDOW_STATE_ICONIFIED))) {
    return;
  }
  gint x, y, w, h;
  gtk_window_get_position(window, &x, &y);
  gtk_window_get_size(window, &w, &h);
  g_autoptr(GKeyFile) file = g_key_file_new();
  g_key_file_set_integer(file, "window", "x", x);
  g_key_file_set_integer(file, "window", "y", y);
  g_key_file_set_integer(file, "window", "width", w);
  g_key_file_set_integer(file, "window", "height", h);
  g_autofree gchar* path = window_frame_path();
  g_autofree gchar* dir = g_path_get_dirname(path);
  g_mkdir_with_parents(dir, 0700);
  g_key_file_save_to_file(file, path, nullptr);
}

static guint window_frame_pending = 0;

static gboolean window_frame_save_now(gpointer window) {
  window_frame_pending = 0;
  window_frame_save(GTK_WINDOW(window));
  return G_SOURCE_REMOVE;
}

static gboolean window_frame_configured(GtkWidget* window, GdkEvent*, gpointer) {
  if (window_frame_pending != 0) g_source_remove(window_frame_pending);
  window_frame_pending = g_timeout_add(500, window_frame_save_now, window);
  return FALSE;
}

static gboolean window_frame_closing(GtkWidget* window, GdkEvent*, gpointer) {
  if (window_frame_pending != 0) {
    g_source_remove(window_frame_pending);
    window_frame_pending = 0;
  }
  window_frame_save(GTK_WINDOW(window));
  return FALSE;
}

// Sets the window's size (and position on X11) from the saved frame, else the given default,
// and keeps the frame from then on. Call before the window is shown.
static void window_frame_restore(GtkWindow* window, int default_width, int default_height) {
  int width = default_width, height = default_height;
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  WindowFitRect areas[16];
  int count = 0;
  for (int i = 0; i < gdk_display_get_n_monitors(display) && count < 16; i++) {
    GdkRectangle a;
    gdk_monitor_get_workarea(gdk_display_get_monitor(display, i), &a);
    areas[count++] = {a.x, a.y, a.width, a.height};
  }
  WindowFitRect r;
  bool placed = false;
  g_autoptr(GKeyFile) file = g_key_file_new();
  g_autofree gchar* path = window_frame_path();
  if (g_key_file_load_from_file(file, path, G_KEY_FILE_NONE, nullptr)) {
    WindowFitRect saved = {g_key_file_get_integer(file, "window", "x", nullptr),
                           g_key_file_get_integer(file, "window", "y", nullptr),
                           g_key_file_get_integer(file, "window", "width", nullptr),
                           g_key_file_get_integer(file, "window", "height", nullptr)};
    if (WindowFit(saved, areas, count, kWindowMinWidth, kWindowMinHeight, &r)) {
      width = r.w;
      height = r.h;
#ifdef GDK_WINDOWING_X11
      if (GDK_IS_X11_DISPLAY(display)) gtk_window_move(window, r.x, r.y);
#endif
      placed = true;
    }
  }
  // Nothing saved (or no longer on a screen): the default size, kept within the first screen.
  if (!placed && count > 0) {
    const WindowFitRect fallback = {areas[0].x, areas[0].y, width, height};
    if (WindowFit(fallback, areas, 1, kWindowMinWidth, kWindowMinHeight, &r)) {
      width = r.w;
      height = r.h;
    }
  }
  gtk_window_set_default_size(window, width, height);
  g_signal_connect(window, "configure-event", G_CALLBACK(window_frame_configured), nullptr);
  g_signal_connect(window, "delete-event", G_CALLBACK(window_frame_closing), nullptr);
}

#endif  // RUNNER_WINDOW_FRAME_H_
