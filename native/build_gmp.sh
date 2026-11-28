#!/bin/bash
# Builds GMP 6.3.0 as static libraries for each target (Homebrew's is for this macOS only), into build/deps/gmp/<target>.
# Usage: native/build_gmp.sh [target...]   targets: mac mac-x64 linux-x64 win-x64 win-arm64 ios ios-sim ios-sim-x64 android-arm64 android-arm android-x64
# Plain C (no assembly): simpler across toolchains; the engine's numbers are small.
set -e
cd "$(dirname "$0")/.."
ROOT=$PWD
# GMP's unmodified source, kept in the repo (third_party): the app's binaries contain GMP, so its source
# ships with ours (GPL/LGPL). From https://gmplib.org/download/gmp/gmp-6.3.0.tar.xz.
TARBALL=third_party/gmp-6.3.0.tar.xz
SHA=a3c2b80201b89e68616f4ad30bc66aee4927c3ce50e33929ca819d5c43538898
# A wrong checksum stops the build (shasum on macOS, sha256sum elsewhere).
check_sha() {
  if command -v shasum > /dev/null; then
    echo "$1  $2" | shasum -a 256 -c - > /dev/null
  else
    echo "$1  $2" | sha256sum -c - > /dev/null
  fi || { echo "$2: wrong checksum"; exit 1; }
}
check_sha $SHA "$TARBALL"
NDK=${ANDROID_NDK:-$(ls -d ~/Library/Android/sdk/ndk/* 2>/dev/null | sort -V | tail -1)}
# The NDK's tools for this machine (darwin-x86_64 also serves Apple silicon, linux-x86_64 on Linux).
NDKBIN=$(ls -d "$NDK"/toolchains/llvm/prebuilt/*/bin 2>/dev/null | head -1)
API=24
# Windows: cross-compiled here with llvm-mingw (native/build_windows.sh fetches it).
LLVM_MINGW=${LLVM_MINGW:-$ROOT/build/deps/llvm-mingw}

# GMP's configure needs m4, which a bare Linux box may lack: build GNU m4 1.4.19 here then.
if ! command -v m4 > /dev/null && [ ! -x build/deps/m4/bin/m4 ]; then
  M4=build/deps/dl/m4-1.4.19.tar.xz
  [ -f $M4 ] || { mkdir -p build/deps/dl; curl -sSfL -o $M4 https://ftp.gnu.org/gnu/m4/m4-1.4.19.tar.xz; }
  check_sha 63aede5c6d33b6d9b13511cd0be2cac046f2e70fd0a07aa9573a04a82783af96 "$M4"
  rm -rf build/deps/src/m4 && mkdir -p build/deps/src/m4 && tar -xJf $M4 -C build/deps/src/m4 --strip-components 1
  ( cd build/deps/src/m4 && ./configure --prefix=$ROOT/build/deps/m4 > configure.log 2>&1 && make -j8 > make.log 2>&1 &&
      make install > install.log 2>&1 ) || { echo "m4: FAILED, see build/deps/src/m4/*.log"; exit 1; }
fi
[ -x build/deps/m4/bin/m4 ] && export PATH=$ROOT/build/deps/m4/bin:$PATH

build() {
  local t=$1 host cc cflags
  case $t in
    mac)           host=aarch64-apple-darwin; cc="xcrun -sdk macosx clang -arch arm64 -mmacosx-version-min=11.0" ;;
    mac-x64)       host=x86_64-apple-darwin; cc="xcrun -sdk macosx clang -arch x86_64 -mmacosx-version-min=11.0" ;;
    linux-x64)     host=x86_64-pc-linux-gnu; cc="cc" ;;
    win-x64)       host=x86_64-w64-mingw32; cc="$LLVM_MINGW/bin/x86_64-w64-mingw32-clang" ;;
    win-arm64)     host=aarch64-w64-mingw32; cc="$LLVM_MINGW/bin/aarch64-w64-mingw32-clang" ;;
    ios)           host=aarch64-apple-darwin; cc="xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=13.0" ;;
    ios-sim)       host=aarch64-apple-darwin; cc="xcrun -sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=13.0" ;;
    ios-sim-x64)   host=x86_64-apple-darwin; cc="xcrun -sdk iphonesimulator clang -arch x86_64 -mios-simulator-version-min=13.0" ;;
    android-arm64) host=aarch64-linux-android; cc="$NDKBIN/aarch64-linux-android$API-clang" ;;
    android-arm)   host=armv7a-linux-androideabi; cc="$NDKBIN/armv7a-linux-androideabi$API-clang" ;;
    android-x64)   host=x86_64-linux-android; cc="$NDKBIN/x86_64-linux-android$API-clang" ;;
    *) echo "unknown target $t"; exit 1 ;;
  esac
  local src=build/deps/src/$t out=$ROOT/build/deps/gmp/$t
  [ -f $out/lib/libgmp.a ] && { echo "$t: already built"; return; }
  rm -rf $src && mkdir -p $src && tar -xJf $TARBALL -C $src --strip-components 1
  local tools=""
  case $t in
    android-*) tools="AR=$NDKBIN/llvm-ar RANLIB=$NDKBIN/llvm-ranlib NM=$NDKBIN/llvm-nm STRIP=$NDKBIN/llvm-strip" ;;
    win-*) tools="AR=$LLVM_MINGW/bin/llvm-ar RANLIB=$LLVM_MINGW/bin/llvm-ranlib NM=$LLVM_MINGW/bin/llvm-nm STRIP=$LLVM_MINGW/bin/llvm-strip" ;;
  esac
  ( cd $src && env $tools CC="$cc" CFLAGS="-O2 -fPIC" ./configure --host=$host --prefix=$out --disable-assembly \
      --enable-static --disable-shared > configure.log 2>&1 && make -j8 > make.log 2>&1 && make install > install.log 2>&1 ) \
    || { echo "$t: FAILED, see $src/*.log"; return 1; }
  echo "$t: $out/lib/libgmp.a"
}
for t in ${@:-mac mac-x64 ios ios-sim ios-sim-x64 android-arm64 android-arm android-x64}; do build $t; done
