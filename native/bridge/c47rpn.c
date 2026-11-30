// SPDX-License-Identifier: GPL-3.0-only
// C47 RPN: the bridge between the app and the C47 engine (see c47rpn.h).
//
// The startup follows main() in src/c47-gtk/c47-gtk.c of the engine release this app pins, without
// the command line, the GTK window and the batch modes; keep it in step when the engine is updated.
#include "c47.h"
#include "version.h"
#include <errno.h>
#include <pthread.h>
#include <time.h>
#include <unistd.h>
#include "c47rpn.h"
#include "glyphs.h"
#include "../hal/shim_loop.h"

// The simulator's globals the engine uses (c47-gtk.c and gtkGui.c define them there).
char                modelString[50];
bool_t              enableFunctionKeysDisplay = false;
bool_t              calcLandscape             = false;
bool_t              calcAutoLandscapePortrait = false;
GtkWidget          *screen  = NULL;
GtkWidget          *frmCalc = NULL;
int16_t             screenStride;
uint32_t           *screenData;
bool_t              screenChange;
calcKeyboard_t      calcKeyboard[43];
int                 currentBezel = 0;

static pthread_t        engineThread;
static int              engineStarted = 0;
static int              startFactoryReset = 0;
static pthread_mutex_t  publishMutex = PTHREAD_MUTEX_INITIALIZER;
static uint8_t          published[C47RPN_SCREEN_WIDTH * C47RPN_SCREEN_HEIGHT];
static volatile uint32_t publishedSerial = 0;
static char            *clipboardText = NULL;
static volatile uint32_t clipboardSerial = 0;
static pthread_mutex_t  doneMutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t   doneCond  = PTHREAD_COND_INITIALIZER;
static int              doneCount = 0;     // requests the engine has finished, in the order posted
static int              postedCount = 0;   // requests posted for someone to wait on


int c47rpn_model(void) {
  return CALCMODEL;
}


// The key arrangement in use (USER_C47, USER_DM42, USER_R47f_g...): KEYS can change it, and a
// state or backup file can bring another one, so the app colours the shift keys from this.
int c47rpn_calc_model(void) {
  return calcModel;
}


const char *c47rpn_version(void) {
  return VERSION_SHORT;
}


int c47rpn_item_param(int op) {
  if(op < 0 || op >= LAST_ITEM) {
    return -1;
  }
  return ((indexOfItems[op].status & PTP_STATUS) >> 9) | (isFunctionOldParam16((uint16_t)op) ? 0x100 : 0);
}


// ---------------------------------------------------------------- screen

void shimPublishScreen(void) {
  if(screenData == NULL) {
    return;
  }
  pthread_mutex_lock(&publishMutex);
  for(int y = 0; y < SCREEN_HEIGHT; y++) {
    const uint32_t *row = screenData + y * screenStride;
    uint8_t *out = published + y * SCREEN_WIDTH;
    for(int x = 0; x < SCREEN_WIDTH; x++) {
      out[x] = (row[x] == ON_PIXEL);
    }
  }
  c47rpnGlyphsPublish();
  publishedSerial++;
  pthread_mutex_unlock(&publishMutex);
}


int c47rpnGlyphsCopy(c47rpn_glyph_t *dest, int max);

int c47rpn_screen_glyphs(c47rpn_glyph_t *dest, int max) {
  pthread_mutex_lock(&publishMutex);
  const int n = c47rpnGlyphsCopy(dest, max);
  pthread_mutex_unlock(&publishMutex);
  return n;
}


uint32_t c47rpn_screen_serial(void) {
  return publishedSerial;
}


uint32_t c47rpn_screen_copy(uint8_t *dest) {
  pthread_mutex_lock(&publishMutex);
  memcpy(dest, published, sizeof(published));
  const uint32_t serial = publishedSerial;
  pthread_mutex_unlock(&publishMutex);
  return serial;
}


// ---------------------------------------------------------------- clipboard

GtkClipboard *gtk_clipboard_get(void *selection) {
  (void)selection;
  return (GtkClipboard *)&clipboardSerial;
}


void gtk_clipboard_clear(GtkClipboard *clipboard) {
  (void)clipboard;
}


