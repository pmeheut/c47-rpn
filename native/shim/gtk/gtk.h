// SPDX-License-Identifier: GPL-3.0-only
// C47 RPN: a stand-in for the few GLib/GTK/cairo names the C47 engine uses in a PC_BUILD,
// so the engine compiles unchanged without GTK on iOS, Android, macOS, Windows and Linux.
// Nothing here draws: the app (Flutter) draws the screen from the engine's pixel buffer.
#ifndef C47RPN_GTK_SHIM_H
#define C47RPN_GTK_SHIM_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef int            gboolean;
typedef int            gint;
typedef unsigned int   guint;
typedef unsigned long  gulong;
typedef int64_t        gint64;
typedef uint16_t       guint16;
typedef char           gchar;
typedef void          *gpointer;
typedef ptrdiff_t      gssize;
typedef gboolean     (*GSourceFunc)(gpointer data);

#ifndef TRUE
  #define TRUE  1
  #define FALSE 0
#endif
#define G_USEC_PER_SEC     1000000
#define G_SOURCE_REMOVE    FALSE
#define G_SOURCE_CONTINUE  TRUE
#define G_PRIORITY_LOW     300

typedef struct _GtkWidget    GtkWidget;
typedef struct _GtkClipboard GtkClipboard;
typedef struct _GMainContext GMainContext;
typedef struct _GdkPixbuf    GdkPixbuf;

typedef enum {
  GDK_NOTHING = -1, GDK_BUTTON_PRESS = 4, GDK_DOUBLE_BUTTON_PRESS = 5, GDK_TRIPLE_BUTTON_PRESS = 6, GDK_BUTTON_RELEASE = 7
} GdkEventType;

typedef struct { GdkEventType type; guint keyval; guint state; guint hardware_keycode; } GdkEventKey;
typedef struct { GdkEventType type; double x, y; guint state; guint button; } GdkEventButton;
typedef union _GdkEvent { GdkEventType type; GdkEventKey key; GdkEventButton button; } GdkEvent;

#define GDK_KEY_Left  0xff51
#define GDK_KEY_Up    0xff52
#define GDK_KEY_Right 0xff53
#define GDK_KEY_Down  0xff54
#define GDK_SELECTION_CLIPBOARD ((void *)69)

// cairo: only drawScreen in screen.c names these; the app never calls it.
typedef struct _cairo         cairo_t;
typedef struct _cairo_surface cairo_surface_t;
typedef enum { CAIRO_FORMAT_RGB24 = 1 } cairo_format_t;
static inline cairo_surface_t *cairo_image_surface_create_for_data(unsigned char *d, cairo_format_t f, int w, int h, int s) { (void)d; (void)f; (void)w; (void)h; (void)s; return NULL; }
static inline void cairo_scale(cairo_t *cr, double x, double y) { (void)cr; (void)x; (void)y; }
static inline void cairo_set_source_surface(cairo_t *cr, cairo_surface_t *s, double x, double y) { (void)cr; (void)s; (void)x; (void)y; }
static inline void cairo_surface_mark_dirty(cairo_surface_t *s) { (void)s; }
static inline void cairo_paint(cairo_t *cr) { (void)cr; }
static inline void cairo_surface_destroy(cairo_surface_t *s) { (void)s; }
typedef struct _cairo_pattern cairo_pattern_t;
typedef enum { CAIRO_FILTER_FAST = 0 } cairo_filter_t;
static inline cairo_pattern_t *cairo_get_source(cairo_t *cr) { (void)cr; return NULL; }
static inline void cairo_pattern_set_filter(cairo_pattern_t *p, cairo_filter_t f) { (void)p; (void)f; }

// Time and the calculator thread's tiny event loop, in native/hal/glib_shim.c.
gint64   g_get_real_time(void);
gint64   g_get_monotonic_time(void);
void     g_usleep(gulong microseconds);
guint    g_timeout_add(guint intervalMs, GSourceFunc func, gpointer data);
gboolean g_source_remove(guint id);
GMainContext *g_main_context_default(void);
gboolean g_main_context_iteration(GMainContext *context, gboolean mayBlock);
gboolean gtk_events_pending(void);
gboolean gtk_main_iteration(void);
void     gtk_main_quit(void);

// The clipboard goes to the app (c47rpn_bridge.h), images are dropped for now.
GtkClipboard *gtk_clipboard_get(void *selection);
void     gtk_clipboard_clear(GtkClipboard *clipboard);
void     gtk_clipboard_set_text(GtkClipboard *clipboard, const gchar *text, gint len);
static inline void gtk_clipboard_set_image(GtkClipboard *c, GdkPixbuf *p) { (void)c; (void)p; }
static inline GdkPixbuf *gdk_pixbuf_get_from_surface(cairo_surface_t *s, gint x, gint y, gint w, gint h) { (void)s; (void)x; (void)y; (void)w; (void)h; return NULL; }

#ifdef __cplusplus
}
#endif
#endif
