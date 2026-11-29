# C47 RPN

An independent app for the C47 and R47 calculator firmware, for iOS, Android, macOS, Windows and Linux.
It runs the unchanged C47 engine from the community project at https://gitlab.com/rpncalculators/c43
(GPL v3). It is not made, endorsed or supported by the C47 team or by SwissMicros.

Licence: GPL v3 (see LICENSE). The shared family packages it uses (`../Common`) are MIT.

## Layout

- `engine/`: the C47 source, a git submodule pinned to a public release tag (now `00.109.05.00b2`).
  Never edited here.
- `native/`: our C glue that lets the engine run without GTK.
  - `shim/gtk/gtk.h`: a stand-in for the few GLib/GTK/cairo names the engine's PC build uses.
  - `hal/`: the engine's hardware layer for the app: event loop (`glib_shim.c`), screen (`lcd.c`),
    files (`io.c`), printer (`print_ir.c`). `lcd.c` and `io.c` are adapted copies of
    `engine/src/c47-gtk/hal/`; keep them in step when the engine is updated.
  - `bridge/c47rpn.h`: the C interface the app calls through dart:ffi.
  - `engine_sources.txt`: the engine files to compile, from the pinned release's meson build.
- `app/c47rpn`: the Flutter app, on the family packages in `../Common` (skin, skin_renderer, calc_shell).
  `assets/skins/c47-default.json` is the skin; the legends come from the engine (`c47rpn_key_label`)
  and are drawn in the C47 team's font (GPL v3, `engine/res/fonts`).
  `flutter test test/screenshot_test.dart` renders pictures into `build/shots` with the real engine.

## Building

The app uses five shared packages from rpn-common, found by relative path at `../Common`. Clone both
side by side, with the engine submodule (only that one: the engine's own submodules are not used):

    git clone https://github.com/pmeheut/c47-rpn.git C47
    git -C C47 submodule update --init engine
    git clone https://github.com/pmeheut/rpn-common.git Common
    cd C47/app/c47rpn && flutter build macos     # or ios, apk, linux, windows

Besides Flutter's own requirements, building needs only a C compiler (Xcode on the Mac,
`build-essential` on Linux, the NDK for Android): GMP's source is in `third_party/`.

The Flutter build hook (`app/c47rpn/hook/build.dart`) runs `native/build_gmp.sh <target>` (GMP 6.3.0 from
`third_party/`, checksum-verified, built as static libraries; GNU m4 1.4.19 too where the machine has none) and
`native/build_engine.sh <model> <target>`, which skip what is up to date. Targets: mac, mac-x64,
linux-x64, ios, ios-sim, ios-sim-x64, android-arm64, android-arm, android-x64. Outputs go to
`build/<target>/<model>/`. iOS builds as the engine's OSX variant, Android and Linux as its LINUX
variant (32-bit ARM with OS32BIT). The Mac release is universal (mac + mac-x64).

Windows (x64, ARM64) builds nothing native: `native/build_windows.sh` cross-compiles the engine DLLs on
the Mac with llvm-mingw (fetched into `build/deps`, checksum-verified) into `native/prebuilt/`, which is
committed; the hook only bundles them. Run it after any change to the engine or `native/`
(`test/prebuilt_test.dart` fails until you do).

The engine's generated sources (constants, fonts, menu catalogs, version) are kept in `native/gen`, so
no machine needs the engine's generators. After updating the engine, regenerate them on the Mac with
`native/gen/regenerate.sh` (needs `brew install meson gtk+3 gmp freetype xlsxio`).

Release packages: `tools/release.conf`, for `../Common/tools/release` (its README).

Third-party licences: NOTICES.md.

C test of the bridge: `cc -Inative/bridge native/test/smoke.c build/mac/c47/libc47engine.a /opt/homebrew/lib/libgmp.a`.

The engine is compiled once per model (C47, R47): the model is fixed at compile time.

## Updating the engine

The engine's simulator moved to a threaded design after 00.109.05.00b2 (master, Nov 2026). When the
next release comes, `native/hal` and `native/bridge/c47rpn.c` follow its `src/c47-gtk` again.
