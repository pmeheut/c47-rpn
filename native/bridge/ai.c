// SPDX-License-Identifier: GPL-3.0-only
// C47 RPN: what the AI link reads from the engine and the programs it loads (c47rpn.h, "AI link").
//
// Everything here runs on the engine thread (c47rpn_ai posts it there and waits), so it may use the
// engine's globals and its tmpString like any engine function. Replies are JSON, in UTF-8.
//
// Programs travel as text, one step per line, in the engine's own wording: the XPORTP listing
// (decodeOneStep_XPORT). The engine has no reader for that text, so loading assembles each line
// into the step bytes the engine itself stores (the inverse of programming/decode.c), writes them
// as a .p47 file and loads it with the engine's own READP, which screens the file first. The
// loaded program is then listed back and assembled again; any difference and it is removed again.
#include "c47.h"
#include <unistd.h>
#include <pthread.h>
#include <sys/stat.h>
#ifdef _WIN32
#include <direct.h>
#endif
#include "c47rpn.h"
#include "../hal/shim_loop.h"

void copyRegisterToClipboardString(calcRegister_t regist, char *clipboardString, bool_t forPrinter);  // screen.c
void c47rpnChooseFile(const char *path);                                                              // hal/io.c
extern const char supDigit[24];                                                                       // decode.c
int  c47rpnEngineStarted(void);                                                                       // c47rpn.c
void c47rpnAiDone(void);
int  c47rpnRunOnEngine(void (*func)(void *arg), void *arg, int timeoutMs);

// ---------------------------------------------------------------- output

typedef struct {
  char *buf;
  int   size, len;
} out_t;

static void outRaw(out_t *o, const char *s, int n) {
  for(int i = 0; i < n; i++) {
    if(o->len < o->size - 1) {
      o->buf[o->len] = s[i];
    }
    o->len++;
  }
  if(o->size > 0) {
    o->buf[o->len < o->size - 1 ? o->len : o->size - 1] = 0;
  }
}

static void outS(out_t *o, const char *s) {
  outRaw(o, s, (int)strlen(s));
}

static void outF(out_t *o, const char *fmt, ...) {
  char tmp[256];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(tmp, sizeof(tmp), fmt, ap);
  va_end(ap);
  outS(o, tmp);
}

// A JSON string from UTF-8 text.
static void outJ(out_t *o, const char *utf8) {
  outRaw(o, "\"", 1);
  for(const unsigned char *p = (const unsigned char *)utf8; *p; p++) {
    if(*p == '"' || *p == '\\') {
      char e[2] = { '\\', (char)*p };
      outRaw(o, e, 2);
    }
    else if(*p == '\n') {
      outRaw(o, "\\n", 2);
    }
    else if(*p < 0x20) {
      outF(o, "\\u%04x", *p);
    }
    else {
      outRaw(o, (const char *)p, 1);
    }
  }
  outRaw(o, "\"", 1);
}

// A JSON string from text in the engine's own character set.
static void outE(out_t *o, const char *engineText) {
  static char utf8[TMP_STR_LENGTH * 2];
  stringToUtf8(engineText, (uint8_t *)utf8);
  outJ(o, utf8);
}

static char *clip = NULL;   // CLIPSTR (30000) bytes, for copyRegisterToClipboardString

static void outRegister(out_t *o, calcRegister_t r) {
  // The engine writes a matrix element by element with no bound on its buffer: only matrices
  // whose text surely fits go through it (an element takes at most about 50 bytes, 110 complex).
  const uint32_t type = getRegisterDataType(r);
  if(type == dtReal34Matrix || type == dtComplex34Matrix) {
    const matrixHeader_t *m = REGISTER_MATRIX_HEADER(r);
    const uint32_t elements = (uint32_t)m->matrixRows * m->matrixColumns;
    if(elements > (type == dtReal34Matrix ? 500u : 250u)) {
      char text[96];
      snprintf(text, sizeof(text), "[%ux%u matrix: too large to list]", (unsigned)m->matrixRows, (unsigned)m->matrixColumns);
      outJ(o, text);
      return;
    }
  }
  if(clip == NULL) {
    clip = malloc(30000);
    if(clip == NULL) {
      outS(o, "null");
      return;
    }
  }
  copyRegisterToClipboardString(r, clip, false);   // already UTF-8
  outJ(o, clip);
}

static const char *typeName(calcRegister_t r) {
  switch(getRegisterDataType(r)) {
    case dtLongInteger:     return "long integer";
    case dtReal34:          return "real";
    case dtComplex34:       return "complex";
    case dtTime:            return "time";
    case dtDate:            return "date";
    case dtString:          return "string";
    case dtReal34Matrix:    return "real matrix";
    case dtComplex34Matrix: return "complex matrix";
    case dtShortInteger:    return "short integer";
    case dtConfig:          return "configuration";
    default:                return "?";
  }
}

static bool_t isZeroReal(calcRegister_t r) {
  return getRegisterDataType(r) == dtReal34 && real34IsZero(REGISTER_REAL34_DATA(r)) && !real34IsNegative(REGISTER_REAL34_DATA(r));
}

// ---------------------------------------------------------------- state

static const char *letterName(calcRegister_t r) {
  static const char *names[] = { "X", "Y", "Z", "T", "A", "B", "C", "D", "L", "I", "J", "K" };
  return names[r - REGISTER_X];
}

static void outState(out_t *o) {
  outS(o, "{\"mode\":");
  outJ(o, programRunStop == PGM_RUNNING ? "running" : calcMode == CM_PEM ? "program" : "run");
  outS(o, ",\"stack\":{");
  const calcRegister_t top = getStackTop();
  for(calcRegister_t r = REGISTER_X; r <= top; r++) {
    outF(o, "\"%s\":", letterName(r));
    outRegister(o, r);
    outS(o, ",");
  }
  outS(o, "\"LASTX\":");
  outRegister(o, REGISTER_L);
  outS(o, "},\"types\":{");
  for(calcRegister_t r = REGISTER_X; r <= top; r++) {
    outF(o, "%s\"%s\":", r == REGISTER_X ? "" : ",", letterName(r));
    outJ(o, typeName(r));
  }
  outS(o, "},\"stackDepth\":");
  outF(o, "%d", top == REGISTER_D ? 8 : 4);
  static const char *formats[] = { "ALL", "FIX", "SCI", "ENG" };
  outF(o, ",\"format\":\"%s %u\"", displayFormat <= DF_ENG ? formats[displayFormat] : "?", displayFormatDigits);
  const char *angle = "?";
  switch(currentAngularMode) {
    case amRadian: angle = "RAD";  break;
    case amGrad:   angle = "GRAD"; break;
    case amDegree: angle = "DEG";  break;
    case amDMS:    angle = "D.MS"; break;
    case amMultPi: angle = "MULπ"; break;
    default:                       break;
  }
  outS(o, ",\"angle\":");
  outJ(o, angle);
  outS(o, ",\"annunciators\":[");
  int n = 0;
  #define ANN(cond, text) if(cond) { outS(o, n++ ? ",\"" text "\"" : "\"" text "\""); }
  ANN(shiftF, "f")
  ANN(shiftG, "g")
  ANN(calcMode == CM_AIM, "alpha")
  ANN(calcMode == CM_NIM, "number entry")
  ANN(calcMode == CM_PEM, "program")
  ANN(programRunStop == PGM_RUNNING, "running")
  ANN(getSystemFlag(FLAG_POLAR), "polar")
  ANN(getSystemFlag(FLAG_SSIZE8), "stack 8")
  #undef ANN
  outS(o, "]");
  if(lastErrorCode != 0) {
    outS(o, ",\"error\":");
    outE(o, errorMessageOf(lastErrorCode));
  }
  else {
    outS(o, ",\"error\":null");
  }
  outF(o, ",\"programLines\":%u,\"line\":%u,\"program\":%u,\"programs\":%u}",
       getNumberOfSteps(), currentLocalStepNumber, currentProgramNumber, numberOfPrograms);
}

