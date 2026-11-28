// SPDX-License-Identifier: GPL-3.0-only
// C47 RPN: the infrared printer output. The simulator sends each byte to an HP 82240B emulator over
// UDP and to its print-out window; the app has no printer yet, so the bytes are dropped.
#include "c47.h"

#pragma GCC diagnostic ignored "-Wunused-parameter"

uint32_t getLineDelay(void) {
  return 0;
}

void setLineDelay(uint16_t delay) {
}

void sendByteIR(uint8_t c) {
}

void printer_advance_buf(int what) {
}

int printer_busy_for(int what) {
  return 0;
}

uint16_t printer_get_delay(void) {
  return 0;
}

uint16_t printer_set_delay(uint16_t val) {
  return 0;
}
