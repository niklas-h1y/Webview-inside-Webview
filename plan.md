# WebViewOS Development Plan

WebViewOS remains a **static website/PWA on GitHub Pages**. v86 runs the custom x86 guest in the page. No iframes, Electron, Tauri, or backend are part of the architecture.

## Milestones

- [x] **1. Bootloader and real-mode kernel** — boot from the custom image and display kernel output.
- [x] **2. Interactive shell (0.2)** — keyboard input, prompt, and basic commands.
- [x] **3. 32-bit Protected Mode** — enable A20, load a Global Descriptor Table (GDT), set CR0.PE, and transfer execution to a 32-bit kernel entry point. Keep a basic text console and shell working after the transition.
- [x] **4. Memory management** — establish a safe memory map, physical page/frame allocation, and paging.
- [x] **5. Interrupt and input handling** — install an IDT, exception handlers, PIC/PIT support, and reliable keyboard input.
- [x] **6. Graphics output** — activate a VBE linear framebuffer, map it into the 32-bit address space, and provide a bitmap-font console with working line breaks and keyboard-driven shell output.
- [x] **7. Storage and filesystems** — implement a read-only in-memory VFS catalogue with path-aware file lookup, ls, and cat; verify both built-in files from the live graphics shell.
- [x] **8. Network interface bring-up** — detect and initialize v86's emulated NE2000 adapter, read its MAC address, and configure its receive ring (guest-verified: `net` reports successful initialization).
- [ ] **9. Guest networking foundation** *(in progress; not yet end-to-end verified)* — establish reliable guest packet I/O and determine a practical HTTP/HTTPS transport. The existing NE2000 driver and protocol experiments are not proof of working Internet access.
- [ ] **10. C/C++ development foundation** — add a freestanding 32-bit C toolchain, kernel C runtime/ABI, linker integration, and a small C module called from the assembly kernel. Add C++ only after constructors, exceptions/RTTI policy, and runtime support are deliberately defined.
- [ ] **11. Browser-engine feasibility spike** — evaluate lightweight, embeddable engines against the actual 32-bit x86/v86 constraints. Prototype one engine's parser/layout/render pipeline before choosing a port. Prefer reusing an existing engine over writing a complete engine from scratch.
- [ ] **12. Native guest browser surface** — keep the current PWA browser UI, but replace the text-extraction bridge progressively with a guest-side document model, layout, font and image rendering, and hit-testing in the guest framebuffer.
- [ ] **13. Browser interaction and web platform** — connect PS/2 mouse and keyboard to links, buttons, forms, scrolling, focus, and text input; add image decoding, CSS, JavaScript, storage, cookies, TLS, and navigation in staged, testable increments.
- [ ] **14. Compatibility and security** — test representative sites and document unsupported features. Aim for broad compatibility, but do not promise every site: authentication, DRM, browser security policies, modern APIs, and resource limits can still prevent some pages from working.

## Milestone 4 implementation details

- BIOS E820 memory-map collection (up to 32 entries) runs in real mode before the BIOS handoff.
- A basic 4 KiB physical-frame allocator uses usable E820 memory above 2 MiB, reserving low memory for the boot environment and kernel structures.
- The kernel builds an identity-mapped 4 MiB page table and enables paging.
- Verified in the running guest: mem reports the E820 map and active 4 MiB identity map; alloc returns a 4 KiB frame at 0x02000000.
- This is an initial physical allocator, not yet a full virtual-memory manager: allocated frames above the current 4 MiB identity map are not yet mapped for kernel access. Reclaiming, multiple discontiguous memory regions, and page permissions remain future work.

## Milestone 5 implementation (verified)