static void outRegisters(out_t *o) {
  outS(o, "{\"registers\":{");
  int n = 0;
  for(calcRegister_t r = 0; r < 100; r++) {
    if(!isZeroReal(r)) {
      outF(o, "%s\"R%02d\":", n++ ? "," : "", r);
      outRegister(o, r);
    }
  }
  for(calcRegister_t r = REGISTER_I; r <= REGISTER_K; r++) {   // I, J, K: always shown
    outF(o, "%s\"%s\":", n++ ? "," : "", letterName(r));
    outRegister(o, r);
  }
  for(int r = 0; r < currentNumberOfLocalRegisters; r++) {
    outF(o, ",\"R.%02d\":", r);
    outRegister(o, FIRST_LOCAL_REGISTER + r);
  }
  outS(o, "},\"flagsSet\":[");
  n = 0;
  for(int f = 0; f < NUMBER_OF_GLOBAL_FLAGS; f++) {
    if(getFlag(f)) {
      if(f < FLAG_X) {
        outF(o, "%s\"%02d\"", n++ ? "," : "", f);
      }
      else {
        outF(o, "%s\"%c\"", n++ ? "," : "", registerFlagLetters[f - FLAG_X]);
      }
    }
  }
  outS(o, "]}");
}

static void outVariables(out_t *o) {
  outS(o, "{\"variables\":{");
  for(int i = 0; i < numberOfNamedVariables; i++) {
    char name[20];
    const uint8_t len = allNamedVariables[i].variableName[0];
    xcopy(name, allNamedVariables[i].variableName + 1, len < 15 ? len : 15);
    name[len < 15 ? len : 15] = 0;
    if(i) {
      outS(o, ",");
    }
    outE(o, name);
    outS(o, ":");
    outRegister(o, FIRST_NAMED_VARIABLE + i);
  }
  outS(o, "}}");
}

// ---------------------------------------------------------------- programs

static bool_t isEndOfMemory(const uint8_t *step) {
  return step[0] == 255 && step[1] == 255;
}

// The steps of program [number] (1-based): lines, codes and the listing.
static void outProgram(out_t *o, uint16_t number) {
  uint8_t *step = programList[number - 1].instructionPointer;
  uint8_t *end  = number < numberOfPrograms ? programList[number].instructionPointer : firstFreeProgramByte;
  outS(o, "{\"lines\":[");
  int line = 0;
  while(step < end && !isEndOfMemory(step)) {
    uint8_t *next = findNextStep(step);
    decodeOneStep_XPORT(step);
    outF(o, "%s{\"line\":%d,\"codes\":\"", line ? "," : "", line + 1);
    for(uint8_t *b = step; b < next && b < step + 64; b++) {
      outF(o, "%s%u", b == step ? "" : " ", *b);
    }
    outS(o, "\",\"step\":");
    outE(o, tmpString);
    outS(o, "}");
    line++;
    if(next <= step) {
      break;
    }
    step = next;
  }
  outF(o, "],\"program\":%u,\"programs\":%u,\"current\":%u}", number, numberOfPrograms,
       number == currentProgramNumber ? currentLocalStepNumber : 0);
}

// The programs in memory: number and first label.
static void outCatalog(out_t *o) {
  outS(o, "{\"programs\":[");
  for(int i = 0; i < numberOfPrograms; i++) {
    uint8_t *step = programList[i].instructionPointer;
    if(isEndOfMemory(step)) {
      break;
    }
    decodeOneStep_XPORT(step);
    outF(o, "%s{\"program\":%d,\"first\":", i ? "," : "", i + 1);
    outE(o, tmpString);
    outS(o, "}");
  }
  outF(o, "],\"current\":%u}", currentProgramNumber);
}

// ---------------------------------------------------------------- the assembler

// A program step being built.
typedef struct {
  uint8_t b[300];
  int     n;
  bool_t  tooLong;   // a byte did not fit, or a name or text over 255 bytes
} stepBytes_t;

static void put1(stepBytes_t *s, int v) {
  if(s->n < (int)sizeof(s->b)) {
    s->b[s->n++] = (uint8_t)v;
  }
  else {
    s->tooLong = true;
  }
}

static void putOp(stepBytes_t *s, int op) {
  if(op < 128) {
    put1(s, op);
  }
  else {
    put1(s, (op >> 8) | 0x80);
    put1(s, op & 0xff);
  }
}

static void putName(stepBytes_t *s, const char *name, int len) {
  if(len > 255) {
    s->tooLong = true;
    len = 255;
  }
  put1(s, len);
  for(int i = 0; i < len; i++) {
    put1(s, name[i]);
  }
}

static bool_t eat(const char **p, const char *tok) {
  const size_t n = strlen(tok);
  if(strncmp(*p, tok, n) == 0) {
    *p += n;
    return true;
  }
  return false;
}

static void skipSpaces(const char **p) {
  while(**p == ' ') {
    (*p)++;
  }
}

// Digits, all of the rest: "07" -> 7. False when there is anything else.
static bool_t wholeNumber(const char *p, int *value) {
  if(*p < '0' || *p > '9') {
    return false;
  }
  int v = 0;
  for(; *p >= '0' && *p <= '9'; p++) {
    v = v * 10 + (*p - '0');
    if(v > 100000) {
      return false;
    }
  }
  if(*p != 0) {
    return false;
  }
  *value = v;
  return true;
}

// 'name' or ‘name’ (the engine's quotes): its bytes and length. False if p is not one, or
// anything follows it.
static bool_t quoted(const char *p, const char **name, int *len) {
  const char *close;
  if(eat(&p, STD_LEFT_SINGLE_QUOTE)) {
    close = STD_RIGHT_SINGLE_QUOTE;
  }
  else if(eat(&p, "'")) {
    close = "'";
  }
  else if(eat(&p, "\"")) {
    close = "\"";
  }
  else {
    return false;
  }
  const size_t cl = strlen(close);
  const size_t n = strlen(p);
  if(n < cl || strcmp(p + n - cl, close) != 0) {
    return false;
  }
  *name = p;
  *len = (int)(n - cl);
  return *len > 0 && *len < 256;
}

static char error[200];

static bool_t fail(const char *why) {
  snprintf(error, sizeof(error), "%s", why);
  return false;
}

// A register: 00..99, a letter (X..K, M..W), .00..98, or 'name' when [named]. -> the KS code byte(s).
static bool_t registerParam(stepBytes_t *s, const char *p, bool_t named) {
  int v;
  if(wholeNumber(p, &v)) {
    if(v > 99) {
      return fail("register numbers go from 00 to 99");
    }
    put1(s, v);
    return true;
  }
  if(p[0] == '.' && wholeNumber(p + 1, &v)) {
    if(v > 98) {
      return fail("local registers go from .00 to .98");
    }
    put1(s, FIRST_LOCAL_REGISTER_IN_KS_CODE + v);
    return true;
  }
  for(int k = 0; k <= REGISTER_K_IN_KS_CODE - REGISTER_X_IN_KS_CODE; k++) {
    if(strcmp(p, indexOfItems[ITM_REG_X + k].itemSoftmenuName) == 0) {
      put1(s, REGISTER_X_IN_KS_CODE + k);
      return true;
    }
  }
  for(int k = 0; k <= REGISTER_W_IN_KS_CODE - REGISTER_M_IN_KS_CODE; k++) {
    if(strcmp(p, indexOfItems[ITM_REG_M + k].itemSoftmenuName) == 0) {
      put1(s, REGISTER_M_IN_KS_CODE + k);
      return true;
    }
  }
  const char *name;
  int len;
  if(named && quoted(p, &name, &len)) {
    put1(s, STRING_LABEL_VARIABLE);
    putName(s, name, len);
    return true;
  }
  return fail("not a register");
}