void gtk_clipboard_set_text(GtkClipboard *clipboard, const gchar *text, gint len) {
  (void)clipboard;
  if(text == NULL || len == 0 || text[0] == 0) {
    return;                                       // the engine clears the clipboard with "" before each copy
  }
  const size_t n = (len < 0 ? strlen(text) : (size_t)len);
  char *copy = malloc(n + 1);
  memcpy(copy, text, n);
  copy[n] = 0;
  pthread_mutex_lock(&publishMutex);
  free(clipboardText);
  clipboardText = copy;
  clipboardSerial++;
  pthread_mutex_unlock(&publishMutex);
}


uint32_t c47rpn_clipboard_serial(void) {
  return clipboardSerial;
}


// Copies the clipboard text into dest under the lock (the engine may replace it at any time);
// returns its full length, so a longer text can be asked for again with a larger buffer.
int c47rpn_clipboard_copy(char *dest, int size) {
  if(dest == NULL || size < 1) {
    return -1;
  }
  pthread_mutex_lock(&publishMutex);
  const int n = clipboardText == NULL ? 0 : (int)strlen(clipboardText);
  if(n < size) {
    memcpy(dest, clipboardText == NULL ? "" : clipboardText, n + 1);
  }
  else {
    dest[0] = 0;
  }
  pthread_mutex_unlock(&publishMutex);
  return n;
}


// ---------------------------------------------------------------- events

static GdkEvent pressEvent(int button) {
  GdkEvent event;
  memset(&event, 0, sizeof(event));
  event.button.type   = GDK_BUTTON_PRESS;
  event.button.button = (guint)button;
  return event;
}


static void signalDone(void) {
  pthread_mutex_lock(&doneMutex);
  doneCount++;
  pthread_cond_broadcast(&doneCond);
  pthread_mutex_unlock(&doneMutex);
}


// The key names the GTK callbacks take: "00" to "36" for the keys, "1" to "6" for the softkeys.
static const char *keyName(int key) {
  static const char *names[] = {
    "00","01","02","03","04","05","06","07","08","09","10","11","12","13","14","15","16","17","18",
    "19","20","21","22","23","24","25","26","27","28","29","30","31","32","33","34","35","36"
  };
  static const char *softNames[] = { "1", "2", "3", "4", "5", "6" };
  if(key >= 0 && key <= 36) {
    return names[key];
  }
  if(key >= 101 && key <= 106) {
    return softNames[key - 101];
  }
  return NULL;
}


void shimDispatchEvent(const shimEvent_t *e) {
  switch(e->kind) {
    case shimKeyDown:
    case shimKeyUp: {
      const char *name = keyName(e->key);
      if(name == NULL) {
        return;
      }
      GdkEvent event = pressEvent(e->button);
      if(e->kind == shimKeyUp) {
        event.button.type = GDK_BUTTON_RELEASE;
      }
      if(e->key >= 101) {
        if(e->kind == shimKeyDown) {
          btnFnPressed(NULL, &event, (gpointer)name);
        }
        else {
          btnFnReleased(NULL, &event, (gpointer)name);
        }
      }
      else {
        if(e->kind == shimKeyDown) {
          btnPressed(NULL, &event, (gpointer)name);
        }
        else {
          btnReleased(NULL, &event, (gpointer)name);
        }
      }
      lcd_refresh();
      break;
    }
    case shimSave: {
      saveCalc();
      signalDone();
      break;
    }
    case shimFunction: {
      e->func(e->arg);
      break;
    }
  }
}


// A running program takes keys only when it draws (refresh_gui), so a loop that draws nothing could
// not be stopped. As the calculator's own firmware does between steps (runProgram, DMCP_BUILD), R/S
// and EXIT (keys 35 and 32) stop it here, and that press is not passed on; the solver and the
// integrator keep their own handling of these keys.
static int swallowedKey = -1;

static void afterInterrupt(void *arg) {
  (void)arg;
  screenUpdatingMode = SCRUPD_AUTO;
  refreshScreen(0);
}

static int interruptProgram(int always) {
  if(programRunStop != PGM_RUNNING) {
    return 0;
  }
  if(!always && (getSystemFlag(FLAG_INTING) || getSystemFlag(FLAG_SOLVING))) {
    return 0;
  }
  programRunStop = PGM_WAITING;   // read by the run loop after each step
  shimEvent_t e = { shimFunction, 0, 0, afterInterrupt, NULL };
  shimPostEvent(&e);
  return 1;
}