- A 256-entry IDT is initialized with CPU exception gates and IRQ0/IRQ1 gates.
- CPU exceptions print a fatal diagnostic and halt instead of silently triple-faulting.
- The 8259 PIC is remapped to vectors 0x20/0x28; only timer and keyboard IRQs are unmasked.
- PIT channel 0 is configured for approximately 100 Hz.
- Keyboard input is handled through an IRQ-fed ring buffer; the shell sleeps with hlt while waiting for input.
- Guest verification confirms the shell accepts keyboard input through the IRQ-fed queue and ticks reports an advancing PIT counter. Exception-fault injection remains a future robustness test.

## Milestone 6 implementation (verified)

- Added a real-mode VBE controller-information query before entering protected mode; the BIOS information block is stored at physical address 0x6000 for later inspection.
- Added the gfx shell command to report whether the VBE controller probe succeeded.
- Added real-mode VBE mode-list enumeration and queries for supported direct-color modes with a linear framebuffer; the kernel prefers 32 bpp and accepts 24 bpp as a fallback.
- Added a real-mode VBE mode switch and copied the BIOS 8x8 font into low memory before leaving real mode.
- Added a 4 MiB page-table window at virtual 0xE0000000 for the framebuffer.
- Added a basic 8x8 bitmap-font graphics console for 24/32-bpp modes, including text output, line wrapping, and clearing.
- Build and deployment succeeded, and guest-side verification confirms clean line breaks, readable bitmap-font output, and a working shell prompt. Cursor rendering and scrolling are follow-up polish.

## Milestone 7 implementation (verified)

- Added a read-only in-memory filesystem catalogue containing /README.TXT and /SYSTEM/INFO.TXT.
- ls lists both paths; cat supports an optional exact path argument and reads either file. Unknown paths return a not-found message.
- Graphics-mode keyboard input is echoed to the framebuffer, and backspace editing works.
- Guest verification: the supplied seventeenth screenshot shows cat /SYSTEM/INFO.TXT printing the system information (32-bit protected mode, VBE linear framebuffer, read-only in-memory VFS) and returning to the prompt without errors.
- This is an in-memory read-only VFS, not disk-backed storage. HTML asset loading, directory traversal, file creation, and writable storage are future work.

## Browser product direction

The product goal is a browser-like experience inside WebViewOS: keep the current PWA browser interface and guest viewport, let the user navigate to ordinary website URLs, and render pages as actual webpages rather than extracting their text into a terminal-like view.

The current browser UI is considered good and should be preserved. Work should focus on replacing the implementation behind it, not redesigning the address bar, controls, diagnostics, or overall layout.

A standalone browser navigation model avoids iframe embedding restrictions such as a site's frame-ancestors or X-Frame-Options policy. It does **not** remove normal browser constraints: HTTPS/TLS, authentication, cookies, CORS for host-side fetches, site security checks, DRM, browser APIs, and resource limits still matter. The long-term target is broad compatibility, not a guarantee that every website will work.

### Architecture decision

- Keep the existing NASM boot path and low-level x86 hardware code. Assembly remains responsible for bootstrapping, interrupt entry/exit, and hardware-specific routines where appropriate.
- Introduce freestanding 32-bit C as the primary language for new kernel subsystems and browser support code. Add a cross-compiler and linker flow, define calling conventions and memory/runtime interfaces, and prove mixed NASM/C calls with a small guest test before porting larger components.
- Treat C++ as a later, deliberate option. Before using it, define the ABI and support policy for global constructors, allocation, exceptions, RTTI, and standard-library dependencies. Do not imply that installing a compiler alone provides a usable C++ runtime.
- Prefer integrating an established lightweight browser engine or reusable engine components. Do not attempt to recreate a modern browser in assembly or build a complete engine from scratch as the first approach.
- Keep the PWA as the launcher, browser chrome, static asset host, and diagnostics surface. The guest framebuffer remains the target for native guest page rendering and input.
- Keep the existing host DOM/text adapter only as a temporary compatibility/demo path. It is not the final browser architecture.

### Browser engine evaluation