// →register or →'name'. False (and nothing written) when p does not start with the arrow.
static int indirect(stepBytes_t *s, const char *p) {
  if(!eat(&p, STD_RIGHT_ARROW)) {
    return 0;
  }
  skipSpaces(&p);
  const char *name;
  int len;
  if(quoted(p, &name, &len)) {
    put1(s, INDIRECT_VARIABLE);
    putName(s, name, len);
    return 1;
  }
  put1(s, INDIRECT_REGISTER);
  return registerParam(s, p, false) ? 1 : -1;
}

static bool_t labelParam(stepBytes_t *s, const char *p, bool_t declare) {
  int v;
  if(wholeNumber(p, &v)) {
    if(v > 99) {
      return fail("local labels go from 00 to 99");
    }
    put1(s, v);
    return true;
  }
  if(p[1] == 0 && p[0] >= 'A' && p[0] <= 'L') {
    put1(s, 100 + p[0] - 'A');
    return true;
  }
  if(p[1] == 0 && p[0] >= 'a' && p[0] <= 'l') {
    put1(s, FIRST_LC_LOCAL_LABEL + p[0] - 'a');
    return true;
  }
  const char *name;
  int len;
  if(quoted(p, &name, &len)) {
    put1(s, STRING_LABEL_VARIABLE);
    putName(s, name, len);
    return true;
  }
  const size_t n = strlen(p);
  if(n > 2 && p[0] == ':' && p[n - 1] == ':') {
    put1(s, LOCAL_LABEL_VARIABLE);
    putName(s, p + 1, (int)n - 2);
    return true;
  }
  if(!declare) {
    const int r = indirect(s, p);
    if(r) {
      return r > 0;
    }
  }
  return fail("not a label");
}

static bool_t flagParam(stepBytes_t *s, const char *p) {
  int v;
  if(wholeNumber(p, &v)) {
    if(v > 99) {
      return fail("flags go from 00 to 99");
    }
    put1(s, v);
    return true;
  }
  if(p[0] == '.' && wholeNumber(p + 1, &v)) {
    if(v > LAST_LOCAL_FLAG - FIRST_LOCAL_FLAG) {
      return fail("local flags go from .00 to .31");
    }
    put1(s, FIRST_LOCAL_FLAG + v);
    return true;
  }
  if(p[0] != 0 && p[1] == 0) {
    for(int k = 0; k <= FLAG_K - FLAG_X; k++) {
      if(p[0] == registerFlagLetters[k]) {
        put1(s, FLAG_X + k);
        return true;
      }
    }
    for(int k = 0; k <= FLAG_W - FLAG_M; k++) {
      if(p[0] == registerFlagLetters[k + (FLAG_K - FLAG_X + 1)]) {
        put1(s, FLAG_M + k);
        return true;
      }
    }
  }
  const char *name;
  int len;
  if(quoted(p, &name, &len)) {
    char sys[64];
    if(len >= (int)sizeof(sys)) {
      return fail("not a system flag");
    }
    xcopy(sys, name, len);
    sys[len] = 0;
    for(int k = 0; k < 64 + 64; k++) {
      const int item = k < 64 ? SFL_TDM24 + k : SFL_MONIT + k - 64;
      if(item < LAST_ITEM && strcmp(sys, indexOfItems[item].itemSoftmenuName) == 0) {
        put1(s, SYSTEM_FLAG_NUMBER);
        put1(s, k);
        return true;
      }
    }
    return fail("not a system flag");
  }
  const int r = indirect(s, p);
  if(r) {
    return r > 0;
  }
  return fail("not a flag");
}

static bool_t numberParam(stepBytes_t *s, int op, int mode, const char *p) {
  const int r = indirect(s, p);
  if(r) {
    return r > 0;
  }
  int v;
  if(!wholeNumber(p, &v)) {
    return fail("a number is needed");
  }
  const int tamMax = indexOfItems[op].tamMinMax & TAM_MAX_MASK;
  switch(mode) {
    case PARAM_NUMBER_8:
      if(v > tamMax || v > 249) {
        return fail("number out of range");
      }
      put1(s, v);
      return true;
    case PARAM_NUMBER_8_16:
      if(v <= 249) {
        put1(s, v);
      }
      else if(v <= 499) {
        put1(s, CNST_BEYOND_250);
        put1(s, v - 250);
      }
      else {
        return fail("number out of range");
      }
      return true;
    default:   // PARAM_NUMBER_16
      if(v > 65535) {
        return fail("number out of range");
      }
      if(isFunctionOldParam16(op)) {
        put1(s, v & 0xff);
        put1(s, v >> 8);
      }
      else {
        if((v >> 8) >= INDIRECT_REGISTER) {
          return fail("number out of range");
        }
        put1(s, v >> 8);
        put1(s, v & 0xff);
      }
      return true;
  }
}

static bool_t compareParam(stepBytes_t *s, const char *p) {
  if(strcmp(p, "0.") == 0 || strcmp(p, "0") == 0) {
    put1(s, VALUE_0);
    return true;
  }
  if(strcmp(p, "1.") == 0 || strcmp(p, "1") == 0) {
    put1(s, VALUE_1);
    return true;
  }
  const int r = indirect(s, p);
  if(r) {
    return r > 0;
  }
  return registerParam(s, p, true);
}

