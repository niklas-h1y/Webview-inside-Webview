#!/usr/bin/env bash
# Boot the real guest, render browser-demo.html from the 3 MiB receive buffer,
# then inject the same length-prefixed COM1 frame used by the browser UI.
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

python3 - <<'PY'
import pathlib
import socket
import subprocess
import sys
import time

port = 43217
qemu = subprocess.Popen([
    "qemu-system-i386", "-machine", "pc", "-m", "16M",
    "-drive", "file=build/webviewos-netsurf-test.img,format=raw,if=floppy",
    "-boot", "a", "-display", "none", "-serial",
    f"tcp:127.0.0.1:{port},server,nowait", "-monitor", "none",
    "-debugcon", "file:build/netsurf-debug.log",
    "-global", "isa-debugcon.iobase=0xE9", "-no-reboot", "-no-shutdown",
], stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)

sock = None
captured = bytearray()

def receive_until(markers, timeout):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            chunk = sock.recv(4096)
            if not chunk:
                break
            captured.extend(chunk)
            for marker in markers:
                if marker in captured:
                    return marker
        except socket.timeout:
            continue
    return None

try:
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        try:
            sock = socket.create_connection(("127.0.0.1", port), timeout=1)
            break
        except OSError:
            time.sleep(0.1)
    if sock is None:
        raise RuntimeError("QEMU COM1 socket did not become available")
    sock.settimeout(0.2)

    marker = receive_until([b"NETSURF_UART_READY"], 25)
    if marker is None:
        raise RuntimeError("Guest did not reach the COM1 browser receive loop")

    html = pathlib.Path("browser-demo.html").read_bytes()
    if len(html) > 65535:
        raise RuntimeError("browser-demo.html exceeds the guest serial frame limit")
    sock.sendall(b"\\x02" + f"{len(html):04X}".encode("ascii") + b"\\n")
    for offset in range(0, len(html), 8):
        sock.sendall(html[offset:offset + 8])
        time.sleep(0.01)

    marker = receive_until([b"WEBVIEW_PAGE_RENDERED", b"WEBVIEW_RENDER_ERROR"], 20)
    print(captured.decode("ascii", errors="replace"))
    pathlib.Path("build/netsurf-debug.log").write_text(
        pathlib.Path("build/netsurf-debug.log").read_text(errors="replace")
        if pathlib.Path("build/netsurf-debug.log").exists() else "",
        errors="replace")
    if marker == b"WEBVIEW_PAGE_RENDERED":
        print("PASS: QEMU received and rendered browser-demo.html over COM1.")
    elif marker == b"WEBVIEW_RENDER_ERROR":
        raise RuntimeError("Native guest renderer failed after receiving the COM1 frame")
    else:
        raise RuntimeError("No completion marker received after COM1 HTML transfer")
finally:
    if sock is not None:
        sock.close()
    qemu.terminate()
    try:
        qemu.wait(timeout=3)
    except subprocess.TimeoutExpired:
        qemu.kill()
        qemu.wait()
PY

cat build/netsurf-debug.log 2>/dev/null || true
