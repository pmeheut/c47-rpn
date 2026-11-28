// SPDX-License-Identifier: GPL-3.0-only
// C47 RPN: the engine thread's event loop, in place of GTK's main loop.
//
// The C47 simulator is single-threaded: GTK calls the engine for each key click and from two
// periodic timers, and a running program keeps the window alive by calling gtk_main_iteration.
// Here the engine runs on a thread of its own with the same model: the app queues events
// (c47rpn_* in bridge/c47rpn.c), and this loop hands them to the engine one at a time, between the
// timers the engine registered with g_timeout_add. gtk_main_iteration and g_main_context_iteration
// run one turn of the same loop, so a running program still sees R/S and EXIT.
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <errno.h>
#include "gtk/gtk.h"
#include "shim_loop.h"

#define MAX_TIMEOUTS 32
#define MAX_EVENTS   256

typedef struct {
  guint       id;
  guint       intervalMs;
  gint64      dueUs;
  GSourceFunc func;
  gpointer    data;
} timeout_t;

static pthread_mutex_t loopMutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t  loopCond  = PTHREAD_COND_INITIALIZER;
static timeout_t       timeouts[MAX_TIMEOUTS];
static int             timeoutCount = 0;
static guint           nextTimeoutId = 1;
static shimEvent_t     events[MAX_EVENTS];
static int             eventHead = 0, eventCount = 0;
static volatile int    quitRequested = 0;


gint64 g_get_real_time(void) {
  struct timespec ts;
  clock_gettime(CLOCK_REALTIME, &ts);
  return (gint64)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
}


gint64 g_get_monotonic_time(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (gint64)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
}


void g_usleep(gulong microseconds) {
  struct timespec ts = { (time_t)(microseconds / 1000000), (long)(microseconds % 1000000) * 1000 };
  while(nanosleep(&ts, &ts) != 0 && errno == EINTR) {
  }
}


guint g_timeout_add(guint intervalMs, GSourceFunc func, gpointer data) {
  pthread_mutex_lock(&loopMutex);
  if(timeoutCount == MAX_TIMEOUTS) {
    pthread_mutex_unlock(&loopMutex);
    return 0;
  }
  timeout_t *t = &timeouts[timeoutCount++];
  t->id         = nextTimeoutId++;
  t->intervalMs = intervalMs;
  t->dueUs      = g_get_monotonic_time() + (gint64)intervalMs * 1000;
  t->func       = func;
  t->data       = data;
  const guint id = t->id;
  pthread_cond_broadcast(&loopCond);
  pthread_mutex_unlock(&loopMutex);
  return id;
}


gboolean g_source_remove(guint id) {
  pthread_mutex_lock(&loopMutex);
  for(int i = 0; i < timeoutCount; i++) {
    if(timeouts[i].id == id) {
      timeouts[i] = timeouts[--timeoutCount];
      pthread_mutex_unlock(&loopMutex);
      return TRUE;
    }
  }
  pthread_mutex_unlock(&loopMutex);
  return FALSE;
}


GMainContext *g_main_context_default(void) {
  return NULL;
}


#define RESERVED_EVENTS 16   // the places keys leave for the requests someone waits on

int shimPostEvent(const shimEvent_t *event) {
  pthread_mutex_lock(&loopMutex);
  const int isKey = (event->kind == shimKeyDown || event->kind == shimKeyUp);
  const int room  = isKey ? MAX_EVENTS - RESERVED_EVENTS : MAX_EVENTS;
  int queued = -1;
  if(eventCount < room) {
    events[(eventHead + eventCount) % MAX_EVENTS] = *event;
    eventCount++;
    queued = 0;
  }
  pthread_cond_broadcast(&loopCond);
  pthread_mutex_unlock(&loopMutex);
  return queued;
}


void shimRequestQuit(void) {
  pthread_mutex_lock(&loopMutex);
  quitRequested = 1;
  pthread_cond_broadcast(&loopCond);
  pthread_mutex_unlock(&loopMutex);
}


int shimQuitRequested(void) {
  return quitRequested;
}


// The engine calls this for OFF (f EXIT), after saving: the desktop simulator closes then. The app
// has no OFF state to come back from, so the calculator keeps running and the next key works, as
// after ON. Stopping the loop here left the app's calculator dead until the app was restarted.
// The app stops the engine itself with shimRequestQuit().
void gtk_main_quit(void) {
}


// Runs at most one queued event or one due timer. Waits for one when mayBlock (until the next timer
// is due, or a quit). Returns TRUE when something ran.
static gboolean runOnce(gboolean mayBlock) {
  pthread_mutex_lock(&loopMutex);
  for(;;) {
    if(eventCount > 0) {
      shimEvent_t event = events[eventHead];
      eventHead = (eventHead + 1) % MAX_EVENTS;
      eventCount--;
      pthread_mutex_unlock(&loopMutex);
      shimDispatchEvent(&event);
      return TRUE;
    }

    const gint64 now = g_get_monotonic_time();
    int    dueIndex = -1;
    gint64 nextDue  = 0;
    for(int i = 0; i < timeoutCount; i++) {
      if(timeouts[i].dueUs <= now && (dueIndex < 0 || timeouts[i].dueUs < timeouts[dueIndex].dueUs)) {
        dueIndex = i;
      }
      if(nextDue == 0 || timeouts[i].dueUs < nextDue) {
        nextDue = timeouts[i].dueUs;
      }
    }
    if(dueIndex >= 0) {
      timeout_t t = timeouts[dueIndex];
      timeouts[dueIndex].dueUs = now + (gint64)t.intervalMs * 1000;
      pthread_mutex_unlock(&loopMutex);
      if(!t.func(t.data)) {
        g_source_remove(t.id);
      }
      return TRUE;
    }

    if(!mayBlock || quitRequested) {
      pthread_mutex_unlock(&loopMutex);
      return FALSE;
    }
    if(nextDue == 0) {
      pthread_cond_wait(&loopCond, &loopMutex);
    }
    else {
      // The condition waits until a real-time clock date: the due time moved onto that clock.
      const gint64 waitUs = nextDue + (g_get_real_time() - g_get_monotonic_time());
      struct timespec ts = { (time_t)(waitUs / 1000000), (long)(waitUs % 1000000) * 1000 };
      pthread_cond_timedwait(&loopCond, &loopMutex, &ts);
    }
  }
}


gboolean g_main_context_iteration(GMainContext *context, gboolean mayBlock) {
  (void)context;
  return runOnce(mayBlock);
}


gboolean gtk_events_pending(void) {
  pthread_mutex_lock(&loopMutex);
  gboolean pending = (eventCount > 0);
  if(!pending) {
    const gint64 now = g_get_monotonic_time();
    for(int i = 0; i < timeoutCount; i++) {
      if(timeouts[i].dueUs <= now) {
        pending = TRUE;
        break;
      }
    }
  }
  pthread_mutex_unlock(&loopMutex);
  return pending && !quitRequested;
}


gboolean gtk_main_iteration(void) {
  runOnce(FALSE);
  return quitRequested;
}


void shimRunLoop(void) {
  while(!quitRequested) {
    runOnce(TRUE);
  }
}


void shimResetLoop(void) {
  pthread_mutex_lock(&loopMutex);
  timeoutCount  = 0;
  eventCount    = 0;
  eventHead     = 0;
  quitRequested = 0;
  pthread_mutex_unlock(&loopMutex);
}