The first engine task is a time-boxed feasibility spike, not an immediate large port. Evaluate candidate engines for:
- 32-bit x86 support and realistic memory/CPU use under v86.
- Ability to build without a full desktop Linux/Windows/macOS environment.
- Portability of the platform layer: framebuffer output, timers, memory allocation, files, networking, and input.
- HTML parsing and CSS layout maturity; font and image support.
- JavaScript availability and its runtime cost.
- License, maintenance status, build complexity, and dependency footprint.

A lightweight C engine such as NetSurf is a candidate to investigate, not a preselected dependency or a claim of modern-site compatibility. Large desktop engines (for example Chromium-class engines) are not assumed to be practical inside this 32-bit emulated guest. Record build results and blockers before choosing an engine.

### Browser implementation sequence

1. **C toolchain proof:** compile and link a tiny freestanding i386 C module with the existing NASM kernel; call it from the guest and verify output.
2. **Runtime/platform layer:** provide the minimum C library/runtime primitives, allocator hooks, clock/timer, framebuffer surface, file/resource access, and a clean platform API.
3. **Engine spike:** build or cross-compile one candidate parser/layout engine in isolation; measure image size, RAM use, and execution time under v86.
4. **Guest rendering:** render a controlled HTML/CSS test page directly into the guest framebuffer, with no host-side text extraction. Add glyph/font metrics, boxes, backgrounds, borders, and image surfaces incrementally.
5. **Input and navigation:** map guest mouse coordinates and button transitions to page hit-testing; support links, focus, text inputs, forms, keyboard events, and scrolling.
6. **Networking and web platform:** connect the engine to a reliable URL loader and then add HTTP/HTTPS, TLS certificate validation, redirects, cookies, cache, image/font resources, and JavaScript according to the chosen engine's capabilities.
7. **Compatibility testing:** use a fixed suite of simple static pages first, then CSS-heavy pages, forms, and JavaScript sites. Track failures by feature and keep the PWA diagnostics useful.

A milestone is complete only after the guest actually renders or interacts with the feature and the result is verified. A successful compile, downloaded source archive, host-side preview, or text-only extraction is not evidence that the guest browser engine works.

## Current implementation notes

- The guest kernel is assembled with NASM and booted by v86.
- The guest image is built and deployed by GitHub Actions.
- GitHub Pages hosts only static assets; runtime networking and browser capabilities must work within that constraint.
- A milestone is marked complete only after the build/deploy pipeline succeeds and the behavior is verified.


## Milestone 8 implementation (NE2000 interface bring-up)

- Configured v86 with its emulated NE2000/RTL8390 PCI adapter and secure WebSocket relay backend.
- Added PCI enumeration for the emulated Realtek-compatible adapter, enabled PCI I/O decoding, reset the NIC, read its PROM MAC address, configured the receive ring and station address, and started the receiver.
- Added `net` diagnostics and `ipconfig` output.
- Fixed the remote-DMA timeout by matching the actual v86 NE2000 implementation: v86 raises the remote-DMA-complete (RDC) status only after the guest drains the data port for the programmed byte count. The driver previously waited for RDC before reading the PROM, so it deadlocked on every initialization. It now reads all 16 PROM words first and polls RDC afterward.
- The implementation is built and deployed by the Pages workflow. Guest verification now confirms `NE2000 initialized; receive ring configured.` The network interface milestone is complete; internet connectivity is not yet available because packet processing and higher-level protocols remain to be implemented.

## Milestone 9 implementation (in progress)

