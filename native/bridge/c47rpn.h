// SPDX-License-Identifier: GPL-3.0-only
// C47 RPN: the C interface the app (Flutter, through dart:ffi) uses to drive the C47 engine.
//
// The engine runs on a thread of its own, started by c47rpn_start. Every engine call happens on that
// thread: the functions below only queue events or read the published screen, so the app may call
// them from any thread.
#ifndef C47RPN_BRIDGE_H
#define C47RPN_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
  #define C47RPN_API __declspec(dllexport)
#else
  #define C47RPN_API __attribute__((visibility("default")))
#endif

#define C47RPN_SCREEN_WIDTH  400
#define C47RPN_SCREEN_HEIGHT 240

// Which model this library was compiled for: 46 = C47, 66 = R47 (the engine's USER_C47 / USER_R47).
C47RPN_API int c47rpn_model(void);
C47RPN_API int c47rpn_calc_model(void);

// Engine version string, e.g. "00.109.05.00b2".
C47RPN_API const char *c47rpn_version(void);

// Starts the engine thread. dataDir is a writable folder that holds the backup, saved states,
// programs and data files (the engine's working directory). factoryReset: 1 ignores the backup.
// Returns 0 on success.
C47RPN_API int c47rpn_start(const char *dataDir, int factoryReset);

// Saves the full state to the backup file and stops the engine thread. Blocks until done.
C47RPN_API void c47rpn_stop(void);

// Saves the backup now (for the app going to the background), without stopping. Blocks until done.
// 0 saved, 1 not saved because a program runs (it is not stopped for this), -1 engine not started,
// another negative value when the request could not be queued.
C47RPN_API int c47rpn_save(void);

// Stops a running program, as R/S would between two steps. Nothing when none runs.
C47RPN_API void c47rpn_interrupt(void);

// Keys. key: 0..36 for the 37 keys (top-left first, row by row), 101..106 for the six softkeys under
// the screen. button: 1 normal, 2 = also f-shift, 3 = also g-shift (the simulator's middle/right click).
C47RPN_API void c47rpn_key_down(int key, int button);
C47RPN_API void c47rpn_key_up(int key, int button);

// The screen: 400 x 240 pixels, one byte each (1 = dark pixel, 0 = background), row 0 at the top.
// c47rpn_screen_serial changes each time a new picture is published; copy the pixels when it does.
C47RPN_API uint32_t c47rpn_screen_serial(void);
// Copies the current picture into dest (400*240 bytes). Returns its serial.
C47RPN_API uint32_t c47rpn_screen_copy(uint8_t *dest);

// The glyphs on the screen picture last published: what the readable display draws.
// code: the engine's character code (fonts.h, mostly Unicode); box [x, x2) x [y, y2) in screen pixels.
#define C47RPN_FONT_STANDARD 0
#define C47RPN_FONT_NUMERIC  1
#define C47RPN_FONT_TINY     2
#define C47RPN_FONT_OTHER    3
typedef struct {
  uint16_t code;
  uint8_t  font;
  uint8_t  reverse;   // drawn light on dark
  int16_t  x, y, x2, y2;
} c47rpn_glyph_t;
// Loads a state file (.s47) as the engine's LOADST does, as if chosen in its file dialog.
// A running program is stopped first. Waits until done. 0 when loaded, -1 engine not started,
// -2 file not readable, -3 not queued, 100 + the engine's error code when it refused the file.
C47RPN_API int c47rpn_load_state(const char *path);

// Writes the whole state to [path] as the engine's SAVEST does (a .s47 file, for the DM42 or
// another copy of the app). A running program is stopped first. Waits until done. 0 when
// written, -1 engine not started, -2 not written, -3 not queued.
C47RPN_API int c47rpn_save_state(const char *path);

// The AI link. Runs [request] on the engine thread and writes its JSON reply (UTF-8) to [dest].
// Requests: "state", "registers", "variables", "program", "program <n>", "programs",
// "debug step|back|goto <line>|program <n>", "load <0|1>\n<listing>" (1 replaces the current
// program), "assemble\n<listing>" (the step bytes only). Returns the reply's full length, which
// may exceed [size] (then cut); -1 when the engine is not started, -2 when it did not answer
// within 5 seconds (a program that draws nothing is running).
C47RPN_API int c47rpn_ai(const char *request, char *dest, int size);

// How a program step of operation [op] carries its parameter: the PTP_* kind (items.c) shifted
// down to 0..15, plus 0x100 when it is one of the old 16-bit parameter forms; -1 when [op] is no
// operation. Lets the app read program steps in a state file the way findNextStep() does.
C47RPN_API int c47rpn_item_param(int op);

C47RPN_API int c47rpn_screen_glyphs(c47rpn_glyph_t *dest, int max);   // returns how many

// Text the engine put on the clipboard (copy X, copy stack...), or NULL. The app reads it when the
// serial changes, then sets it on the system clipboard.
C47RPN_API uint32_t c47rpn_clipboard_serial(void);
// Copies the text into [dest] (UTF-8, NUL-terminated) and returns its length; when that is
// [size] or more, nothing is copied (dest is "") and the call can be made again with more room.
C47RPN_API int c47rpn_clipboard_copy(char *dest, int size);

// Which keyboard legends apply: 0 normal, 1 alpha entry (AIM), 2 a function's argument (TAM).
C47RPN_API int c47rpn_keyboard_mode(void);

// 1 while the engine is busy running a program, 0 otherwise.
C47RPN_API int c47rpn_running(void);

// The legend of a key (0..36) in one layer, as UTF-8 into dest (at least 64 bytes).
// Returns the engine's item number, 0 when the key has nothing in that layer, -1 on bad arguments.
#define C47RPN_LABEL_PRIMARY  0
#define C47RPN_LABEL_F        1
#define C47RPN_LABEL_G        2
#define C47RPN_LABEL_ALPHA    3
#define C47RPN_LABEL_ALPHA_F  4
#define C47RPN_LABEL_ALPHA_G  5
#define C47RPN_LABEL_ARGUMENT 6
C47RPN_API int c47rpn_key_label(int key, int layer, char *dest, int size);

#ifdef __cplusplus
}
#endif
#endif