// A number as the engine shows it in a program (grouping, its radix mark, ·₁₀ and superscript
// exponent, a base subscript) or as plain text (1.5e-3, FF#16): into the text the engine stores
// (aimBuffer's: digits, '.', 'e', '#base'). Returns the literal type, 0 when it is no number.
static int numberLiteral(const char *p, char *out, int *base) {
  char *o = out;
  bool_t radix = false, exponent = false, hexDigit = false;
  *base = 0;
  if(*p == '\'' || *p == '"') {   // a text in quotes, not a number with ' grouping
    return 0;
  }
  if(eat(&p, "-")) {
    *o++ = '-';
  }
  else {
    eat(&p, "+");
  }
  int digits = 0;
  while(*p) {
    if((*p >= '0' && *p <= '9') || (*p >= 'A' && *p <= 'F')) {
      hexDigit |= *p >= 'A';
      *o++ = *p++;
      digits++;
    }
    else if(*p == '.' || *p == RADIX34_MARK_CHAR) {
      if(radix || exponent) {
        return 0;
      }
      radix = true;
      *o++ = '.';
      p++;
    }
    else if(*p == ' ' || *p == '\'' || eat(&p, STD_SPACE_PUNCTUATION) || eat(&p, STD_SPACE_4_PER_EM) || eat(&p, STD_SPACE_HAIR) ||
            eat(&p, STD_SPACE_6_PER_EM) || eat(&p, STD_SPACE_FIGURE) || eat(&p, STD_SPACE_3_PER_EM) || eat(&p, STD_SPACE_EM) || (*p == ',' && RADIX34_MARK_CHAR != ',')) {
      if(*p == ' ' || *p == '\'' || *p == ',') {
        p++;
      }
    }
    else {
      break;
    }
  }
  if(digits == 0) {
    return 0;
  }
  // The exponent: e-3, E-3, or ·₁₀⁻³ / ×₁₀⁻³.
  const char *q = p;
  if(eat(&q, "e") || eat(&q, "E") || ((eat(&q, STD_DOT) || eat(&q, STD_CROSS)) && eat(&q, STD_SUB_10)) || eat(&q, STD_SUB_10)) {
    exponent = true;
    *o++ = 'e';
    if(eat(&q, "-") || eat(&q, STD_SUP_MINUS)) {
      *o++ = '-';
    }
    else {
      eat(&q, "+");
    }
    int n = 0;
    for(;;) {
      if(*q >= '0' && *q <= '9') {
        *o++ = *q++;
        n++;
        continue;
      }
      int d;
      for(d = 0; d < 10; d++) {
        if(q[0] == supDigit[d * 2] && q[1] == supDigit[d * 2 + 1]) {
          break;
        }
      }
      if(d == 10) {
        break;
      }
      *o++ = '0' + d;
      q += 2;
      n++;
    }
    if(n == 0) {
      return 0;
    }
    p = q;
  }
  // A base: #16, or the engine's subscript ₁₆.
  if(!exponent && !radix) {
    if(eat(&p, "#")) {
      int b;
      if(!wholeNumber(p, &b)) {
        return 0;
      }
      *base = b;
      p += strlen(p);
    }
    else {
      for(int b = 2; b <= 16; b++) {
        if(p[0] == baseChars[b * 2] && p[1] == baseChars[b * 2 + 1] && p[2] == 0) {
          *base = b;
          p += 2;
          break;
        }
      }
    }
  }
  *o = 0;
  while(eat(&p, STD_SPACE_HAIR) || eat(&p, " ")) {   // the listing ends long numbers with a hair space
  }
  if(*p != 0) {
    return 0;
  }
  if(*base) {
    if(*base < 2 || *base > 16) {
      return 0;
    }
    return STRING_SHORT_INTEGER;
  }
  if(hexDigit) {
    return 0;
  }
  return (radix || exponent) ? STRING_REAL34 : STRING_LONG_INTEGER;
}

// The bytes of a literal number, as pemCloseNumberInput() stores the same number typed in.
static bool_t literalStep(stepBytes_t *s, const char *p) {
  char text[200];
  int base;
  // numberLiteral writes at most one byte per byte read, and a NUL.
  if(strlen(p) >= sizeof(text) - 1) {
    return false;
  }
  const int type = numberLiteral(p, text, &base);
  if(type == 0) {
    return false;
  }
  const char *num = text;
  const int len = (int)strlen(num);
  put1(s, ITM_LITERAL);
  if(type == STRING_SHORT_INTEGER) {
    if(len >= (int)sizeof(uint64_t) && num[0] != '-') {
      uint64_t val = 0;
      for(int i = 0; i < len; i++) {
        const int d = num[i] <= '9' ? num[i] - '0' : num[i] - 'A' + 10;
        if(d >= base) {
          return fail("a digit too large for its base");
        }
        val = val * base + d;
      }
      put1(s, BINARY_SHORT_INTEGER);
      put1(s, base);
      for(unsigned i = 0; i < sizeof(uint64_t); i++) {
        put1(s, ((uint8_t *)&val)[i]);
      }
      return true;
    }
    put1(s, STRING_SHORT_INTEGER);
    put1(s, base);
    putName(s, num, len);
    return true;
  }
  if(type == STRING_REAL34 && len >= REAL34_SIZE_IN_BYTES) {
    real34_t val;
    stringToReal34(num, &val);
    put1(s, BINARY_REAL34);
    for(unsigned i = 0; i < REAL34_SIZE_IN_BYTES; i++) {
      put1(s, ((uint8_t *)&val)[i]);
    }
    return true;
  }
  put1(s, type);
  putName(s, num, len);
  return true;
}

// A real number's stored text, or false: used for the parts of times, angles and complex numbers.
static bool_t realText(const char *p, char *out) {
  int base;
  const int type = numberLiteral(p, out, &base);
  return type == STRING_REAL34 || type == STRING_LONG_INTEGER;
}

static bool_t putLiteralText(stepBytes_t *s, int type, const char *text) {
  put1(s, ITM_LITERAL);
  put1(s, type);
  putName(s, text, (int)strlen(text));
  return true;
}

// h:mm:ss[.f] (time) and d°mm'ss[.f]" (DMS angle) -> "h.mmssf", as the engine stores them.
static bool_t sexagesimal(stepBytes_t *s, const char *p) {
  const char *q = p;
  char text[100], *o = text;
  bool_t time;
  if(*q == '-') {
    *o++ = *q++;
  }
  if(*q < '0' || *q > '9') {
    return false;
  }
  while(*q >= '0' && *q <= '9' && o < text + 40) {
    *o++ = *q++;
  }
  if(*q == ':') {
    time = true;
    q++;
  }
  else if(eat(&q, STD_DEGREE)) {
    time = false;
  }
  else {
    return false;
  }
  *o++ = '.';
  for(int part = 0; part < 2; part++) {
    if(q[0] < '0' || q[0] > '9' || q[1] < '0' || q[1] > '9') {
      return false;
    }
    *o++ = *q++;
    *o++ = *q++;
    if(part == 0 && !(time ? *q++ == ':' : *q++ == '\'')) {
      return false;
    }
  }
  if(*q == '.' || *q == ',') {
    q++;
    while(*q >= '0' && *q <= '9' && o < text + 90) {
      *o++ = *q++;
    }
  }
  if(!time && *q++ != '"') {
    return false;
  }
  if(*q != 0) {
    return false;
  }
  *o = 0;
  return putLiteralText(s, time ? STRING_TIME : STRING_ANGLE_DMS, text);
}

// 1.5° 2ʳ 3ᵍ 0.5ᵖⁱʳ: an angle with its unit.
static bool_t angleLiteral(stepBytes_t *s, const char *p) {
  static const struct { const char *mark; int type; } units[] = {
    { STD_DEGREE, STRING_ANGLE_DEGREE }, { STD_SUP_r, STRING_ANGLE_RADIAN }, { STD_SUP_g, STRING_ANGLE_GRAD }, { STD_SUP_pir, STRING_ANGLE_MULTPI } };
  const size_t n = strlen(p);
  for(unsigned u = 0; u < sizeof(units) / sizeof(units[0]); u++) {
    const size_t m = strlen(units[u].mark);
    if(n > m && strcmp(p + n - m, units[u].mark) == 0) {
      char num[200], text[200];
      if(n - m >= sizeof(num)) {
        return false;
      }
      memcpy(num, p, n - m);
      num[n - m] = 0;
      if(!realText(num, text)) {
        return false;
      }
      return putLiteralText(s, units[u].type, text);
    }
  }
  return false;
}

