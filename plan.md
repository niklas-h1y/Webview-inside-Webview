# WebViewOS Development Plan

WebViewOS remains a **static website/PWA on GitHub Pages**. v86 runs the custom x86 guest in the page. No iframes, Electron, Tauri, or backend are part of the architecture.

## Milestones

- [x] **1. Bootloader and real-mode kernel** — boot from the custom image and display kernel output.
- [x] **2. Interactive shell (0.2)** — keyboard input, prompt, and basic commands.
- [x] **3. 32-bit Protected Mode** — enable A20, load a Global Descriptor Table (GDT), set CR0.PE, and transfer execution to a 32-bit kernel entry point. Keep a basic text console and shell working after the transition.
- [x] **4. Memory management** — establish a safe memory map, physical page/frame allocation, and paging.
- [x] **5. Interrupt and input handling** — install an IDT, exception handlers, PIC/PIT support, and reliable keyboard input.
- [x] **6. Graphics output** — activate a VBE linear framebuffer, map it into the 32-bit address space, and provide a bitmap-font console with working line breaks and keyboard-driven shell output.
- [ ] **7. Storage and filesystems** — build a minimal read-only filesystem path for guest files and browser assets (in progress: `ls` lists the catalogue; `cat` reads the built-in README; graphics-mode input echo and backspace are enabled).
- [ ] **8. Networking** — implement or integrate the network-device and TCP/IP layers needed by the browser.
- [ ] **9. Browser engine integration** — evaluate a compatible existing engine/runtime and port or adapt the required platform interfaces.
- [ ] **10. First webpage** — render a small HTML page, then incrementally add CSS, JavaScript, navigation, and web compatibility.

## Milestone 4 implementation details

- BIOS E820 memory-map collection (up to 32 entries) runs in real mode before the BIOS handoff.
- A basic 4 KiB physical-frame allocator uses usable E820 memory above 2 MiB, reserving low memory for the boot environment and kernel structures.
- The kernel builds an identity-mapped 4 MiB page table and enables paging.
- Verified in the running guest: `mem` reports the E820 map and active 4 MiB identity map; `alloc` returns a 4 KiB frame at `0x02000000`.
- Shell commands `mem` and `alloc` report memory status and allocate a test frame. The observed first frame was `0x02000000` (32 MiB). This is an initial physical allocator, not yet a full virtual-memory manager: allocated frames above the current 4 MiB identity map are not yet mapped for kernel access. Reclaiming, multiple discontiguous memory regions, and page permissions remain future work.

## Milestone 5 implementation (verified)

- A 256-entry IDT is initialized with CPU exception gates and IRQ0/IRQ1 gates.
- CPU exceptions print a fatal diagnostic and halt instead of silently triple-faulting.
- The 8259 PIC is remapped to vectors 0x20/0x28; only timer and keyboard IRQs are unmasked.
- PIT channel 0 is configured for approximately 100 Hz.
- Keyboard input is moving from controller polling to an IRQ-fed 32-byte ring buffer; the shell sleeps with `hlt` while waiting for input.
- The enlarged kernel builds and deploys successfully. Guest verification confirms the shell accepts keyboard input through the IRQ-fed queue and `ticks` reports an advancing PIT counter (`0x00002E40` in the supplied run). The interrupt subsystem milestone is complete; exception-fault injection remains a future robustness test.

## Milestone 6 implementation (verified)

- Added a real-mode VBE controller-information query before entering protected mode; the BIOS information block is stored at physical address `0x6000` for later inspection.
- Added the `gfx` shell command to report whether the VBE controller probe succeeded, while keeping the current VGA text shell intact.
- Added real-mode VBE mode-list enumeration and queries for supported direct-color modes with a linear framebuffer; the kernel prefers 32 bpp and accepts 24 bpp as a fallback. It records the selected mode's dimensions, pitch, and physical framebuffer address.
- Added a real-mode VBE mode switch using the selected mode with the linear-framebuffer flag, and copied the BIOS 8x8 font into low memory before leaving real mode.
- Added a 4 MiB page-table window at virtual `0xE0000000` for the framebuffer, preserving the physical base's page offset. The kernel now records framebuffer pitch, dimensions, and color depth.
- Added a basic 8x8 bitmap-font graphics console for 24/32-bpp modes, including text output, line wrapping, and clearing. The existing shell routes output to the framebuffer when graphics mode activation succeeds.
- Build and deployment succeeded, and guest-side verification confirms clean line breaks, readable bitmap-font output, and a working shell prompt in the framebuffer. The supplied fourteenth screenshot confirms the graphics console is stable enough to close this milestone. Automatic wrapping currently returns to column zero; cursor rendering and scrolling are follow-up polish.

## Milestone 7 implementation in progress

- Added a read-only in-memory filesystem catalogue with `/README.TXT` and `/SYSTEM/INFO.TXT`; `ls` lists the entries.
- Added `cat` to display the built-in README text.
- Routed typed characters to the graphics framebuffer console and added graphics-mode backspace editing. This makes shell interaction visible in the active display backend.
- Next: add path-aware `cat /README.TXT` and `cat /SYSTEM/INFO.TXT` lookup, visible graphics-mode keyboard echo, and basic backspace editing. Guest verification is still required; disk-backed storage and HTML asset loading remain future work.

## Browser milestone strategy

The first visible browser milestone is a small HTML page rendered by an integrated engine, not a complete modern browser written from scratch. A production browser engine is far too large to recreate realistically in assembly. The OS can remain assembly-first while a suitable engine and supporting runtime are integrated as separate components.

## Current implementation notes

- The guest kernel is assembled with NASM and booted by v86.
- The guest image is built and deployed by GitHub Actions.
- GitHub Pages hosts only static assets; runtime networking and browser capabilities must work within that constraint.
- A milestone is marked complete only after the build/deploy pipeline succeeds and the behavior is verified.
