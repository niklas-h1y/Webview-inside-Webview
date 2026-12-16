# WebViewOS Development Plan

WebViewOS remains a **static website/PWA on GitHub Pages**. v86 runs the custom x86 guest in the page. No iframes, Electron, Tauri, or backend are part of the architecture.

## Milestones

- [x] **1. Bootloader and real-mode kernel** — boot from the custom image and display kernel output.
- [x] **2. Interactive shell (0.2)** — keyboard input, prompt, and basic commands.
- [x] **3. 32-bit Protected Mode** — enable A20, load a Global Descriptor Table (GDT), set CR0.PE, and transfer execution to a 32-bit kernel entry point. Keep a basic text console and shell working after the transition.
- [ ] **4. Memory management** — establish a safe memory map, physical page/frame allocation, and paging.
- [ ] **5. Interrupt and input handling** — install an IDT, exception handlers, PIC/PIT support, and reliable keyboard input.
- [ ] **6. Graphics output** — add a framebuffer or graphics mode and a basic drawing layer.
- [ ] **7. Storage and filesystems** — provide a small filesystem interface for kernel and browser assets.
- [ ] **8. Networking** — implement or integrate the network-device and TCP/IP layers needed by the browser.
- [ ] **9. Browser engine integration** — evaluate a compatible existing engine/runtime and port or adapt the required platform interfaces.
- [ ] **10. First webpage** — render a small HTML page, then incrementally add CSS, JavaScript, navigation, and web compatibility.

## Milestone 4 implementation details

- BIOS E820 memory-map collection (up to 32 entries) runs in real mode before the BIOS handoff.
- A basic 4 KiB physical-frame allocator uses usable E820 memory above 2 MiB, reserving low memory for the boot environment and kernel structures.
- The kernel builds an identity-mapped 4 MiB page table and enables paging.
- Implementation is pushed; build and guest-side verification are still pending.
- Shell commands `mem` and `alloc` report memory status and allocate a test frame. This is an initial allocator, not yet a full virtual-memory manager; reclaiming, multiple discontiguous memory regions, and page permissions remain future work.

## Browser milestone strategy

The first visible browser milestone is a small HTML page rendered by an integrated engine, not a complete modern browser written from scratch. A production browser engine is far too large to recreate realistically in assembly. The OS can remain assembly-first while a suitable engine and supporting runtime are integrated as separate components.

## Current implementation notes

- The guest kernel is assembled with NASM and booted by v86.
- The guest image is built and deployed by GitHub Actions.
- GitHub Pages hosts only static assets; runtime networking and browser capabilities must work within that constraint.
- A milestone is marked complete only after the build/deploy pipeline succeeds and the behavior is verified.
