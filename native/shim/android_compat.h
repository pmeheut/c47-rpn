// SPDX-License-Identifier: GPL-3.0-only
// Android before API 33 has no backtrace(); the engine only uses it in its memory-error report.
#pragma once
#include <stdlib.h>
static inline int backtrace(void **buffer, int size) { (void)buffer; (void)size; return 0; }
static inline char **backtrace_symbols(void *const *buffer, int size) { (void)buffer; (void)size; return calloc(1, sizeof(char *)); }