void c47rpn_interrupt(void) {
  interruptProgram(1);
}


void c47rpn_key_down(int key, int button) {
  if((key == 35 || key == 32) && interruptProgram(0)) {
    swallowedKey = key;
    return;
  }
  shimEvent_t e = { shimKeyDown, key, button < 1 ? 1 : button, NULL, NULL };
  shimPostEvent(&e);
}


void c47rpn_key_up(int key, int button) {
  if(key == swallowedKey) {
    swallowedKey = -1;
    return;
  }
  shimEvent_t e = { shimKeyUp, key, button < 1 ? 1 : button, NULL, NULL };
  shimPostEvent(&e);
}


// The simulator swaps its keyboard picture for alpha entry (AIM) and for a function's argument (TAM);
// the app does the same from c47rpn_keyboard_mode.
static volatile int keyboardMode = 0;

void calcModeNormalGui(void) {
  keyboardMode = 0;
}


void calcModeAimGui(void) {
  keyboardMode = 1;
}


void calcModeTamGui(void) {
  keyboardMode = 2;
}


int c47rpn_keyboard_mode(void) {
  return keyboardMode;
}


int c47rpn_running(void) {
  return programRunStop == PGM_RUNNING;
}


// ---------------------------------------------------------------- start and stop

static void startEngine(void) {
  c47MemInBlocks = 0;
  gmpMemInBytes  = 0;
  mp_set_memory_functions(allocGmp, reallocGmp, freeGmp);
  modelString[0] = 0;

  if(calcModel == USER_R47) {
    calcModel = USER_R47f_g;                       // the initial profile of an R47
  }

  // setupUI(), headless part: the engine draws into screenData through lcd_buffer.
  screenStride = SCREEN_WIDTH;
  screenData   = malloc(screenStride * SCREEN_HEIGHT * 4);
  lcd_buffer   = malloc(SCREEN_HEIGHT * (SCREEN_WIDTH / 8 + 2) + 2) + 2;
  lcd_clear_buf();

  if(startFactoryReset) {
    fnReset(CONFIRMED);
  }
  else {
    restoreCalc();
  }

  // After the restore, as main() does: a backup from the other model resets the ribbon and keys.
  bool_t resetKeys = false;
  if(CALCMODEL == USER_R47 && !isR47FAM) {
    fnRESET_MyM(ITM_RIBBON_R47);
    resetKeys = true;
  }
  if(CALCMODEL == USER_C47 && calcModel != USER_C47) {
    fnRESET_MyM(ITM_RIBBON_C47);
    resetKeys = true;
  }
  if(resetKeys) {
    fnKeysManagement(calcModel);
    fnRefreshState();
    calcModeNormal();
  }

  refreshScreen(190);

  g_timeout_add(SCREEN_REFRESH_PERIOD, refreshLcd, NULL);
  fnTimerReset();
  fnTimerConfig(TO_FG_LONG, refreshFn, TO_FG_LONG);
  fnTimerConfig(TO_CL_LONG, refreshFn, TO_CL_LONG);
  fnTimerConfig(TO_FG_TIMR, refreshFn, TO_FG_TIMR);
  fnTimerConfig(TO_FN_LONG, refreshFn, TO_FN_LONG);
  fnTimerConfig(TO_FN_EXEC, execFnTimeout, 0);
  fnTimerConfig(TO_3S_CTFF, shiftCutoff, TO_3S_CTFF);
  fnTimerConfig(TO_CL_DROP, fnTimerDummy1, TO_CL_DROP);
  fnTimerConfig(TO_TIMER_APP, execTimerApp, 0);
  fnTimerConfig(TO_ASM_ACTIVE, refreshFn, TO_ASM_ACTIVE);
  g_timeout_add(5, refreshTimer, NULL);

  if(getSystemFlag(FLAG_AUTXEQ)) {
    clearSystemFlag(FLAG_AUTXEQ);
    if(programRunStop != PGM_RUNNING) {
      screenUpdatingMode = SCRUPD_AUTO;
      runFunction(ITM_RS);
    }
    refreshScreen(191);
  }
  lcd_refresh();
  shimPublishScreen();
}


static void *engineMain(void *unused) {
  (void)unused;
  startEngine();
  signalDone();
  shimRunLoop();
  saveCalc();
  return NULL;
}


