// C47 RPN: asks the AI link's bridge (c47rpn_ai) the requests given on the command line, prints the replies.
// Usage: ai_probe <dir> <request>... ; a request "@file" is read from that file; "key:<n>" taps key n.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "c47rpn.h"

static char reply[1 << 20];

int main(int argc, char **argv) {
  if(argc < 2 || c47rpn_start(argv[1], 1) != 0) { fprintf(stderr, "start failed\n"); return 1; }
  for(int i = 2; i < argc; i++) {
    const char *req = argv[i];
    static char file[1 << 16];
    if(strncmp(req, "key:", 4) == 0) {
      int k = atoi(req + 4);
      c47rpn_key_down(k, 1); usleep(60000); c47rpn_key_up(k, 1); usleep(150000);
      continue;
    }
    if(req[0] == '@') {
      FILE *f = fopen(req + 1, "rb");
      size_t n = f ? fread(file, 1, sizeof(file) - 1, f) : 0;
      if(f) fclose(f);
      file[n] = 0;
      req = file;
    }
    int n = c47rpn_ai(req, reply, sizeof(reply));
    printf("%s\n", reply);
    if(n >= (int)sizeof(reply)) printf("(cut, %d)\n", n);
  }
  c47rpn_stop();
  return 0;
}
