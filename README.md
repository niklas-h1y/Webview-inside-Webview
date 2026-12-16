# Webview VM Lab

A browser-hosted x86 PC built with [v86](https://github.com/copy/v86), plus a small in-browser 16-bit assembly studio that exports bootable floppy IMG and El Torito ISO images.

## What it is

- **Virtual machine:** boots a user-selected floppy IMG or CD-ROM ISO using v86.
- **WebView browser:** an embedded browser view for HTTP/HTTPS sites, with address bar, back/forward, reload and open-in-new-tab. This is a sandboxed iframe using the browser engine of the host browser—not a separate Chromium/Android WebView runtime. Some sites prohibit embedding via CSP or X-Frame-Options; open those in a new tab. v86 itself emulates an x86 PC, not Android WebView.
- **Assembly studio:** assembles a documented subset of 16-bit x86 real-mode instructions and writes raw BIN, 1.44 MB floppy IMG, or El Torito bootable ISO.
- **COM1 console:** sends and receives serial data through v86 serial port 0.

## Runtime assets

Add a compatible v86 distribution and firmware (not bundled):

```
v86/build/libv86.js
v86/build/v86.wasm
v86/bios/seabios.bin
v86/bios/vgabios.bin
```

The default boot image is `images/disk.img`; alternatively use Load image to select a local `.img` or `.iso`.

## Assembly studio

Open Assembly Studio, edit `boot.asm`, choose IMG or ISO, then Assemble & build. The generated boot sector is loaded by BIOS at physical address 0x7C00 and receives the 0x55AA signature.

Supported syntax/instructions: `bits 16`, `org`, labels, `db`, `dw`, `nop`, `hlt`, `cli`, `sti`, `int imm8`, short `jmp label`, `mov 16-bit-register,imm16`, `mov 8-bit-register,imm8`, `xor 16-bit-register,16-bit-register`, `test al,al`, and `lodsb`. This is a small educational assembler, **not NASM**. It does not support macros, includes, expressions, relocations, protected mode, or arbitrary x86 opcodes. Boot code is limited to 510 bytes.

IMG output is a 1.44 MB floppy image. ISO output is an ISO9660 image with an El Torito boot catalog and no-emulation boot entry. Firmware and v86 versions vary; test generated media in the target emulator.

## Run

Serve over HTTPS or localhost, e.g.:

```bash
python3 -m http.server 8000
```

Then open `http://localhost:8000`. Add the v86 runtime/BIOS assets above before starting the VM.

## Security and licensing

Only boot images you trust. Large images consume browser memory. This repository does not redistribute v86, BIOS firmware, or guest operating systems; obtain them from their respective projects and comply with their licenses.
