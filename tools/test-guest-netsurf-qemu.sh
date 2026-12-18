#!/usr/bin/env bash
# Boot the actual 32-bit guest in QEMU and exercise the relocated NetSurf
# renderer before the interactive shell. This catches guest-only failures that
# a hosted smoke test cannot reproduce.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

command -v qemu-system-i386 >/dev/null
test -s build/boot.bin
test -s build/kernel-c.bin
test "$(stat -c%s build/kernel-c.bin)" -eq 524288

nasm -DNETSURF_BOOT_TEST -f bin guest/kernel.asm -o build/kernel-netsurf-test.bin
test "$(stat -c%s build/kernel-netsurf-test.bin)" -le 24576

cp build/kernel-netsurf-test.bin build/kernel-netsurf-test.img.bin
truncate -s 24576 build/kernel-netsurf-test.img.bin
cat build/kernel-c.bin >> build/kernel-netsurf-test.img.bin

dd if=/dev/zero of=build/webviewos-netsurf-test.img bs=512 count=2880 status=none
dd if=build/boot.bin of=build/webviewos-netsurf-test.img conv=notrunc status=none
dd if=build/kernel-netsurf-test.img.bin of=build/webviewos-netsurf-test.img bs=512 seek=1 conv=notrunc status=none

set +e
timeout 15s qemu-system-i386 \
  -machine pc -m 16M \
  -drive file=build/webviewos-netsurf-test.img,format=raw,if=floppy \
  -boot a -display none -serial stdio -monitor none \
  -debugcon file:build/netsurf-debug.log -global isa-debugcon.iobase=0xE9 \
  -no-reboot -no-shutdown \
  >build/netsurf-qemu.log 2>&1
qemu_status=$?
set -e

cat build/netsurf-qemu.log
cat build/netsurf-debug.log 2>/dev/null || true
if grep -q 'NETSURF_BOOT_TEST_PASS' build/netsurf-qemu.log; then
  echo "PASS: the relocated WebViewOS guest parsed and rendered HTML under QEMU."
  exit 0
fi

echo "FAIL: guest-side NetSurf boot test did not report success (QEMU status $qemu_status)." >&2
exit 1
