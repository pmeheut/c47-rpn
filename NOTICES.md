# Third-party notices

C47 RPN is free software under the GNU General Public License version 3 (LICENSE). Besides our own
code it contains the following. The app shows each licence in full under About › Licences; the texts
are in app/c47rpn/assets/notices.

| What | Where it comes from | Licence |
|---|---|---|
| The C47 / R47 engine | The C47 team, https://gitlab.com/rpncalculators/c43, tag 00.109.05.00b2 (the `engine` submodule); native/hal and native/gen are adapted or generated from it | GPL v3 |
| C47__StandardFont.ttf (key legends) | The C47 team, the engine's res/fonts | GPL v3 |
| decNumber, compiled into the engine | IBM (Mike Cowlishaw), the engine's dep/decNumberICU | ICU licence |
| PCG random number generator (pcg_basic.c), compiled into the engine | Melissa O'Neill, https://www.pcg-random.org | Apache 2.0 |
| DejaVu Sans, a subset (symbols in the key legends) | https://dejavu-fonts.github.io/, via the shared skin_renderer package | Bitstream Vera font licence; DejaVu changes public domain |
| GMP 6.3.0, linked into the engine | https://gmplib.org/ — unmodified source in third_party/gmp-6.3.0.tar.xz | LGPL v3 or GPL v2+ |
| mingw-w64 runtime and winpthreads (Windows builds only) | https://www.mingw-w64.org/, via llvm-mingw 20261104 | mingw-w64 runtime licence (ZPL / public domain), MIT, BSD-3 |
| LLVM compiler-rt runtime | https://llvm.org/, linked by the Clang compilers | Apache 2.0 with LLVM exceptions |
| Flutter and the Dart packages | https://flutter.dev/, pub.dev | Their own (BSD-3 for Flutter); listed by the app's licences page |
| The shared calculator packages (calc_shell, rpn_menu_bar, skin, skin_renderer, shortcuts, mcp_server, assistant) | ../Common | MIT |

"C47" and "R47" are the C47 team's names. SwissMicros and DM42 are trademarks of their owners.
C47 RPN is not made or supported by either. Nothing from SwissMicros is included.

Modified files (GPL v3 section 5a): native/hal/lcd.c and native/hal/io.c are copies of the engine's
src/c47-gtk/hal files, modified for C47 RPN from November 2026 (each says how at its top). Everything
else from the engine is compiled unmodified; native/gen holds sources the engine's own generators
wrote.