// a+ⅈ×b, a+bⅈ, ⅈ×b, a-ⅈ×b (the engine's i or j, · or ×; plain i, j and * too) -> "a+ib".
static bool_t complexLiteral(stepBytes_t *s, const char *p) {
  char buf[300], *o = buf;
  bool_t unit = false;
  for(const char *q = p; *q; ) {
    if(o > buf + 250) {
      return false;
    }
    if(eat(&q, STD_op_i) || eat(&q, STD_op_j) || ((*q == 'i' || *q == 'j') && (q++, true))) {
      if(unit) {
        return false;
      }
      unit = true;
      *o++ = 'i';
      eat(&q, STD_DOT) || eat(&q, STD_CROSS) || eat(&q, "*");
      continue;
    }
    *o++ = *q++;
  }
  *o = 0;
  if(!unit) {
    return false;
  }
  // split: [re] sign i im, or [re] sign im i
  char *iPos = strchr(buf, 'i');
  char re[200] = "0", im[200], reText[200], imText[200];
  char *sign = NULL;
  for(char *q = iPos; q > buf; q--) {   // the sign before i, or before the imaginary part when i ends it
    if((q[-1] == '+' || q[-1] == '-') && (q - 1 == buf || (q[-2] != 'e' && q[-2] != 'E'))) {
      sign = q - 1;
      break;
    }
    if(iPos[1] != 0) {   // i×b: the sign is right before i
      break;
    }
  }
  if(iPos[1] != 0) {   // a ± i b
    snprintf(im, sizeof(im), "%s", iPos + 1);
    if(sign != NULL) {
      snprintf(re, sizeof(re), "%.*s", (int)(sign - buf), buf);
    }
    else if(iPos != buf) {
      return false;
    }
  }
  else {               // a ± b i
    if(sign == NULL) {
      sign = buf - 1;   // bi alone
      snprintf(im, sizeof(im), "%.*s", (int)(iPos - buf), buf);
    }
    else {
      snprintf(re, sizeof(re), "%.*s", (int)(sign - buf), buf);
      snprintf(im, sizeof(im), "%.*s", (int)(iPos - sign - 1), sign + 1);
    }
  }
  if(re[0] == 0) {
    strcpy(re, "0");
  }
  if(!realText(re, reText) || !realText(im, imText) || imText[0] == '-') {
    return false;
  }
  for(char *t = reText; t; t = (t == reText ? imText : NULL)) {   // "200." is listed for a stored "200"
    const size_t l = strlen(t);
    if(l > 1 && t[l - 1] == '.') {
      t[l - 1] = 0;
    }
  }
  char text[420];
  snprintf(text, sizeof(text), "%s%ci%s", reText, (sign >= buf && *sign == '-') ? '-' : '+', imText);
  return putLiteralText(s, STRING_COMPLEX34, text);
}

// The printed name of every operation without a parameter (as decodeOneStep_XPORT prints it).
static char **plainNames = NULL;

static void buildNames(void) {
  if(plainNames != NULL) {
    return;
  }
  plainNames = calloc(LAST_ITEM, sizeof(char *));
  uint8_t step[8];
  for(int op = 1; op < LAST_ITEM; op++) {
    if((indexOfItems[op].status & PTP_STATUS) != PTP_NONE) {
      continue;
    }
    stepBytes_t s = { .n = 0 };
    putOp(&s, op);
    memcpy(step, s.b, s.n);
    decodeOneStep_XPORT(step);
    plainNames[op] = strdup(tmpString);
  }
}

// Of two operations with the same name (→INT is two), the one the catalog offers.
static bool_t catalogued(int op) {
  const int cat = indexOfItems[op].status & CAT_STATUS;
  return cat != CAT_NONE && cat != CAT_FREE;
}

static bool_t programmable(int op) {
  const int ptp = indexOfItems[op].status & PTP_STATUS;
  return ptp != PTP_DISABLED && indexOfItems[op].itemCatalogName[0] != 0;
}

// How much of [line] spells [name], spaces aside ("x=?" for the engine's "x= ?"); 0 if it does not.
static size_t looseprefix(const char *line, const char *name) {
  const char *l = line;
  while(*name) {
    if(*name == ' ') {
      name++;
      continue;
    }
    while(*l == ' ' && *name != ' ') {
      if(l == line) {
        return 0;
      }
      l++;
    }
    if(*l != *name) {
      return 0;
    }
    l++;
    name++;
  }
  return (size_t)(l - line);
}