// Posts e, which signals when done, and waits for it: 0, or -1 when the queue refused it, or -2
// after timeoutMs (0: no limit). Each request has its own number, so one given up on and
// finished later cannot be taken for the next one.
static int postAndWait(const shimEvent_t *e, int timeoutMs) {
  pthread_mutex_lock(&doneMutex);
  if(shimPostEvent(e) != 0) {
    pthread_mutex_unlock(&doneMutex);
    return -1;
  }
  const int target = ++postedCount;
  struct timespec until;
  if(timeoutMs > 0) {
    clock_gettime(CLOCK_REALTIME, &until);
    until.tv_sec  += timeoutMs / 1000;
    until.tv_nsec += (long)(timeoutMs % 1000) * 1000000L;
    if(until.tv_nsec >= 1000000000L) {
      until.tv_sec++;
      until.tv_nsec -= 1000000000L;
    }
  }
  int result = 0;
  while(doneCount < target) {
    if(timeoutMs > 0) {
      if(pthread_cond_timedwait(&doneCond, &doneMutex, &until) == ETIMEDOUT && doneCount < target) {
        result = -2;
        break;
      }
    }
    else {
      pthread_cond_wait(&doneCond, &doneMutex);
    }
  }
  pthread_mutex_unlock(&doneMutex);
  return result;
}


int c47rpn_start(const char *dataDir, int factoryReset) {
  if(engineStarted) {
    return 0;
  }
  if(dataDir != NULL && chdir(dataDir) != 0) {
    return -1;
  }
  startFactoryReset = factoryReset;
  shimResetLoop();
  pthread_mutex_lock(&doneMutex);
  doneCount = postedCount = 0;
  const int target = ++postedCount;   // the start signals once
  pthread_mutex_unlock(&doneMutex);
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  pthread_attr_setstacksize(&attr, 16 * 1024 * 1024);   // the engine keeps large locals; the GTK main thread had 8 MB
  if(pthread_create(&engineThread, &attr, engineMain, NULL) != 0) {
    return -2;
  }
  engineStarted = 1;
  pthread_mutex_lock(&doneMutex);
  while(doneCount < target) {
    pthread_cond_wait(&doneCond, &doneMutex);
  }
  pthread_mutex_unlock(&doneMutex);
  return 0;
}


// Saves the backup. Not while a program runs: the app saves whenever it loses focus, which must
// neither stop the program nor wait for its end; the next save, or the stop, keeps the state.
int c47rpn_save(void) {
  if(!engineStarted) {
    return -1;
  }
  if(programRunStop == PGM_RUNNING) {
    return 1;
  }
  shimEvent_t e = { shimSave, 0, 0, NULL, NULL };
  return postAndWait(&e, 0);
}


void c47rpnChooseFile(const char *path);
int  c47rpnLastWriteOk(void);   // hal/io.c

static int loadStateError = 0;   // the engine's error code from the last state load, 0 when it loaded

static void loadStateOnEngine(void *arg) {
  (void)arg;
  lastErrorCode = ERROR_NONE;
  fnLoad(LM_STATE_LOAD);
  loadStateError = lastErrorCode;
  // A state file does not say which menu is open, so LOADST leaves the current one. Loaded
  // while the R47 showed PREF, it stayed there and EXIT no longer left it, hiding the file's own
  // menu. Back to the home menu, as after EXIT until menus close.
  fnExitAllMenus(0);
  // LOADST leaves the old stack drawn under its "Loading state file" message until the next key
  // (the user pressed one to load, on the calculator). Here nothing follows, so redraw it all now.
  screenUpdatingMode = SCRUPD_AUTO;
  refreshScreen(0);
  signalDone();
}

static void saveStateOnEngine(void *arg) {
  (void)arg;
  // A number still being typed is not in X yet, so the state lost it and its stack came back
  // half-entered (switching C47 to R47 with the state carried across, 2026-11-28). Enter it
  // first, as running SAVEST from the keyboard does.
  if(calcMode == CM_NIM) {
    closeNim();
  }
  fnSave(SM_STATE_SAVE);
  signalDone();
}

