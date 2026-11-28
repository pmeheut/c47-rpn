#!/bin/bash
# The engine's generated sources (constants, fonts, menu catalogs, version), kept here so the app
# builds on any machine without the engine's generators (they need GTK and meson). They come from
# the pinned engine release and change only with it: run this after updating the engine.
#   brew install meson gtk+3 gmp freetype xlsxio
set -e
cd "$(dirname "$0")/../.."
TAG=$(git -C engine describe --tags --exact-match)
meson setup build/host engine -DCI_COMMIT_TAG=$TAG --reconfigure > /dev/null
ninja -C build/host src/generateConstants/constantPointers.c src/ttf2RasterFonts/rasterFontsData.c \
  src/generateCatalogs/softmenuCatalogs.h > /dev/null
for d in c47 generateCatalogs generateConstants ttf2RasterFonts; do
  rm -f native/gen/$d/*.[ch]; cp build/host/src/$d/*.[ch] native/gen/$d/
done
rm -f native/gen/c47/*.c
echo "native/gen: regenerated for $TAG"
