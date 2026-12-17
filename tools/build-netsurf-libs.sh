#!/usr/bin/env bash
# Build upstream NetSurf HTML, DOM, and CSS libraries as i386 artifacts.
# This proves the dependency toolchain; guest linking is a separate milestone.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${RUNNER_TEMP:-/tmp}/webviewos-netsurf"
PREFIX="$WORK/install-i386"
mkdir -p "$WORK" "$PREFIX"

clone() {
  local name="$1"
  git clone --depth 1 "https://github.com/netsurf-browser/$name.git" "$WORK/$name"
}

clone buildsystem
make -C "$WORK/buildsystem" install PREFIX="$PREFIX"

export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="$PREFIX/lib:${LD_LIBRARY_PATH:-}"

clone libwapcaplet
clone libparserutils
clone libhubbub
clone libdom
clone libcss

# WebViewOS uses the Hubbub HTML parser binding, not the optional Expat binding.
printf "WITH_EXPAT_BINDING := no\\n" > "$WORK/libdom/Makefile.config.override"

for library in libwapcaplet libparserutils libhubbub libdom libcss; do
  echo "== Building $library =="
  make -C "$WORK/$library" PREFIX="$PREFIX" OPTCFLAGS="-m32" install
done

for archive in libwapcaplet.a libparserutils.a libhubbub.a libdom.a libcss.a; do
  test -s "$PREFIX/lib/$archive"
  objdump -f "$PREFIX/lib/$archive" | grep -q "file format elf32-i386"
  echo "Built i386 $PREFIX/lib/$archive"
done

test -s "$PREFIX/include/hubbub/parser.h"
test -s "$PREFIX/include/dom/dom.h"
test -s "$PREFIX/include/libcss/libcss.h"

gcc -m32 -std=c99 -Wall -Wextra -Werror \
  -I"$PREFIX/include" "$ROOT/tools/hubbub-smoke.c" \
  -L"$PREFIX/lib" -Wl,--start-group \
  -lhubbub -lparserutils -lwapcaplet -Wl,--end-group \
  -o "$WORK/hubbub-smoke"
"$WORK/hubbub-smoke"

gcc -m32 -std=c99 -Wall -Wextra -Werror \
  -I"$PREFIX/include" -I"$WORK/libdom/bindings" \
  "$ROOT/tools/libdom-smoke.c" -L"$PREFIX/lib" \
  -Wl,--start-group -ldom -lhubbub -lparserutils -lwapcaplet \
  -Wl,--end-group -o "$WORK/libdom-smoke"
"$WORK/libdom-smoke"

gcc -m32 -std=c99 -Wall -Wextra -Werror \
  -I"$PREFIX/include" "$ROOT/tools/libcss-smoke.c" \
  -L"$PREFIX/lib" -Wl,--start-group -lcss -lparserutils -lwapcaplet \
  -Wl,--end-group -o "$WORK/libcss-smoke"
"$WORK/libcss-smoke"

echo "== i386 archive sizes =="
du -b "$PREFIX"/lib/*.a

echo "== External symbols required by NetSurf components =="
nm -u "$PREFIX"/lib/"*.a" 2>/dev/null | awk '/ U / { print $NF }' | sort -u
echo "NetSurf HTML5 parser, DOM, and CSS libraries built as 32-bit i386 static archives."
