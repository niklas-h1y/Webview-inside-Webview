# WebViewOS

WebViewOS is a browser-hosted x86 emulator running a purpose-built, assembly-first guest operating system. The project is a **static website/PWA** hosted on GitHub Pages. It is not a desktop application.

## Architecture

- The website is the host interface and runs v86 directly in the page.
- The guest is a custom x86 boot sector and real-mode assembly kernel.
- The guest is packaged as an El Torito bootable ISO and loaded by v86.
- The guest display is rendered by v86 into the page's canvas/text screen.
- There are no iframes, nested browser windows, Electron, or Tauri.

## Current OS milestone

The current kernel enables A20, loads a flat GDT, enters 32-bit protected mode, collects a BIOS E820 memory map, initializes a basic 4 KiB physical-frame allocator, enables a 4 MiB identity map using paging, writes directly to VGA text memory, and polls the PS/2 keyboard for a minimal shell. The `mem` and `alloc` shell commands exercise the initial memory manager. The next kernel stage initializes an IDT, exception handlers, remapped PIC, PIT timer, and an IRQ-driven keyboard ring buffer. The kernel reports `WEBVIEW_OS_BOOTED` over emulated COM1 during the boot transition.

This is an early kernel bring-up, **not yet a web browser**. The next milestones are protected-mode memory management, graphics/framebuffer support, interrupt and input drivers, networking, and then integration of a browser engine. A modern browser engine cannot realistically be recreated in assembly alone; the OS can remain assembly-first while a browser engine is integrated as a separate component.

## Build and deploy

GitHub Actions assembles the boot sector and kernel with NASM, creates a 1.44 MB El Torito floppy-emulation image, wraps it in an ISO, splits it into 4 MB chunks for static hosting, downloads the v86 runtime/BIOS assets, and deploys the site to GitHub Pages.

The site remains static: no server-side application, backend, or desktop wrapper is introduced.