- Added a polled NE2000 receive-ring reader. It checks CURR/BNRY, fetches the four-byte packet header with remote DMA, waits for RDC only after draining the programmed transfer, validates the receive status/next-page/length fields, and advances BNRY with ring wrap handling.
- Corrected the remote-DMA start-address register order for packet-header reads: RSAR0 receives the low address byte (zero at a page boundary) and RSAR1 receives the ring page. This was cross-checked against the v86 NE2000 register implementation; the initial sequence had these two bytes reversed.
- Added the `netstat` shell command to poll one queued receive header and report accepted and invalid packet-header counters. The first guest test returned zero received frames and zero invalid headers; this confirms no malformed packet was observed, but does not yet prove reception because the guest had not generated traffic.
- Added bounded remote-DMA copying of complete Ethernet payloads from the receive ring into a 1,518-byte kernel buffer. The copy starts after the four-byte ring header, excludes the CRC from the copied payload, handles odd-length word-mode transfers, waits for RDC only after draining the data port, and leaves ring advancement to the caller.
- Added initial Ethernet EtherType classification and `netstat` counters for ARP, IPv4, and other Ethernet frames. This is classification only; ARP/IPv4 protocol handling and transmit support are not implemented yet.
- Added an NE2000 remote-DMA transmit path and an `arp` diagnostic command. It builds a correctly formatted 60-byte broadcast ARP request (source MAC from the NIC, sender IPv4 0.0.0.0, documentation-only target 192.0.2.1), writes it to TX page 0x40, starts transmission, and checks TX/RDC completion. `netstat` now reports transmitted frames and TX errors. Build and live guest verification are pending; this diagnostic does not claim DHCP or Internet connectivity.
- Polling is used before enabling the NIC's PCI IRQ line, keeping the first receive implementation independent of IRQ10/PIC cascade handling.
- Next: verify frame copying with real guest traffic, implement Ethernet transmission and ARP request/reply handling, then IPv4. Keep DHCP, DNS, TCP, and HTTP as subsequent layers; do not report internet connectivity until end-to-end guest tests pass.

- Follow-up guest test exposed a stale-image delivery issue: the service worker cached v86's split `linux-<start>-<end>.iso` chunks even though it bypassed caching for the unsplit `linux.iso`. Updated the cache version and explicitly bypassed caching for every split guest-image chunk, so deployments cannot keep serving an older kernel from the PWA cache.

## Milestone 9 scope

- Consume received Ethernet frames from the NIC ring and add the required interrupt/polling path.
- Implement ARP, IPv4, DHCP, DNS, TCP, and HTTP incrementally.
- v86's relay transports Ethernet frames; WebViewOS remains responsible for the guest-side network protocols.

- Follow-up: strengthened service-worker update delivery after the first cache-bypass fix did not reach the guest test browser. Registration now disables the browser HTTP cache for service-worker script updates and explicitly calls `registration.update()`; the PWA cache version is bumped again to v4. This addresses stale service-worker script delivery as well as stale split ISO chunks.

- Follow-up delivery hardening: the split ISO request bypass now uses `cache: "no-store"` as well as bypassing service-worker CacheStorage. This prevents the browser's own HTTP cache from reusing an old response for stable `linux-<start>-<end>.iso` URLs after deployment. Re-test the guest kernel version/output after the next Pages deployment.


- Follow-up: confirmed the guest's NE2000 transmit-completion counter increments by exactly one for one `arp` diagnostic command, with no transmit error reported. This verifies NIC-side frame transmission, not remote delivery.
- Added initial ARP packet validation and request/reply accounting to the receive path. Valid ARP requests are now answered when their target IPv4 address matches the guest's configured address; the guest currently has no configured IPv4 address, so this reply path remains dormant until DHCP assigns one. `netstat` exposes ARP request, reply, and malformed-packet counters. Build and live receive/reply verification are pending.

- Follow-up: changed the polled receive routine to drain up to 16 queued frames per invocation instead of only one. This bounded batch improves burst handling for multi-packet exchanges (such as DHCP) while ensuring a continuous stream cannot monopolize the shell. Build verification is running; live receive traffic is not yet demonstrated.


