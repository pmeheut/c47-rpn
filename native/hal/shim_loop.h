// SPDX-License-Identifier: GPL-3.0-only
// C47 RPN: events the app queues for the engine thread (see glib_shim.c).
#ifndef C47RPN_SHIM_LOOP_H
#define C47RPN_SHIM_LOOP_H

typedef enum {
  shimKeyDown,
  shimKeyUp,
  shimSave,       // save the backup, then signal the waiter
  shimFunction    // run func(arg) on the engine thread
} shimEventKind_t;

typedef struct {
  shimEventKind_t kind;
  int             key;
  int             button;
  void          (*func)(void *arg);
  void           *arg;
} shimEvent_t;

// 0 when queued; -1 when the queue is full. Keys leave the last places free for the requests
// someone waits on (save, functions), so those are refused only when truly nothing fits.
int  shimPostEvent     (const shimEvent_t *event);
void shimDispatchEvent (const shimEvent_t *event);   // bridge/c47rpn.c, on the engine thread
void shimRequestQuit   (void);
int  shimQuitRequested (void);
void shimRunLoop       (void);
void shimResetLoop     (void);

// lcd.c: copies the engine's pixels to the published picture
void shimPublishScreen (void);

#endif
