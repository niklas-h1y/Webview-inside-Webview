#!/usr/bin/env bash
# Link the real HTML5/DOM engine into the freestanding guest C module.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${RUNNER_TEMP:-/tmp}/webviewos-netsurf"
PREFIX="$WORK/install-i386"
BUILD="$ROOT/build"
mkdir -p "$BUILD"

for archive in libdom.a libhubbub.a libparserutils.a libwapcaplet.a libcss.a; do
  test -s "$PREFIX/lib/$archive"
done

COMMON_FLAGS=(
  -m32 -march=i386 -Os -flto -ffreestanding -fno-pic -fno-pie
  -fno-stack-protector -fno-asynchronous-unwind-tables
  -fno-unwind-tables -fno-builtin -ffunction-sections -fdata-sections
  -Wall -Wextra -Werror
)

gcc "${COMMON_FLAGS[@]}" -I"$PREFIX/include" \
  -c "$ROOT/guest/kernel.c" -o "$BUILD/kernel-c.o"
gcc "${COMMON_FLAGS[@]}" -I"$PREFIX/include" -I"$WORK/libdom/bindings" \
  -c "$ROOT/guest/netsurf_engine.c" -o "$BUILD/netsurf-engine.o"
gcc "${COMMON_FLAGS[@]}" \
  -c "$ROOT/guest/netsurf_runtime.c" -o "$BUILD/netsurf-runtime.o"
gcc "${COMMON_FLAGS[@]}" -c "$ROOT/guest/soft3d.c" -o "$BUILD/soft3d.o"
gcc "${COMMON_FLAGS[@]}" -c "$ROOT/guest/dns.c" -o "$BUILD/dns.o"
gcc "${COMMON_FLAGS[@]}" -c "$ROOT/guest/udp.c" -o "$BUILD/udp.o"

gcc -std=c99 -Wall -Wextra -Werror \
  "$ROOT/tests/dns-smoke.c" "$ROOT/guest/dns.c" \
  -o "$BUILD/dns-smoke"
"$BUILD/dns-smoke"

gcc -std=c99 -Wall -Wextra -Werror \
  "$ROOT/tests/udp-smoke.c" "$ROOT/guest/udp.c" \
  -o "$BUILD/udp-smoke"
"$BUILD/udp-smoke"

gcc -std=c99 -Wall -Wextra -Werror \
  "$ROOT/tests/soft3d-smoke.c" "$ROOT/guest/soft3d.c" \
  -o "$BUILD/soft3d-smoke"
"$BUILD/soft3d-smoke"

gcc -m32 -nostdlib -no-pie -ffreestanding -fno-pic -fno-pie \
  -fno-stack-protector -fno-builtin -flto \
  -Wl,-T,"$ROOT/guest/kernel.ld" \
  -Wl,-Map="$BUILD/kernel-c.map" -Wl,--gc-sections -Wl,--build-id=none \
  -o "$BUILD/kernel-c.elf" \
  "$BUILD/kernel-c.o" "$BUILD/netsurf-engine.o" "$BUILD/netsurf-runtime.o" "$BUILD/soft3d.o" "$BUILD/dns.o" "$BUILD/udp.o" \
  -L"$PREFIX/lib" -Wl,--start-group \
  -ldom -lhubbub -lparserutils -lwapcaplet -lcss -Wl,--end-group -lgcc

echo "== Verify guest entry point =="
nm -n "$BUILD/kernel-c.elf" | grep ' c_kernel_entrytruncate -s 524288 "$BUILD/kernel-c.bin"

nm -n "$BUILD/kernel-c.elf" | awk '$1 == "00100000" && $3 == "c_kernel_entry" { found = 1 } END { exit !found }' || {
  echo "ERROR: c_kernel_entry is not linked at 0x00100000" >&2
  grep -n 'c_kernel_entry' "$BUILD/kernel-c.map" || true
  exit 1
}
echo "== Verify guest module has no unresolved symbols =="
undefined="$(nm -u "$BUILD/kernel-c.elf")"
if [ -n "$undefined" ]; then
  printf '%s\\n' "$undefined" >&2
  exit 1
fi
objcopy -O binary "$BUILD/kernel-c.elf" "$BUILD/kernel-c.bin"
size="$(stat -c%s "$BUILD/kernel-c.bin")"
echo "Linked NetSurf guest C module: $size bytes (padded to 512 KiB for relocation)"
echo "BSS range:"
nm -n "$BUILD/kernel-c.elf" | grep -E '__bss_(start|end)'
test "$size" -gt 0
if [ "$size" -gt 524288 ]; then
  echo "ERROR: guest C module is $size bytes; bootloader relocation window is 524288 bytes" >&2
  exit 1
fi
truncate -s 524288 "$BUILD/kernel-c.bin"