// One line (engine characters, trimmed, no line number or comment) into a step.
static bool_t assembleLine(stepBytes_t *s, const char *line) {
  s->n = 0;
  s->tooLong = false;
  error[0] = 0;
  buildNames();
  // An operation without parameter: the whole line is its name.
  int plain = 0;
  for(int op = 1; op < LAST_ITEM; op++) {
    if(plainNames[op] != NULL && strcmp(line, plainNames[op]) == 0 && (indexOfItems[op].status & CAT_STATUS) != CAT_FREE) {
      if(plain == 0 || (!catalogued(plain) && catalogued(op))) {
        plain = op;
      }
    }
  }
  if(plain) {
    putOp(s, plain);
    return true;
  }
  for(int op = 1; op < LAST_ITEM; op++) {
    if(plainNames[op] != NULL && looseprefix(line, plainNames[op]) == strlen(line) && strchr(plainNames[op], ' ') != NULL) {
      putOp(s, op);
      return true;
    }
  }
  // A number.
  if(literalStep(s, line)) {
    return true;
  }
  s->n = 0;
  s->tooLong = false;
  if(sexagesimal(s, line) || (s->n = 0, s->tooLong = false, angleLiteral(s, line)) || (s->n = 0, s->tooLong = false, complexLiteral(s, line))) {
    return true;
  }
  s->n = 0;
  s->tooLong = false;
  // An empty text.
  if(strcmp(line, STD_LEFT_SINGLE_QUOTE STD_RIGHT_SINGLE_QUOTE) == 0 || strcmp(line, "''") == 0 || strcmp(line, "\"\"") == 0) {
    put1(s, ITM_LITERAL);
    put1(s, STRING_LABEL_VARIABLE);
    put1(s, 0);
    return true;
  }
  if(error[0]) {
    return false;
  }
  // A text: 'text'.
  const char *name;
  int len;
  if(quoted(line, &name, &len)) {
    put1(s, ITM_LITERAL);
    put1(s, STRING_LABEL_VARIABLE);
    putName(s, name, len);
    return true;
  }
  // An operation with a parameter: the longest name that starts the line, then its parameter.
  int best = -1;
  size_t bestLen = 0;
  bool_t joined = false;   // a STRUCT number in subscript digits, joined to the name: IF₁
  for(int op = 1; op < LAST_ITEM; op++) {
    const int ptp = indexOfItems[op].status & PTP_STATUS;
    if(ptp == PTP_NONE || ptp == PTP_DISABLED || ptp == PTP_LITERAL || !programmable(op)) {
      continue;
    }
    const char *n = indexOfItems[op].itemCatalogName;
    size_t nl = strlen(n);
    if(strncmp(line, n, nl) != 0) {
      nl = looseprefix(line, n);
      if(nl == 0) {
        continue;
      }
    }
    if(nl < bestLen || (nl == bestLen && (catalogued(best) || !catalogued(op)))) {
      continue;
    }
    const bool_t subscript = ptp == PTP_SKIP_BACK && structOpHasNumber(op);
    if(line[nl] == ' ' || (subscript && line[nl] != 0)) {
      best = op;
      bestLen = nl;
      joined = subscript;
    }
  }
  if(best < 0) {
    return fail("unknown step");
  }
  const int op = best;
  const char *p = line + bestLen;
  skipSpaces(&p);
  if(*p == 0) {
    return fail("this step needs its parameter");
  }
  putOp(s, op);
  switch((indexOfItems[op].status & PTP_STATUS) >> 9) {
    case PARAM_DECLARE_LABEL: return labelParam(s, p, true);
    case PARAM_LABEL:         return labelParam(s, p, false);
    case PARAM_REGISTER: {
      const int r = indirect(s, p);
      return r ? r > 0 : registerParam(s, p, true);
    }
    case PARAM_FLAG:          return flagParam(s, p);
    case PARAM_NUMBER_8:
    case PARAM_NUMBER_8_16:
    case PARAM_NUMBER_16:     return numberParam(s, op, (indexOfItems[op].status & PTP_STATUS) >> 9, p);
    case PARAM_COMPARE:       return compareParam(s, p);
    case PARAM_SKIP_BACK: {
      int v = 0;
      if(joined) {   // subscript digits: ₀..₉ are STD_SUB_0.. in the engine's font
        const char *q = p;
        static const char *subs[10] = { STD_SUB_0, STD_SUB_1, STD_SUB_2, STD_SUB_3, STD_SUB_4, STD_SUB_5, STD_SUB_6, STD_SUB_7, STD_SUB_8, STD_SUB_9 };
        int n = 0;
        while(*q) {
          int d;
          for(d = 0; d < 10 && !eat(&q, subs[d]); d++) {
          }
          if(d == 10) {
            if(*q >= '0' && *q <= '9') {
              d = *q++ - '0';
            }
            else {
              return fail("not a structure number");
            }
          }
          v = v * 10 + d;
          n++;
        }
        if(n == 0 || v > 255) {
          return fail("not a structure number");
        }
      }
      else if(!wholeNumber(p, &v) || v > 255) {
        return fail("a number from 0 to 255 is needed");
      }
      put1(s, v);
      return true;
    }
    case PARAM_SHUFFLE: {
      if(strlen(p) != 4) {
        return fail("four of x, y, z, t are needed");
      }
      int v = 0;
      for(int i = 0; i < 4; i++) {
        int k;
        for(k = 0; k < 4 && shuffleReg[k] != p[i] && shuffleReg[k] != p[i] + 32; k++) {
        }
        if(k == 4) {
          return fail("four of x, y, z, t are needed");
        }
        v |= k << (2 * i);
      }
      put1(s, v);
      return true;
    }
    case PARAM_MENU: {
      if(quoted(p, &name, &len)) {
        put1(s, STRING_LABEL_VARIABLE);
        putName(s, name, len);
        return true;
      }
      const int r = indirect(s, p);
      return r > 0 ? true : fail("a menu name in quotes is needed");
    }
    case PARAM_REM: {
      if(!quoted(p, &name, &len)) {
        return fail("the text goes in quotes");
      }
      put1(s, STRING_LABEL_VARIABLE);
      putName(s, name, len);
      return true;
    }
    case PARAM_KEYG_KEYX: {   // KEY 01 XEQ A: the key, then GTO or XEQ and a label
      char key[40];
      const char *sp = strchr(p, ' ');
      if(sp == NULL || sp - p >= (int)sizeof(key)) {
        return fail("KEY needs a key number, then XEQ or GTO and a label");
      }
      snprintf(key, sizeof(key), "%.*s", (int)(sp - p), p);
      if(!numberParam(s, op, PARAM_NUMBER_8, key)) {
        return false;
      }
      const char *q = sp + 1;
      skipSpaces(&q);
      int second;
      if(eat(&q, indexOfItems[ITM_XEQ].itemCatalogName)) {
        second = ITM_XEQ;
      }
      else if(eat(&q, indexOfItems[ITM_GTO].itemCatalogName)) {
        second = ITM_GTO;
      }
      else {
        return fail("KEY needs XEQ or GTO after the key number");
      }
      if(*q != ' ') {
        return fail("KEY needs a label after XEQ or GTO");
      }
      skipSpaces(&q);
      put1(s, second);
      return labelParam(s, q, false);
    }
    default:
      return fail("this step cannot be loaded from text yet: enter it with the keys");
  }
}

// A listing line, UTF-8 -> engine characters, without its line number ("0012:", "12 "), its
// comment ("; ...", outside quotes) and the spaces around. Empty when nothing is left.
static void cleanLine(const char *utf8, char *out, int size) {
  char tmp[600];
  int n = 0;
  bool_t inQuote = false;
  for(const char *p = utf8; *p && n < (int)sizeof(tmp) - 1; p++) {
    if(*p == '\'' || *p == '"') {
      inQuote = !inQuote;
    }
    else if(strncmp(p, "\xe2\x80\x98", 3) == 0) {   // ‘
      inQuote = true;
    }
    else if(strncmp(p, "\xe2\x80\x99", 3) == 0) {   // ’
      inQuote = false;
    }
    if(*p == ';' && !inQuote) {
      break;
    }
    tmp[n++] = *p;
  }
  tmp[n] = 0;
  char *p = tmp;
  while(*p == ' ' || *p == '\t') {
    p++;
  }
  // A line number: digits, then ':' or '.' or a space, then the step. "12 34" stays (no ':').
  char *q = p;
  while(*q >= '0' && *q <= '9') {
    q++;
  }
  if(q > p && (*q == ':' || (*q == ' ' && q - p >= 3 && q[1] != 0))) {
    p = q + 1;
    while(*p == ' ' || *p == '\t') {
      p++;
    }
  }
  char *e = p + strlen(p);
  while(e > p && (e[-1] == ' ' || e[-1] == '\t' || e[-1] == '\r')) {
    *--e = 0;
  }
  utf8ToStringWithLength((const uint8_t *)p, out, size - 1);
}

// ---------------------------------------------------------------- loading a program

static const char *requestText;   // for the engine-thread calls below
static out_t      *requestOut;

// The bytes of every line of [listing]; refusals collected in o as {"line":n,"text":..,"why":..}.
static uint8_t *assembleListing(const char *listing, int *size, out_t *refusals, int *refused) {
  uint8_t *bytes = malloc(65536);
  int n = 0, lineNo = 0;
  *refused = 0;
  const char *p = listing;
  while(*p) {
    const char *nl = strchr(p, '\n');
    const int len = nl ? (int)(nl - p) : (int)strlen(p);
    char utf8[600], line[600];
    snprintf(utf8, sizeof(utf8), "%.*s", len < 590 ? len : 590, p);
    p += len + (nl ? 1 : 0);
    lineNo++;
    cleanLine(utf8, line, sizeof(line));
    if(line[0] == 0) {
      continue;
    }
    if(strcmp(line, ".END.") == 0) {
      continue;
    }
    stepBytes_t s = { .n = 0 };
    if(!assembleLine(&s, line) || s.n == 0 || s.tooLong) {
      outF(refusals, "%s{\"line\":%d,\"text\":", (*refused)++ ? "," : "", lineNo);
      outJ(refusals, utf8);
      outS(refusals, ",\"why\":");
      outJ(refusals, s.tooLong ? "too long for one step" : error[0] ? error : "unknown step");
      outS(refusals, "}");
      continue;
    }
    if(n + s.n > 65000) {
      outF(refusals, "%s{\"line\":%d,\"why\":\"the program is too long\"}", (*refused)++ ? "," : "", lineNo);
      break;
    }
    memcpy(bytes + n, s.b, s.n);
    n += s.n;
  }
  *size = n;
  return bytes;
}

// The steps of program [number] as bytes, without the .END. marker.
static int programBytes(uint16_t number, uint8_t **start) {
  uint8_t *step = programList[number - 1].instructionPointer;
  uint8_t *end  = number < numberOfPrograms ? programList[number].instructionPointer : firstFreeProgramByte;
  uint8_t *last = step;
  while(last < end && !isEndOfMemory(last)) {
    uint8_t *next = findNextStep(last);
    if(next <= last) {
      break;
    }
    last = next;
  }
  *start = step;
  return (int)(last - step);
}

