#!/bin/bash
# Builds the C47 engine + our glue as the shared library the app loads, one per model and target.
# Usage: native/build_engine.sh <c47|r47> <target>
#   targets: mac mac-x64 linux-x64 win-x64 win-arm64 ios ios-sim android-arm64 android-arm android-x64
# Output: build/<target>/<model>/libc47engine_<model>.(dylib|so), plus libc47engine.a (for C tests).
# The phone targets need native/build_gmp.sh first. The Flutter build hook calls this script.
set -e
cd "$(dirname "$0")/.."
MODEL=$1; TARGET=${2:-mac}
case $MODEL in
  c47) CM=USER_C47 ;;
  r47) CM=USER_R47 ;;
  *) echo "model must be c47 or r47"; exit 1 ;;
esac
NDK=${ANDROID_NDK:-$(ls -d ~/Library/Android/sdk/ndk/* 2>/dev/null | sort -V | tail -1)}
# The NDK's tools for this machine (darwin-x86_64 also serves Apple silicon, linux-x86_64 on Linux).
NDKBIN=$(ls -d "$NDK"/toolchains/llvm/prebuilt/*/bin 2>/dev/null | head -1)
API=24
LLVM_MINGW=${LLVM_MINGW:-$PWD/build/deps/llvm-mingw}
# CC: the compiler as words (its path may hold spaces), then its own arguments.
OS=OSX; BITS=OS64BIT; EXT=dylib; AR=ar
case $TARGET in
  mac)           CC=(xcrun -sdk macosx clang -arch arm64 -mmacosx-version-min=11.0) ;;
  mac-x64)       CC=(xcrun -sdk macosx clang -arch x86_64 -mmacosx-version-min=11.0) ;;
  linux-x64)     CC=(cc); OS=LINUX; EXT=so; LIBS="-lm" ;;
  win-x64)       CC=("$LLVM_MINGW/bin/x86_64-w64-mingw32-clang"); OS=WIN32; EXT=dll; AR=$LLVM_MINGW/bin/llvm-ar ;;
  win-arm64)     CC=("$LLVM_MINGW/bin/aarch64-w64-mingw32-clang"); OS=WIN32; EXT=dll; AR=$LLVM_MINGW/bin/llvm-ar ;;
  ios)           CC=(xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=13.0) ;;
  ios-sim)       CC=(xcrun -sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=13.0) ;;
  ios-sim-x64)   CC=(xcrun -sdk iphonesimulator clang -arch x86_64 -mios-simulator-version-min=13.0) ;;
  android-arm64) CC=("$NDKBIN/aarch64-linux-android$API-clang"); OS=LINUX; EXT=so; EXTRA="-include native/shim/android_compat.h" ;;
  android-arm)   CC=("$NDKBIN/armv7a-linux-androideabi$API-clang"); OS=LINUX; BITS=OS32BIT; EXT=so; EXTRA="-include native/shim/android_compat.h" ;;
  android-x64)   CC=("$NDKBIN/x86_64-linux-android$API-clang"); OS=LINUX; EXT=so; EXTRA="-include native/shim/android_compat.h" ;;
  *) echo "unknown target $TARGET"; exit 1 ;;
esac
case $TARGET in android-*) AR=$NDKBIN/llvm-ar; LIBS="-lm -llog" ;; esac
GMP=${GMP:-build/deps/gmp/$TARGET}
[ -f "$GMP/lib/libgmp.a" ] || { echo "no GMP for $TARGET: run native/build_gmp.sh $TARGET"; exit 1; }
OUT=build/$TARGET/$MODEL
mkdir -p "$OUT/obj"
GEN=native/gen   # the engine's generated sources (native/gen/regenerate.sh)

FLAGS="-DPC_BUILD -D$OS -D$BITS -DCALCMODEL=$CM -Inative/shim -Inative/bridge -Iengine/dep/decNumberICU \
 -Iengine/src/c47 -I$GEN/c47 -I$GEN/generateCatalogs -I$GEN/generateConstants -I$GEN/ttf2RasterFonts \
 -I$GMP/include -O2 -g -fPIC -fvisibility=hidden -w -DshowGlyphCode=c47rpn_hook_showGlyphCode $EXTRA"

# The readable display needs to know what text the engine draws. Every glyph goes through
# showGlyphCode (screen.c), so we compile a copy of screen.c whose definition is renamed
# c47rpn_real_showGlyphCode; every call, there and elsewhere, reaches c47rpn_hook_showGlyphCode
# (bridge/glyphs.c) through the -D above. The engine tree itself stays untouched.
HOOKED=build/gen/screen_hooked.c
if [ ! -f $HOOKED ] || [ engine/src/c47/screen.c -nt $HOOKED ] || [ "$0" -nt $HOOKED ]; then
  mkdir -p build/gen
  sed 's/^  uint32_t showGlyphCode(uint16_t charCode,/  uint32_t c47rpn_real_showGlyphCode(uint16_t charCode,/' \
    engine/src/c47/screen.c > $HOOKED.tmp
  [ "$(grep -c '^  uint32_t c47rpn_real_showGlyphCode(' $HOOKED.tmp)" = 1 ] ||
    { echo "screen.c changed: the showGlyphCode definition was not found (see build_engine.sh)"; exit 1; }
  mv $HOOKED.tmp $HOOKED
