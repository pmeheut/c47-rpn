#!/bin/bash
# The Windows engine DLLs, cross-compiled on the Mac and kept in native/prebuilt/windows-<arch>/: the
# engine needs GMP and a C compiler Windows' MSVC can't stand in for, so the Windows build machines only
# bundle these (app/c47rpn/hook/build.dart). Rebuild them after any change to the engine or native/:
#   native/build_windows.sh            builds them from scratch and records what they were built from,
#                                      and the DLLs themselves (SOURCES)
#   native/build_windows.sh --check    fails if the sources or the DLLs changed since (a test runs this)
# The compiler is llvm-mingw 20261104, fetched into build/deps once.
set -e
cd "$(dirname "$0")/.."
VER=20261104
SHA=66cbd5178c4a71b0d473e68ede172f8eb7d15d023e67f39201d0a69e21f6bf3c

# What the DLLs depend on: the engine's commit, our C, the scripts and the compiler's version.
sources() {
  echo "engine $(git -C engine rev-parse HEAD)$( [ -z "$(git -C engine status --porcelain)" ] || echo ' with local changes')"
  echo "llvm-mingw $VER"
  find native/bridge native/hal native/shim native/gen native/engine_sources.txt native/build_engine.sh \
      native/build_gmp.sh -type f | LC_ALL=C sort | while read -r f; do
    echo "$(shasum -a 256 "$f" | cut -d' ' -f1) $f"
  done
}
# And what was built from them.
dlls() {
  for f in native/prebuilt/windows-*/*.dll; do
    echo "$(shasum -a 256 "$f" | cut -d' ' -f1) $f"
  done
}
if [ "$1" = --check ]; then
  diff <(sources; dlls) native/prebuilt/SOURCES > /dev/null ||
    { echo "native/prebuilt is out of date: run native/build_windows.sh"; exit 1; }
  echo "native/prebuilt is up to date"; exit 0
fi

LM=build/deps/llvm-mingw
if [ ! -x $LM/bin/x86_64-w64-mingw32-clang ]; then
  TAR=build/deps/dl/llvm-mingw-$VER-ucrt-macos-universal.tar.xz
  [ -f $TAR ] || { mkdir -p build/deps/dl; curl -sSfL -o $TAR \
    https://github.com/mstorsjo/llvm-mingw/releases/download/$VER/llvm-mingw-$VER-ucrt-macos-universal.tar.xz; }
  echo "$SHA  $TAR" | shasum -a 256 -c - > /dev/null
  rm -rf $LM && mkdir -p $LM && tar -xJf $TAR -C $LM --strip-components 1
fi
BEFORE=$(sources)
for arch in x64 arm64; do
  native/build_gmp.sh win-$arch
  rm -rf build/win-$arch   # from scratch: nothing older than the sources recorded below
  mkdir -p native/prebuilt/windows-$arch
  for model in c47 r47; do
    native/build_engine.sh $model win-$arch
    cp build/win-$arch/$model/c47engine_$model.dll native/prebuilt/windows-$arch/
  done
done
[ "$(sources)" = "$BEFORE" ] || { echo "the sources changed during the build: run it again"; exit 1; }
{ echo "$BEFORE"; dlls; } > native/prebuilt/SOURCES
echo "native/prebuilt: up to date"