static bool_t memoryIsEmpty(void) {
  return numberOfPrograms <= 1 && (isEndOfMemory(beginOfProgramMemory) ||
         (beginOfProgramMemory[0] == ((ITM_END >> 8) | 0x80) && beginOfProgramMemory[1] == (ITM_END & 0xff) && isEndOfMemory(beginOfProgramMemory + 2)));
}

// "load <replace 0/1>\n<listing>": assemble, load with READP, check, then remove the old program.
static void loadProgramOnEngine(out_t *o, const char *request) {
  const char *nl = strchr(request, '\n');
  const bool_t replace = request[5] == '1';
  const char *listing = nl ? nl + 1 : "";
  if(programRunStop == PGM_RUNNING) {
    outS(o, "{\"error\":\"a program is running: stop it first\"}");
    return;
  }
  if(calcMode == CM_PEM) {
    outS(o, "{\"error\":\"the program editor is open: leave it first (P/R)\"}");
    return;
  }
  char refusalsBuf[8000];
  out_t refusals = { refusalsBuf, sizeof(refusalsBuf), 0 };
  refusalsBuf[0] = 0;
  int size, refused;
  uint8_t *bytes = assembleListing(listing, &size, &refusals, &refused);
  if(refused) {
    outS(o, "{\"error\":\"some lines are not steps\",\"refused\":[");
    outS(o, refusalsBuf);
    outS(o, "]}");
    free(bytes);
    return;
  }
  if(size == 0) {
    outS(o, "{\"error\":\"the listing has no steps\"}");
    free(bytes);
    return;
  }
  // A program ends with END; add one when the listing has none.
  stepBytes_t endStep = { .n = 0 };
  putOp(&endStep, ITM_END);
  if(size < 2 || memcmp(bytes + size - 2, endStep.b, 2) != 0) {
    memcpy(bytes + size, endStep.b, 2);
    size += 2;
  }

  // The file READP reads, in the engine's PROGRAMS folder.
  char path[C47_PATH_MAX];
  snprintf(path, sizeof(path), "PROGRAMS/.c47rpn-ai-load.p47");
#ifdef _WIN32
  _mkdir("PROGRAMS");
#else
  mkdir("PROGRAMS", 0755);
#endif
  FILE *f = fopen(path, "wb");
  if(f == NULL) {
    outS(o, "{\"error\":\"could not write the program file\"}");
    free(bytes);
    return;
  }
  // the header saveRestorePrograms.c writes (BACKUP_FORMAT 0, PROGRAM_VERSION 1)
  fprintf(f, "PROGRAM_FILE_FORMAT\n%u\nC47_program_file_version\n%u\nPROGRAM\n%d\n", 0u, 1u, size);
  for(int i = 0; i < size; i++) {
    fprintf(f, "%u\n", bytes[i]);
  }
  fprintf(f, "255\n255\n");
  fclose(f);

  const uint16_t oldProgram = currentProgramNumber;
  const bool_t wasEmpty = memoryIsEmpty();
  const uint16_t programsBefore = numberOfPrograms;
  char lastFolder[sizeof(lastFolderPrograms)];
  memcpy(lastFolder, lastFolderPrograms, sizeof(lastFolder));
  // The old program's listing, to give back.
  if(replace && !wasEmpty) {
    outS(o, "{\"replaced\":");
    out_t *keep = o;
    outProgram(keep, oldProgram);
  }
  else {
    outS(o, "{\"replaced\":null");
  }

  lastErrorCode = 0;
  c47rpnChooseFile(path);
  fnLoadProgram(NOPARAM);
  c47rpnChooseFile(NULL);
  memcpy(lastFolderPrograms, lastFolder, sizeof(lastFolder));
  unlink(path);
  if(numberOfPrograms == programsBefore && !wasEmpty) {
    outS(o, ",\"error\":");
    outE(o, lastErrorCode ? errorMessageOf(lastErrorCode) : "the calculator did not load the program");
    outS(o, "}");
    free(bytes);
    return;
  }
  // Check: the loaded program, listed and assembled again, is the same bytes.
  const uint16_t loaded = numberOfPrograms;
  uint8_t *start;
  const int loadedSize = programBytes(loaded, &start);
  bool_t same = loadedSize == size && memcmp(start, bytes, size) == 0;
  int badLine = 0;
  if(same) {
    uint8_t *step = start;
    int line = 0;
    while(step < start + loadedSize) {
      uint8_t *next = findNextStep(step);
      line++;
      decodeOneStep_XPORT(step);
      char text[TMP_STR_LENGTH];
      xcopy(text, tmpString, strlen(tmpString) + 1);
      stepBytes_t again;
      if(!assembleLine(&again, text) || again.n != next - step || memcmp(again.b, step, again.n) != 0) {
        same = false;
        badLine = line;
        break;
      }
      step = next;
    }
  }
  if(!same) {
    goToPgmStep(loaded, 1);
    fnClP(0);
    goToPgmStep(oldProgram <= numberOfPrograms ? oldProgram : 1, 1);
    outF(o, ",\"error\":\"the calculator read the program differently (line %d): nothing was changed\"}", badLine);
    free(bytes);
    return;
  }
  uint16_t now = loaded;
  if(replace && !wasEmpty) {
    goToPgmStep(oldProgram, 1);
    fnClP(0);
    now = numberOfPrograms;   // the loaded one, last
  }
  goToPgmStep(now, 1);
  outS(o, ",\"program\":");
  outProgram(o, now);
  outS(o, "}");
  free(bytes);
}

// ---------------------------------------------------------------- debugging

static void outAt(out_t *o) {
  outF(o, "{\"line\":%u,\"program\":%u,\"programLines\":%u,\"running\":%s",
       currentLocalStepNumber, currentProgramNumber, getNumberOfSteps(), programRunStop == PGM_RUNNING ? "true" : "false");
  if(!isEndOfMemory(currentStep)) {
    decodeOneStep_XPORT(currentStep);
    outS(o, ",\"lineStep\":");
    outE(o, tmpString);
  }
  outS(o, "}");
}

static void debugOnEngine(out_t *o, const char *request) {
  if(strcmp(request, "debug where") == 0) {   // where it is, nothing moved or redrawn
    outAt(o);
    return;
  }
  if(strncmp(request, "debug step", 10) == 0) {
    if(calcMode == CM_NIM) {
      closeNim();
    }
    fnSst(NOPARAM);   // as the SST key does (keyboard.c): in run mode the line runs when the key is released
    if(programRunStop == PGM_SINGLE_STEP) {
      hideFunctionName();
      programRunStop = PGM_STOPPED;
      runProgram(true, INVALID_VARIABLE);
    }
  }
  else if(strncmp(request, "debug back", 10) == 0) {
    if(calcMode == CM_NIM) {
      closeNim();
    }
    fnBst(NOPARAM);
  }
  else if(strncmp(request, "debug goto ", 11) == 0) {
    const int line = atoi(request + 11);
    if(line < 1 || line > getNumberOfSteps()) {
      outF(o, "{\"error\":\"no line %d: the program has %u\"}", line, getNumberOfSteps());
      return;
    }
    goToPgmStep(currentProgramNumber, line);
  }
  else if(strncmp(request, "debug program ", 14) == 0) {
    const int program = atoi(request + 14);
    if(program < 1 || program > numberOfPrograms) {
      outF(o, "{\"error\":\"no program %d: there are %u\"}", program, numberOfPrograms);
      return;
    }
    goToPgmStep(program, 1);
  }
  else {
    outS(o, "{\"error\":\"unknown debug request\"}");
    return;
  }
  screenUpdatingMode = SCRUPD_AUTO;
  refreshScreen(0);
  outAt(o);
}