- Follow-up: added IPv4 packet validation (version, IHL, total length, fragmentation policy, and header checksum) and UDP length/port validation for DHCP server-to-client datagrams. Malformed IPv4/UDP packets are counted separately.
- Added an initial DHCP client. It builds broadcast DHCPDISCOVER and DHCPREQUEST Ethernet/IPv4/UDP/BOOTP frames, computes the IPv4 header checksum, includes the transaction ID/client MAC/requested address/server identifier, and uses variable-length NE2000 transmission. It validates BOOTREPLY identity, transaction ID, client hardware address, DHCP cookie and options, then records the offered IPv4 address, subnet mask, router and DNS server from an ACK.
- Added the dhcp shell command, expanded ipconfig to show the lease details, and extended netstat with DHCP frame/OFFER/ACK/malformed counters.
- Added periodic receive-ring polling while the shell is idle (PIT wakeups), so asynchronous network responses can be consumed without repeatedly running netstat.
- The current kernel assembles within the boot image limit and the Pages build/deployment succeeded. DHCP has not yet been verified in the live guest; milestone 9 remains in progress until a real lease and subsequent end-to-end traffic are confirmed.

- First live DHCP attempt booted the guest but timed out without acquiring a lease. Added an automatic failure summary to the `dhcp` command (RX frames/drops, IPv4 frames/errors, matching DHCP replies/OFFERs/invalid replies, and TX frames/errors) so the next run identifies which layer is failing. DHCP remains unverified; do not proceed to DNS/TCP/HTTP until the guest receives a lease.

- DHCP test on the WebSocket relay path: guest TX counter increased but RX frames remained zero, so no replies reached the NIC (not a DHCP parser rejection). Switched v86 to its built-in `fetch` backend with explicit virtual router/guest addressing; this backend synthesizes DHCP/ARP/DNS and translates guest HTTP traffic through browser Fetch. External HTTP access remains subject to browser CORS unless a CORS proxy is configured. Awaiting live guest verification of the new backend.


## WebView browser test mode
- Added a `webview` shell command that switches the guest console into a persistent browser-test mode, clears the guest framebuffer, and reports the active framebuffer width and height.
- Added `webview>` prompt while in test mode; `exit` returns to the normal `webviewos>` shell.
- VBE mode selection now requires at least 800x600 and retains the existing 4 MiB framebuffer safety limit, giving a native guest viewport comfortably above the 500x500 minimum target.
- This is a guest display/viewport scaffold only. A real HTML/browser engine is still not integrated, so it does not claim to render websites yet.
- Build and runtime verification pending.


## Browser milestone 1 (verified)

- Added a browser-test mode in the guest and a host-to-guest COM1 transfer protocol for length-prefixed documents.
- The PWA fetches the requested URL, parses its HTML with the host browser's DOM parser, and transfers the document content over the emulated UART. The guest kernel receives the bytes and paints visible text directly into its own VBE framebuffer.
- Guest verification confirms the first same-origin HTML demo page is visible in the 800x600 guest display.
- This is an early browser bridge and text renderer, not yet a standalone guest-native HTML engine. JavaScript is removed, CSS layout is not interpreted by the guest, and cross-origin fetches depend on CORS.
- Current next steps: improve document block formatting and whitespace, then add a small CSS subset, image transfer, links and scrolling. Keep the distinction between host-side fetching/DOM parsing and guest-side rendering explicit.


## Browser milestone 2 (link navigation, awaiting guest verification)

- The host-side HTML adapter extracts up to nine unique HTTP/HTTPS links from each page and resolves relative links against the page URL.
- The guest document displays an inline function-key marker beside each link and a compact page-links section at the bottom (F1-F9).
- Pressing the matching function key is intercepted by the PWA and loads that link through the same host-fetch-to-guest-render bridge. This provides basic link navigation without pretending the guest kernel has a native HTML engine.
- Link navigation still depends on browser Fetch/CORS access to the destination. JavaScript, CSS layout, images, and native guest networking are not implemented by this bridge.
- Build/deployment must succeed and the demo link must be opened from the guest display before this milestone is marked verified.


### Mobile link controls

- The PWA now also exposes extracted page links as touch buttons in a compact bar above the guest display.
- Function-key shortcuts remain available on physical keyboards, but mobile users can tap the page-link buttons instead.
- This is a host-side touch control for the same guest-page navigation bridge, not a native guest touchscreen pointer implementation.


