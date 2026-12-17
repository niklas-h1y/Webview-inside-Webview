#!/usr/bin/env bash
# Build the upstream NetSurf parser and CSS libraries as native CI artifacts.
# This is a dependency/toolchain proof; guest linking is a separate milestone.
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
clone libcss

for library in libwapcaplet libparserutils libhubbub libcss; do
  echo "== Building $library =="
  make -C "$WORK/$library" PREFIX="$PREFIX" OPTCFLAGS="-m32" install
done

for archive in libwapcaplet.a libparserutils.a libhubbub.a libcss.a; do
  test -s "$PREFIX/lib/$archive"
  objdump -f "$PREFIX/lib/$archive" | grep -q "file format elf32-i386"
  echo "Built i386 $PREFIX/lib/$archive"
done

test -s "$PREFIX/include/hubbub/parser.h"
test -s "$PREFIX/include/libcss/libcss.h"

gcc -m32 -std=c99 -Wall -Wextra -Werror \
  -I"$PREFIX/include" "$ROOT/tools/hubbub-smoke.c" \
  -L"$PREFIX/lib" -Wl,--start-group \
  -lhubbub -lparserutils -lwapcaplet -Wl,--end-group \
  -o "$WORK/hubbub-smoke"
"$WORK/hubbub-smoke"

echo "NetSurf HTML5 parser and CSS libraries built as 32-bit i386 static archives."