fi

# Different flags than the objects were built with: rebuild them all.
if [ "$(cat "$OUT/flags" 2>/dev/null)" != "${CC[*]} $FLAGS" ]; then
  rm -f "$OUT"/obj/*.o "$OUT"/obj/*.d; echo "${CC[*]} $FLAGS" > "$OUT/flags"
fi
# The parallel compiles below run in other shells, which an array does not reach: they call the
# compiler through this script, its words quoted.
{ echo '#!/bin/bash'; printf 'exec'; printf ' %q' "${CC[@]}"; echo ' "$@"'; } > "$OUT/cc.sh"
chmod +x "$OUT/cc.sh"

{
  grep -v '^engine/src/c47/screen.c$' native/engine_sources.txt; echo $HOOKED
  ls $GEN/generateConstants/*.c $GEN/ttf2RasterFonts/rasterFontsData.c
  ls native/hal/*.c native/bridge/*.c engine/src/c47-gtk/hal/audio.c engine/src/c47-gtk/hal/gui.c
} > "$OUT/sources.txt"

# An object is rebuilt when its source or any file it includes (the compiler's list, .d) is newer.
compile() {
  local src=$1 obj=$OUT/obj/$(echo "$1" | tr / _).o
  local dep=${obj%.o}.d stale=
  if [ ! -f "$obj" ] || [ ! -f "$dep" ] || [ "$src" -nt "$obj" ]; then
    stale=1
  else
    local f
    for f in $(sed -e 's/^[^:]*://' -e 's/\\$//' "$dep"); do
      if [ ! -e "$f" ] || [ "$f" -nt "$obj" ]; then stale=1; break; fi
    done
  fi
  if [ -n "$stale" ]; then
    "$OUT/cc.sh" $FLAGS -MMD -MF "$dep" -c "$src" -o "$obj" || { echo "FAILED: $src"; return 1; }
  fi
}
export -f compile; export FLAGS OUT
xargs -P 8 -n 1 bash -c 'compile "$0"' < "$OUT/sources.txt"

# Only the objects of today's sources: one left from a source since removed is deleted.
OBJS=()
while read -r src; do OBJS+=("$OUT/obj/$(echo "$src" | tr / _).o"); done < "$OUT/sources.txt"
for o in "$OUT"/obj/*.o; do
  case " ${OBJS[*]} " in *" $o "*) ;; *) rm -f "$o" "${o%.o}.d" ;; esac
done

LIB=$OUT/libc47engine_$MODEL.$EXT
[ $EXT = dll ] && LIB=$OUT/c47engine_$MODEL.dll   # the name the app opens (engine.dart)
# Up to date: the same sources as at the last link, and no object newer than the library.
if [ -f "$LIB" ] && cmp -s "$OUT/sources.txt" "$OUT/sources.txt.prev" \
    && [ -z "$(find "$OUT/obj" -newer "$LIB" -name '*.o' | head -1)" ]; then
  echo "built $LIB (up to date)"; exit 0
fi
rm -f "$OUT/libc47engine.a" "$LIB"
"$AR" rcs "$OUT/libc47engine.a" "${OBJS[@]}"

if [ $EXT = dylib ]; then
  # The linker's warnings about libraries built for a newer macOS are noise; a failure is not.
  "${CC[@]}" -dynamiclib -o "$LIB" -install_name "@rpath/libc47engine_$MODEL.dylib" -Wl,-headerpad_max_install_names \
    -Wl,-exported_symbols_list,native/bridge/exports_mac.txt "${OBJS[@]}" "$GMP/lib/libgmp.a" > "$OUT/link.log" 2>&1 ||
    { grep -v "was built for newer" "$OUT/link.log"; echo "link FAILED: $LIB"; exit 1; }
  grep -v "was built for newer" "$OUT/link.log" || true
elif [ $EXT = dll ]; then
  # The exported names, as a .def file (Windows ignores -fvisibility).
  { echo EXPORTS; sed 's/^_//' native/bridge/exports_mac.txt; } > "$OUT/exports.def"
  "${CC[@]}" -shared -static -s -o "$LIB" "$OUT/exports.def" "${OBJS[@]}" "$GMP/lib/libgmp.a" -lpthread -lwinmm
else
  "${CC[@]}" -shared -o "$LIB" -Wl,-soname,libc47engine_$MODEL.so -Wl,--no-undefined -Wl,--version-script,native/bridge/exports.map \
    "${OBJS[@]}" "$GMP/lib/libgmp.a" $LIBS
fi
cp "$OUT/sources.txt" "$OUT/sources.txt.prev"
[ -f "$LIB" ] && echo "built $LIB"
