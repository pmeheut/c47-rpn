// C47 RPN: smoke test of the bridge. Starts the engine in a fresh folder, types keys, writes the screen as a PGM.
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include "c47rpn.h"

static void tap(int key) { c47rpn_key_down(key, 1); usleep(60000); c47rpn_key_up(key, 1); usleep(120000); }

int main(int argc, char **argv) {
  const char *dir = argc > 1 ? argv[1] : ".";
  const char *out = argc > 2 ? argv[2] : "screen.pgm";
  if(c47rpn_start(dir, 1) != 0) { fprintf(stderr, "start failed\n"); return 1; }
  printf("model %d, version %s\n", c47rpn_model(), c47rpn_version());
  for(int i = 3; i < argc; i++) tap(atoi(argv[i]));
  usleep(500000);
  static unsigned char px[C47RPN_SCREEN_WIDTH * C47RPN_SCREEN_HEIGHT];
  unsigned s = c47rpn_screen_copy(px);
  FILE *f = fopen(out, "wb");
  fprintf(f, "P5 %d %d 255\n", C47RPN_SCREEN_WIDTH, C47RPN_SCREEN_HEIGHT);
  for(int i = 0; i < C47RPN_SCREEN_WIDTH * C47RPN_SCREEN_HEIGHT; i++) fputc(px[i] ? 40 : 225, f);
  fclose(f);
  printf("serial %u, written %s\n", s, out);
  c47rpn_stop();
  printf("stopped\n");
  return 0;
}