## Browser milestone 3 (basic CSS colors)

- Added a small host-side CSS adapter for simple embedded style rules and inline styles. It recognizes a limited set of named, hex, and RGB colors, mapping them to an eight-color guest palette.
- Color changes are transferred as compact style markers over the serial bridge; the guest kernel applies the palette directly while drawing glyph pixels in its VBE framebuffer.
- The first supported CSS property is text color. Layout, font metrics, backgrounds, borders, advanced selectors, and external stylesheets are not yet fully supported.
- The demo includes green/yellow text and a blue heading to make the color path easy to verify.


### CSS color rendering correction

- Fixed the style-marker scope so a CSS color remains active while the element's child text is rendered, then resets after the element closes.
- Added explicit green and yellow demo paragraphs alongside the blue heading for visible verification.


## Browser CSS color milestone (guest-verified)

- The host-side HTML parser now recognizes a small subset of embedded and inline CSS text colors.
- Compact style markers are transferred over the guest serial protocol and interpreted by the x86 kernel while painting glyphs into the VBE framebuffer.
- Guest verification confirmed the demo heading and green/yellow test lines display in their expected colors.
- This is text-color styling only; it is not full CSS layout or a browser engine.
- Next: add basic background-color support using the same marker/palette mechanism, then continue with font sizing and page scrolling.


## Basic font sizing implementation

- Embedded CSS and inline `font-size` values are mapped to the guest's native bitmap font scale.
- The guest renderer supports normal (1x) and enlarged (2x) glyphs; 2x glyphs are drawn as doubled pixels in the actual VBE framebuffer.
- Line height and cursor advance follow the active glyph scale.
- This remains a deliberately small CSS subset: sizes map to 1x or 2x rather than arbitrary browser typography.


## Guest framebuffer scrolling

- Replaced the browser renderer's end-of-screen clear-and-wrap behavior with guest-side framebuffer scrolling.
- When the active 8x8 or 16x16 font line reaches the bottom, the framebuffer is shifted upward by one line and the newly exposed bottom rows are cleared.
- Added a long demo section to exercise scrolling during page rendering.
- This is vertical document scrolling within the guest display; touch/drag scrolling and scrollbars are not implemented yet.


## Current browser status and immediate next work

- The existing browser UI is retained. The PWA fetches or retrieves page content, converts it to a simplified text/markup representation, and transfers it over COM1 to the guest renderer.
- The guest renderer supports bitmap text, a small color/background/font-size subset, automatic framebuffer scrolling, and basic extracted-link navigation. This is a useful prototype and should remain available while the native engine is developed.
- The current bridge is **not** a full browser: it does not provide normal CSS layout, reliable images, page JavaScript, standards-compliant form controls, or general-purpose native website interaction. Reader/host-fetch fallbacks are workarounds for some CORS cases, not a substitute for guest networking.
- The PS/2 mouse input path has been added but still needs live verification and subsequent cursor/hit-testing work. Do not mark mouse-driven webpage interaction complete until a guest click activates a rendered link or control.
- The immediate next engineering task is the C toolchain proof-of-concept. Do not expand the text adapter with more cosmetic rules as a substitute for the engine work.
- The first native-engine acceptance test should be a locally bundled, deterministic HTML page rendered in the guest framebuffer with real element layout (heading, paragraph, link, colored block, and image placeholder). Once that works, move to a simple externally loaded page.

## Current implementation: first freestanding C module (in progress)

