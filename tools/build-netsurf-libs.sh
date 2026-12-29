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
  local url="https://github.com/netsurf-browser/$name.git"
  local attempt
  rm -rf "$WORK/$name"
  for attempt in 1 2 3 4 5; do
    echo "Cloning $name (attempt $attempt/5)..."
    if git -c http.version=HTTP/1.1 clone --depth 1 "$url" "$WORK/$name"; then
      return 0
    fi
    rm -rf "$WORK/$name"
    if [ "$attempt" -lt 5 ]; then
      sleep $((attempt * 5))
    fi
  done
  echo "ERROR: unable to clone $name after 5 attempts" >&2
  return 1
}

clone buildsystem
make -C "$WORK/buildsystem" install PREFIX="$PREFIX"

export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="$PREFIX/lib:${LD_LIBRARY_PATH:-}"

clone libwapcaplet
clone libparserutils

# Upstream's UTF-16 encoder assumes conversion always succeeds via assert().
# NDEBUG removes that assertion, leaving the output length potentially
# uninitialized under LTO. Propagate the conversion error instead.
python3 - "$WORK/libparserutils/src/charset/codecs/codec_utf16.c" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
source = path.read_text()
old = "\t\t\tassert(error == PARSERUTILS_OK);"
new = "\t\t\tif (error != PARSERUTILS_OK)\n\t\t\t\treturn error;"
count = source.count(old)
if count != 2:
    raise SystemExit(f"Expected 2 UTF-16 encoder assertions, found {count}")
path.write_text(source.replace(old, new))
PY

clone libhubbub
clone libdom
clone libcss

# LTO also sees output parameters inside the upstream charset reader. Initialise
# its temporary enum value so an early input-stream failure cannot expose
# indeterminate state to the DOM binding.
python3 - "$WORK/libhubbub/src/parser.c" "$WORK/libdom/bindings/hubbub/parser.c" <<'PY'
import pathlib
import sys

hubbub = pathlib.Path(sys.argv[1])
source = hubbub.read_text()
old = "\tuint32_t src;"
new = "\tuint32_t src = 0;"
if source.count(old) != 1:
    raise SystemExit("Expected one Hubbub charset output temporary")
hubbub.write_text(source.replace(old, new))

parser = pathlib.Path(sys.argv[2])
source = parser.read_text()
old = "\tstruct dom_document_type *dtype;"
new = "\tstruct dom_document_type *dtype = NULL;"
if source.count(old) != 1:
    raise SystemExit("Expected one DOM doctype pointer declaration")
source = source.replace(old, new)
old = "\thubbub_charset_source source;"
new = "\thubbub_charset_source source = HUBBUB_CHARSET_TENTATIVE;"
if source.count(old) != 1:
    raise SystemExit("Expected one Hubbub charset-source declaration")
parser.write_text(source.replace(old, new))
PY

# LTO diagnoses several legacy upstream locals whose values are only
# conditionally assigned along error paths. Give them conservative defaults;
# this avoids undefined reads without relaxing -Werror for the guest.
python3 - "$WORK/libdom/bindings/hubbub/parser.c" "$WORK/libdom/src/core/node.c" <<'PY'
import pathlib
import sys

parser = pathlib.Path(sys.argv[1])
source = parser.read_text()
old_source = "\thubbub_charset_source source;"
new_source = "\thubbub_charset_source source = HUBBUB_CHARSET_TENTATIVE;"
if source.count(old_source) != 1:
    raise SystemExit("Expected one Hubbub charset-source declaration")
parser.write_text(source.replace(old_source, new_source))

node = pathlib.Path(sys.argv[2])
source = node.read_text()
replacements = [
    ("\tbool has;\n\n\tUNUSED(node);",
     "\tbool has = false;\n\n\tUNUSED(node);"),
    ("\tbool has;\n\n\tdom_implementation_has_feature",
     "\tbool has = false;\n\n\tdom_implementation_has_feature"),
]
for old_text, new_text in replacements:
    if source.count(old_text) != 1:
        raise SystemExit("Expected one DOM feature-result declaration")
    source = source.replace(old_text, new_text)
node.write_text(source)
PY

# The guest initially supports UTF-8/UTF-16 and common single-byte charsets;
# avoid iconv, which would otherwise pull in a host libc dependency.
printf 'CFLAGS += -DWITHOUT_ICONV_FILTER\n' > "$WORK/libparserutils/Makefile.config.override"

# WebViewOS uses the Hubbub HTML parser binding, not the optional Expat binding.
printf 'WITH_EXPAT_BINDING := no\n' > "$WORK/libdom/Makefile.config.override"

for library in libwapcaplet libparserutils libhubbub libdom libcss; do
  echo "== Building $library =="
  make -C "$WORK/$library" PREFIX="$PREFIX" \
    OPTCFLAGS="-Os -flto -DNDEBUG -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -U__OPTIMIZE__ -m32 -ffreestanding -fno-builtin -fno-stack-protector -fno-pic -fno-pie -ffunction-sections -fdata-sections -fno-asynchronous-unwind-tables -fno-unwind-tables" install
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
  -I"$PREFIX/include" -I"$WORK/libdom/bindings" \
  "$ROOT/tools/netsurf-engine-smoke.c" "$ROOT/guest/netsurf_engine.c" \
  "$ROOT/guest/netsurf_runtime.c" -L"$PREFIX/lib" -Wl,--start-group -ldom -lhubbub -lparserutils \
  -lwapcaplet -lcss -Wl,--end-group -o "$WORK/netsurf-engine-smoke"
"$WORK/netsurf-engine-smoke"

gcc -m32 -std=c99 -Wall -Wextra -Werror \
  -I"$PREFIX/include" "$ROOT/tools/libcss-smoke.c" \
  -L"$PREFIX/lib" -Wl,--start-group -lcss -lparserutils -lwapcaplet \
  -Wl,--end-group -o "$WORK/libcss-smoke"
"$WORK/libcss-smoke"

# Prove every object in the upstream archives can link without a host libc.
# GCC's compiler support library is retained for 64-bit integer division helpers.
gcc -m32 -nostdlib -no-pie -ffreestanding -fno-pic -fno-pie \
  -fno-stack-protector -fno-builtin -Wl,-e,_start \
  -Wl,--build-id=none -o "$WORK/netsurf-link-smoke" \
  "$ROOT/tools/netsurf-link-smoke.c" "$ROOT/guest/netsurf_runtime.c" \
  -Wl,--whole-archive "$PREFIX/lib/libwapcaplet.a" \
  "$PREFIX/lib/libparserutils.a" "$PREFIX/lib/libhubbub.a" \
  "$PREFIX/lib/libdom.a" "$PREFIX/lib/libcss.a" \
  -Wl,--no-whole-archive -lgcc
echo "PASS: all NetSurf archive objects link with the freestanding guest runtime."

echo "== i386 archive sizes =="
du -b "$PREFIX"/lib/*.a

echo "== External symbols required by NetSurf components =="
ld -m elf_i386 -r -o "$WORK/netsurf-libs-combined.o" \
  --whole-archive "$PREFIX"/lib/libwapcaplet.a \
  "$PREFIX"/lib/libparserutils.a "$PREFIX"/lib/libhubbub.a \
  "$PREFIX"/lib/libdom.a "$PREFIX"/lib/libcss.a --no-whole-archive
nm -u "$WORK/netsurf-libs-combined.o" | awk '{ print $2 }' | sort -u
echo "NetSurf HTML5 parser, DOM, and CSS libraries built as 32-bit i386 static archives."