int c47rpn_save_state(const char *path) {
  if(!engineStarted || path == NULL) {
    return -1;
  }
  interruptProgram(1);   // asked for by the user (export, switching model): a running program stops
  c47rpnChooseFile(path);
  shimEvent_t e = { shimFunction, 0, 0, saveStateOnEngine, NULL };
  const int posted = postAndWait(&e, 0);
  c47rpnChooseFile(NULL);
  if(posted != 0) {
    return -3;
  }
  if(!c47rpnLastWriteOk()) {   // written, but not moved into place (io.c)
    return -2;
  }
  FILE *f = fopen(path, "rb");
  if(f == NULL) {
    return -2;
  }
  fclose(f);
  return 0;
}

int c47rpn_load_state(const char *path) {
  if(!engineStarted || path == NULL) {
    return -1;
  }
  FILE *f = fopen(path, "rb");
  if(f == NULL) {
    return -2;
  }
  fclose(f);
  interruptProgram(1);   // asked for by the user (import, switching model): a running program stops
  c47rpnChooseFile(path);
  loadStateError = 0;
  shimEvent_t e = { shimFunction, 0, 0, loadStateOnEngine, NULL };
  const int posted = postAndWait(&e, 0);
  c47rpnChooseFile(NULL);
  if(posted != 0) {
    return -3;
  }
  return loadStateError == ERROR_NONE ? 0 : 100 + loadStateError;   // 100 + the engine's error code
}


// The AI link (ai.c): run func on the engine thread and wait until it calls c47rpnAiDone().
int c47rpnEngineStarted(void) {
  return engineStarted;
}

void c47rpnAiDone(void) {
  signalDone();
}

int c47rpnRunOnEngine(void (*func)(void *arg), void *arg, int timeoutMs) {
  shimEvent_t e = { shimFunction, 0, 0, func, arg };
  return postAndWait(&e, timeoutMs);
}


void c47rpn_stop(void) {
  if(!engineStarted) {
    return;
  }
  interruptProgram(1);   // the loop ends only between programs
  shimRequestQuit();
  pthread_join(engineThread, NULL);
  engineStarted = 0;
}


// ---------------------------------------------------------------- key legends

// As the simulator's labelCaptionNormal/Aim/Tam: the engine's item names, converted to UTF-8.
int c47rpn_key_label(int key, int layer, char *dest, int size) {
  if(dest == NULL || size < 64 || key < 0 || key > 36) {
    return -1;
  }
  dest[0] = 0;
  const calcKey_t *k = (getSystemFlag(FLAG_USER) ? kbd_usr : kbd_std) + key;
  int16_t item;
  switch(layer) {
    case C47RPN_LABEL_PRIMARY:  item = k->primary;     break;
    case C47RPN_LABEL_F:        item = k->fShifted;    break;
    case C47RPN_LABEL_G:        item = k->gShifted;    break;
    case C47RPN_LABEL_ALPHA:    item = k->primaryAim;  break;
    case C47RPN_LABEL_ALPHA_F:  item = k->fShiftedAim; break;
    case C47RPN_LABEL_ALPHA_G:  item = k->gShiftedAim; break;
    case C47RPN_LABEL_ARGUMENT: item = k->primaryTam;  break;
    default: return -1;
  }
  if(item == 0) {
    return 0;
  }
  if(item < 0) {
    item = -item;
  }
  if(item >= LAST_ITEM) {
    return -1;
  }
  uint8_t utf8[64];
  stringToUtf8(indexOfItems[item].itemSoftmenuName, utf8);
  utf8[63] = 0;
  // A key assigned in USER mode to a program, a variable or a menu holds XEQ, RCL or DYNMNU and keeps
  // the name apart: the simulator shows that name instead (labelCaptionNormal), and so do we.
  const int slot = layer <= C47RPN_LABEL_ALPHA_G ? layer : -1;   // userKeyLabel's order: primary, f, g, alpha, alpha f, alpha g
  if(getSystemFlag(FLAG_USER) && slot >= 0 && userKeyLabelSize > 0
     && (strcmp((char *)utf8, "XEQ") == 0 || strcmp((char *)utf8, "RCL") == 0 || strcmp((char *)utf8, "DYNMNU") == 0)) {
    const uint8_t *name = getUserKeyLabelString(key * 6 + slot);
    if(*name != 0 && stringByteLength((const char *)name) < 32) {
      stringToUtf8((const char *)name, utf8);
      utf8[63] = 0;
    }
  }
  strncpy(dest, (const char *)utf8, (size_t)size - 1);
  dest[size - 1] = 0;
  return item;
}