- Added `guest/kernel.c` with a minimal freestanding i386 function that has no libc, runtime, global-data, or external-symbol dependencies.
- Updated the GitHub Actions toolchain to compile the C source with GCC's 32-bit i386 target and emit a raw binary module with GNU ld.
- Reserved a fixed 24 KiB region for the existing NASM kernel and linked the C module at physical address `0x16000`; the protected-mode kernel calls it using the i386 cdecl-compatible stack convention and checks a return signature before printing a boot message.
- Extended the floppy boot-sector reads to load 32 KiB so the C module is present in guest memory after the NASM region.
- The six-byte C function was independently compiled and inspected locally; its machine code returns the expected `0x43505242` signature. This validates the tiny module's generated code, not yet its execution inside v86.
- **Status:** the expanded freestanding C module, compact fixed-address linker layout, bootloader image, and GitHub Pages deployment all completed successfully in GitHub Actions (run 273). The guest has not yet been visually tested after these changes.
- Added a first C-side HTML tokenizer smoke test, exposed through the guest shell command `cweb`. It recognizes a deliberately small subset of headings, paragraphs, list items, line breaks, and a few HTML entities, then streams text and existing style markers through a NASM callback into the actual guest framebuffer. The C dispatcher is explicitly linked at physical address `0x16000`, which the kernel calls using cdecl. This is a bring-up parser only, not an HTML5 engine.
- Added strict C compiler warnings and a link-time check that the C object has no undefined external symbols. The parser demo is not considered guest-verified until it is exercised in v86.

## Browser engine research notes

- NetSurf is a promising C-based candidate because its project includes HTML5 parsing (Hubbub), CSS parsing/selection (LibCSS), DOM (LibDOM), image decoders, and a framebuffer frontend. Its JavaScript integration uses Duktape with generated DOM/CSS bindings.
- NetSurf's framebuffer frontend is designed to avoid a desktop GUI toolkit, but that does not make the complete browser drop-in freestanding: the core and frontend have platform, filesystem, font, networking, timer, and allocation dependencies that must be audited and ported.
- The immediate engine spike should build and test isolated parser/layout components first, then measure the dependency and runtime cost before attempting a full browser port. A framebuffer front end is useful architectural evidence, not proof that the complete engine can run in the current kernel.


## Freestanding C runtime and heap foundation (implemented; guest verification pending)

- Added a shared C API header at `guest/include/webviewos.h` and compact linker script `guest/kernel.ld` that guarantees `c_kernel_entry` is the first code at `0x16000`.
- Added freestanding `c_memset`, `c_memcpy`, and `c_strlen` routines plus an 8-byte-aligned bump allocator (`c_malloc`) and reset operation (`c_heap_reset`).
- Reserved physical memory `0x00200000..0x002FFFFF` as a 1 MiB temporary C heap; moved the frame allocator start to `0x00300000` so the regions do not overlap.
- The C HTML smoke-test now copies its source into the guest heap before parsing, exercising the C memory and allocation layer.
- This is a temporary arena allocator for parser bring-up, not a general-purpose malloc/free implementation. A reclaiming allocator and broader virtual-memory mapping remain future work.


## NetSurf native engine component bring-up (in progress)

- Added a reproducible GitHub Actions build for NetSurf's upstream `libwapcaplet`, `libparserutils`, `libhubbub`, `libdom`, and `libcss` components, with 32-bit i386 static archives built using the guest architecture's compiler mode.
- Added `tools/hubbub-smoke.c`, `tools/libdom-smoke.c`, and `tools/libcss-smoke.c`, all compiled and run as 32-bit executables against the built libraries. CI verified Hubbub tokenization and entity decoding, LibDOM construction and traversal of an HTML document tree, and LibCSS parsing of a stylesheet containing colors, font sizes, margins, padding, and borders.
- The first build exposed a missing `gperf` generator dependency; it was added. The i386 build then exposed missing 32-bit libc development headers; `gcc-multilib` and `libc6-dev-i386` were added. The subsequent i386 parser/CSS build and smoke test passed.
- The upstream libraries are currently build artifacts in CI only. They are **not yet linked into the guest kernel** and the guest still uses its small tokenizer. Next work is to connect LibCSS style selection to LibDOM nodes, implement layout/painting, audit the libraries' runtime dependencies, and port the required memory/runtime interfaces into the guest.
- This is a staged engine integration, not yet a browser replacement. The existing browser UI and current guest renderer remain intact while the native engine is developed.