// ---------------------------------------------------------------- the request

static pthread_mutex_t aiMutex = PTHREAD_MUTEX_INITIALIZER;

// The request being answered: a request the caller gave up on (it waited too long, as while a
// program that draws nothing runs) is cancelled under requestLock, so it never writes afterwards.
static pthread_mutex_t requestLock = PTHREAD_MUTEX_INITIALIZER;
static intptr_t        requestId = 0, requestDoneId = 0;

static void answer(out_t *o, const char *r);

static void aiOnEngine(void *arg) {
  pthread_mutex_lock(&requestLock);
  if((intptr_t)arg == requestId && requestOut != NULL) {
    answer(requestOut, requestText);
    requestDoneId = (intptr_t)arg;
  }
  pthread_mutex_unlock(&requestLock);
  c47rpnAiDone();
}

static void answer(out_t *o, const char *r) {
  if(strcmp(r, "state") == 0) {
    outState(o);
  }
  else if(strcmp(r, "registers") == 0) {
    outRegisters(o);
  }
  else if(strcmp(r, "variables") == 0) {
    outVariables(o);
  }
  else if(strcmp(r, "program") == 0) {
    outProgram(o, currentProgramNumber);
  }
  else if(strncmp(r, "program ", 8) == 0) {
    const int n = atoi(r + 8);
    if(n < 1 || n > numberOfPrograms) {
      outF(o, "{\"error\":\"no program %d\"}", n);
    }
    else {
      outProgram(o, n);
    }
  }
  else if(strcmp(r, "programs") == 0) {
    outCatalog(o);
  }
  else if(strncmp(r, "load ", 5) == 0) {
    loadProgramOnEngine(o, r);
    screenUpdatingMode = SCRUPD_AUTO;
    refreshScreen(0);
  }
  else if(strncmp(r, "debug ", 6) == 0) {
    debugOnEngine(o, r);
  }
  else if(strcmp(r, "names") == 0) {   // every operation a program step can hold: [op, name, parameter kind]
    buildNames();
    outS(o, "{\"names\":[");
    int n = 0;
    for(int op = 1; op < LAST_ITEM; op++) {
      const int ptp = (indexOfItems[op].status & PTP_STATUS) >> 9;
      if(!programmable(op) || (indexOfItems[op].status & CAT_STATUS) == CAT_FREE || ptp == (PTP_LITERAL >> 9)) {
        continue;
      }
      const char *name = plainNames[op] != NULL ? plainNames[op] : indexOfItems[op].itemCatalogName;
      outF(o, "%s[%d,", n++ ? "," : "", op);
      outE(o, name);
      outF(o, ",%d,%d]", ptp, catalogued(op) ? 1 : 0);
    }
    outS(o, "]}");
  }
  else if(strncmp(r, "roundtrip ", 10) == 0) {   // for the tests: every step of a .p47 file, listed and assembled again
    const uint16_t before = memoryIsEmpty() ? 0 : numberOfPrograms;
    char lastFolder[sizeof(lastFolderPrograms)];
    memcpy(lastFolder, lastFolderPrograms, sizeof(lastFolder));
    c47rpnChooseFile(r + 10);
    fnLoadProgram(NOPARAM);
    c47rpnChooseFile(NULL);
    memcpy(lastFolderPrograms, lastFolder, sizeof(lastFolder));
    uint8_t *pgm = before < numberOfPrograms ? programList[before].instructionPointer : firstFreeProgramByte;
    const int n = (int)(firstFreeProgramByte - pgm);
    int steps = 0, bad = 0;
    outS(o, "{\"mismatches\":[");
    for(uint8_t *step = pgm; step < pgm + n && !isEndOfMemory(step); ) {
      uint8_t *next = findNextStep(step);
      if(next <= step) {
        break;
      }
      steps++;
      decodeOneStep_XPORT(step);
      char text[TMP_STR_LENGTH];
      xcopy(text, tmpString, strlen(tmpString) + 1);
      stepBytes_t again;
      if(!assembleLine(&again, text) || again.n != next - step || memcmp(again.b, step, again.n) != 0) {
        if(bad++ < 200) {
          outS(o, bad > 1 ? ",{\"step\":" : "{\"step\":");
          outE(o, text);
          outS(o, ",\"codes\":\"");
          for(uint8_t *b = step; b < next && b < step + 40; b++) {
            outF(o, "%s%u", b == step ? "" : " ", *b);
          }
          outS(o, "\",\"got\":\"");
          for(int i = 0; i < again.n && i < 40; i++) {
            outF(o, "%s%u", i ? " " : "", again.b[i]);
          }
          outS(o, "\",\"why\":");
          outJ(o, error);
          outS(o, "}");
        }
      }
      step = next;
    }
    outF(o, "],\"steps\":%d,\"bad\":%d,\"bytes\":%d}", steps, bad, n);
  }
  else if(strncmp(r, "decode ", 7) == 0) {   // for the tests: the text of one step given as bytes
    uint8_t step[300] = { 0 };
    int n = 0;
    for(const char *q = r + 7; *q && n < 298; ) {
      step[n++] = (uint8_t)strtol(q, (char **)&q, 10);
      while(*q == ' ') {
        q++;
      }
    }
    step[n] = 255;
    step[n + 1] = 255;
    decodeOneStep_XPORT(step);
    outS(o, "{\"step\":");
    outE(o, tmpString);
    outS(o, "}");
  }
  else if(strncmp(r, "assemble\n", 9) == 0) {   // for the tests: the bytes of each line, nothing loaded
    char refusalsBuf[8000];
    out_t refusals = { refusalsBuf, sizeof(refusalsBuf), 0 };
    refusalsBuf[0] = 0;
    int size, refused;
    uint8_t *bytes = assembleListing(r + 9, &size, &refusals, &refused);
    outS(o, "{\"codes\":\"");
    for(int i = 0; i < size; i++) {
      outF(o, "%s%u", i ? " " : "", bytes[i]);
    }
    outS(o, "\",\"refused\":[");
    outS(o, refusalsBuf);
    outS(o, "]}");
    free(bytes);
  }
  else {
    outS(o, "{\"error\":\"unknown request\"}");
  }
}

int c47rpn_ai(const char *request, char *dest, int size) {
  if(!c47rpnEngineStarted() || request == NULL || dest == NULL || size < 2) {
    return -1;
  }
  pthread_mutex_lock(&aiMutex);
  out_t o = { dest, size, 0 };
  dest[0] = 0;
  pthread_mutex_lock(&requestLock);
  const intptr_t id = ++requestId;
  requestText = request;
  requestOut  = &o;
  pthread_mutex_unlock(&requestLock);
  c47rpnRunOnEngine(aiOnEngine, (void *)id, 5000);
  pthread_mutex_lock(&requestLock);
  const int answered = (requestDoneId == id);
  requestOut  = NULL;   // given up on, or answered: nothing writes into dest from now on
  requestText = NULL;
  pthread_mutex_unlock(&requestLock);
  pthread_mutex_unlock(&aiMutex);
  return answered ? o.len : -2;   // -2: the engine is busy (a program that draws nothing runs)
}
