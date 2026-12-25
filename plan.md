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
- The C toolchain and initial guest HTML5 parser/DOM integration are now complete. The next engineering task is to connect LibCSS selection and computed styles to the DOM renderer, then replace text-only output with box layout.
- The current acceptance test is a locally bundled HTML5 page that exercises headings, paragraphs, lists, links, emphasis, entities, and an image placeholder. First verify that this parser/DOM path boots and runs on-device; the next acceptance test should add real CSS-driven layout before moving to external pages.

## Current implementation: guest HTML5 DOM renderer (integration stage)

- The existing NASM kernel remains the boot and hardware layer; the C engine is linked as a separate freestanding i386 module.
- `guest/netsurf_engine.c` uses NetSurf's Hubbub HTML5 parser and LibDOM to construct and walk a real DOM tree. The `cweb` guest command now renders text from that DOM rather than using the former hand-written tag tokenizer.
- The guest renderer handles basic block separation, heading styles, lists, emphasis, links, line breaks, horizontal rules, and image placeholders. It is still a text-oriented framebuffer renderer, not yet browser-equivalent HTML/CSS layout.
- The HTML5 parser decodes character references and applies HTML parser tree-building behavior. The renderer suppresses head/style/script content and collapses ordinary whitespace.
- The module is linked at physical `0x00100000`. The 506,688-byte binary is padded to a 512 KiB relocation slot, copied from the BIOS staging area before paging setup, and its BSS is explicitly zeroed by the C entry point.
- The boot sector now reads 1,072 floppy sectors for the larger image. Real-mode and protected-mode stacks were moved clear of the staging buffer; the existing first-4-MiB identity map covers the relocated engine and its current 1 MiB heap.
- **Status:** the complete guest engine module, boot sector, kernel image, ISO, and GitHub Pages deployment all built successfully in GitHub Actions (run `50159799169`). The new `cweb` path still needs one live v86/device boot test.

## Browser engine integration next steps

- NetSurf's C components are now built as 32-bit i386 static libraries, and Hubbub + LibDOM are linked into the guest. LibCSS is also built and its stylesheet parser is tested, but CSS selection is not yet connected to DOM nodes in the guest.
- Next: implement LibCSS's selection-handler callbacks for LibDOM nodes, load a small user-agent stylesheet and inline/style-element CSS, then apply computed colors, font sizes, display roles, and margins during rendering.
- After style selection, build a real block/inline layout pass with measured text runs and line wrapping. Then integrate image decoding and hit-testing before attempting JavaScript and general-purpose networking.
- The guest renderer is currently DOM-backed text output with a small set of style markers. It is **not** yet equivalent to a phone browser and does not yet render full CSS boxes, actual images, or page scripts.


## Freestanding C runtime and heap foundation

- `guest/netsurf_runtime.c` provides a freestanding allocator (`malloc/free/calloc/realloc`), memory/string routines, binary search, integer parsing, basic `snprintf` formatting, and the compiler-runtime dependency is supplied by `libgcc`.
- The heap is an 8-byte-aligned first-fit allocator with block splitting and adjacent-free-block coalescing. It is reset between guest HTML renders.
- The current guest heap is still 1 MiB at `0x00200000..0x002FFFFF`; the frame allocator begins at `0x00300000`. This is sufficient for the small bundled HTML test, not yet for arbitrary large websites.
- `tests/netsurf-runtime-smoke.c` exercises allocation, coalescing, calloc/realloc, memory/string operations, integer conversion, and formatting in the 32-bit address model.


## NetSurf native engine integration (parser and DOM linked; CSS/layout pending)

- GitHub Actions builds NetSurf's `libwapcaplet`, `libparserutils`, `libhubbub`, `libdom`, and `libcss` as 32-bit i386 static archives.
- CI tests the upstream parser, DOM tree builder/traversal, CSS stylesheet parser, guest DOM renderer, and freestanding runtime. A whole-archive link test verifies that the upstream components can link against the guest runtime without the host C library.
- `guest/netsurf_engine.c` is now part of the actual guest module and uses Hubbub + LibDOM to parse HTML5 and walk the resulting DOM. `guest/kernel.c` calls it for `cweb`; the old hand-written HTML subset tokenizer has been removed from the guest path.
- LibCSS is built and its parser is tested, but its selector engine is not yet linked into the guest. There is no full CSS cascade, box layout, image decoder, JavaScript engine, or general web networking in the guest yet.
- The guest module is freestanding i386 and links against the custom runtime plus `libgcc`. CI measured the current raw module at 506,688 bytes and verifies the fixed 512 KiB relocation slot.
- **Status:** the NetSurf parser/DOM guest module and expanded boot image compiled successfully; the Pages deployment completed. The next acceptance test is to boot the live image and run `cweb` on the device.

## 3D graphics and browser-independence requirements

The product acceptance target is stronger than displaying a website in an iframe. WebViewOS must own the guest browser's document, JavaScript execution, navigation, input, and page state. It must not depend on embedding the destination site as a host DOM iframe. Using the outer browser only as a graphics-device backend is acceptable: that does not make the destination website an iframe.

3D is a required browser capability, not a stretch goal. However, the current VBE linear framebuffer is only a pixel output surface; it is not a GPU and does not provide hardware-accelerated WebGL.

Implementation stages:

1. **Guest software 3D foundation:** add a bounded software rasterizer with triangle setup, perspective-correct interpolation, depth buffering, texture sampling, and basic lighting. This gives the guest a testable 3D path on the existing framebuffer, but is not expected to deliver high performance.
2. **Virtual graphics device design:** define a versioned, bounds-checked command interface between the guest and the PWA graphics backend. Commands should describe resources, buffers, shaders/programs, textures, render targets, and draw operations; guest memory access and command sizes must be validated.
3. **Host GPU acceleration backend:** execute validated guest graphics commands using the outer browser's WebGL context (WebGPU may be evaluated later). The host backend is a virtual GPU implementation only: it must not parse destination HTML, execute destination JavaScript, or take ownership of browser navigation or DOM state.
4. **WebGL compatibility layer:** expose a deliberate, documented subset of WebGL to guest pages and translate it to the virtual graphics device. Add capabilities incrementally and test against known WebGL conformance samples and small real 3D demos. Do not claim WebGL support merely because the host canvas supports WebGL.
5. **Integration and fallback:** render the guest browser's 2D page surface and 3D content into a coherent guest display, preserve input/context-loss handling, and fall back to software rendering when acceleration is unavailable where practical.

Acceptance tests must include a guest-owned page rendering a rotating textured 3D object with depth testing, resize handling, and user interaction. A separate test must confirm the page and its scripts continue to run in the guest while the host only performs the requested graphics operations.

The current 32-bit v86 guest, 1 MiB browser-engine heap, and VBE-only display are not sufficient for a performant modern WebGL implementation. Memory management, resource limits, graphics command transport, and guest/host synchronization must be engineered before advertising accelerated 3D support. Full WebGPU, advanced WebGL extensions, and broad compatibility with demanding 3D applications remain later targets, not initial promises.

## Retrieved HTML source inspection

- The host fetch bridge now retains the exact response text it receives and exposes it through the **HTML source** toolbar action, with copy and download controls.
- When the browser can read a destination response directly through CORS, the inspector shows that origin response body.
- When CORS blocks direct access, the current Jina Reader fallback is explicitly labelled as reader-generated or converted HTML. It is not claimed to be byte-identical to the origin server's response.
- A true original-response path for arbitrary sites still requires a controlled server-side fetch proxy (GitHub Pages is static and cannot host that proxy itself), or a guest-owned HTTP/TLS stack. This inspector makes the distinction visible rather than presenting transformed content as pure source.


## Expanded target: modern-browser-grade HTML retrieval and networking

### Product requirement and realistic guarantee

The goal is to retrieve the HTTP representation of a requested page using WebViewOS's own browser networking layer, rather than relying on the outer page's JavaScript `fetch()`, CORS-readable responses, or a reader service that rewrites the document. For a normal successful navigation, the HTML source inspector must show the decoded response body received for the final document URL, while retaining the response metadata and redirect history.

"100% like modern browsers" is not a technically honest universal guarantee. Even Chrome, Firefox, and Safari cannot obtain a usable HTML document from every URL: a server may be unreachable, require authentication, deny automation, return an error, require a client certificate, or construct the visible page only after JavaScript executes. Some pages have no HTML document at all (for example, non-HTTP schemes, downloads, PDFs, or application protocols). The engineering target is therefore **modern-browser-style retrieval for standards-compliant HTTP(S) navigations**, with explicit, diagnosable outcomes for cases that cannot produce an HTML response. Never label transformed Reader output as origin HTML.

### Architecture decision: own the navigation network stack

- The guest browser engine owns navigation, URL parsing, origin/site state, request policy, document loading, and the HTML parser input.
- The guest network stack owns DNS, TCP, TLS, HTTP request/response processing, redirects, decompression, and resource fetching. It must not depend on host-page CORS permission.
- The v86 NE2000 adapter and virtual network transport provide packet I/O. The outer PWA/v86 environment may transport packets or expose a narrowly scoped network-device backend, but must not fetch destination pages and substitute their contents as the primary path.
- Keep the existing host Fetch/Reader bridge as a clearly labelled temporary fallback and diagnostic comparison path. Make its provenance visible in the source inspector.
- The host may provide a secure virtual network gateway or packet relay where the browser sandbox requires it. This gateway transports packets; it must not silently rewrite HTML or bypass guest browser security policy.
- Keep browser chrome and guest-owned rendering architecture intact. Do not solve networking by embedding destination pages in iframes or by handing navigation to the host DOM.

### Networking implementation roadmap

#### N1. Packet transport and NIC correctness
- Complete NE2000 receive/transmit reliability, ring wrap handling, malformed-frame rejection, bounded queues, and timeouts.
- Prove bidirectional traffic with deterministic loopback/virtual-network tests and packet counters.
- Document the v86 networking backend and its actual semantics. Distinguish packet relay from v86's browser-Fetch translation backend; the latter is not a guest-owned raw network stack.
- Add packet capture/debug logging that can be enabled without flooding the guest console.

**Exit criteria:** repeatable guest-originated and guest-received frames, verified checksums/lengths, no receive-ring deadlocks, and tests for malformed and oversized frames.

#### N2. Ethernet, ARP, IPv4 and address configuration
- Finish ARP request/reply and cache expiry/retry behavior.
- Implement IPv4 transmit/receive, header checksum validation, fragmentation policy, TTL handling, and bounded reassembly only if needed.
- Implement DHCP lease acquisition, renewal, expiry, gateway and DNS configuration.
- Define static network configuration for deterministic tests.

**Exit criteria:** guest obtains a valid lease from the configured network backend, resolves its gateway, and exchanges IPv4 packets end-to-end. A successful DHCP parser unit test alone does not count.

#### N3. DNS and UDP
- Implement DNS A and AAAA query parsing, response validation, transaction IDs, retries, timeout handling, CNAME chains, negative responses, and bounded caching.
- Support UDP checksums and safe datagram size limits.
- Add DNS-over-HTTPS only as a later optional resolver mode; ordinary DNS is the first compatibility target.

**Exit criteria:** guest resolves controlled test domains and public domains through its configured resolver, with success/failure and timeout cases covered.

#### N4. TCP transport
- Implement TCP connection state, sequence/acknowledgement handling, retransmission, congestion/window handling, receive reassembly, out-of-order segments, FIN/RST, keepalive and timeouts.
- Use bounded socket buffers and robust handling of slow or malicious peers.
- Support simultaneous connections for HTML plus stylesheet, script, image and font subresources.
- Add connection pooling only after correctness; do not let pooling leak state across origins.

**Exit criteria:** reliable bidirectional TCP streams pass deterministic tests for packet loss, reordering, retransmission, close/reset, large transfers and concurrent connections.

#### N5. TLS and certificate validation
- Integrate a maintained TLS 1.2/1.3 implementation suitable for freestanding 32-bit x86, or isolate it behind a narrow guest networking interface if the library cannot be ported directly.
- Implement SNI, ALPN, hostname verification, certificate-chain validation, trusted root store management, validity dates, and secure random generation.
- Establish a reliable guest clock before enforcing certificate validity periods.
- Reject invalid, expired, mismatched, untrusted, or weakly configured certificates with actionable diagnostics. Never silently disable certificate checks to make a site load.
- Define secure update/replacement of the root certificate bundle and a policy for revocation limitations.

**Exit criteria:** successful TLS handshakes against controlled TLS 1.2 and TLS 1.3 servers; rejection tests for invalid chains, wrong hostnames, expired certificates and unsupported parameters. HTTPS must not be called supported until validation is active.

#### N6. HTTP/1.1 core
- Implement request construction and response parsing, including status line, case-insensitive headers, duplicate header rules, content length, chunked transfer coding, connection-close framing, interim responses and bounded header sizes.
- Support GET and HEAD first, then POST and common form methods.
- Handle redirects (301, 302, 303, 307, 308) with method/body rules, loop limits, relative Location resolution, and a recorded redirect chain.
- Handle content negotiation, Host, User-Agent, Accept, Accept-Encoding, Referer and Origin deliberately; do not forward credentials or sensitive headers across origins.
- Support gzip and deflate first; add Brotli only when a suitable implementation and memory budget are available.
- Preserve status, final URL, response headers, content type, content encoding, transfer encoding, content length when known, and timing/error metadata.
- Enforce request, header, body, decompressed-size and timeout limits to defend against resource exhaustion.

**Exit criteria:** guest fetches a controlled matrix of HTTP/1.1 endpoints and obtains the exact decoded entity body expected for each response. Tests cover redirects, chunking, compression, empty bodies, errors, truncated bodies and malformed headers.

#### N7. HTML document response and source fidelity
- Feed the HTTP response entity body for the final navigation response directly to Hubbub/LibDOM in the guest; do not serialize the host DOM or strip scripts before guest parsing.
- Distinguish wire bytes, transfer-decoded bytes, content-decoded bytes, character-decoded text, and parsed DOM. The source inspector should clearly state which representation it displays.
- Preserve the response's declared charset and implement HTML encoding sniffing per the applicable HTML standard, including BOM and transport metadata precedence.
- Retain the final URL and response headers alongside source text. Make it possible to inspect redirect history and distinguish a server response from a locally generated error document.
- Do not claim byte-for-byte wire fidelity when HTTP transfer framing or content compression has been decoded. Offer a raw-body view only if those bytes are actually retained.
- For successful HTML navigations, expose the decoded response source as received by the guest before DOM mutation. JavaScript-generated DOM must be inspectable separately from the original response source.

**Exit criteria:** known fixture servers return controlled bodies/charsets/headers; the guest source inspector matches the expected decoded response body, and the DOM parser receives that same source without host-side rewriting.

#### N8. Browser security and origin model
- Implement URL canonicalization, scheme/host/port parsing, same-origin calculations, origin isolation, mixed-content policy, secure-context rules and navigation restrictions.
- Implement CORS for guest page scripts and subresource APIs as a browser security policy. CORS must not be confused with permission for the browser's own top-level navigation request.
- Apply cookie domain/path/Secure/HttpOnly/SameSite rules, expiry, partitioning policy and credential inclusion rules. Prevent cross-origin credential leakage.
- Add referrer policy, Content Security Policy enforcement, HSTS handling and download/navigation policy in stages.
- Define a private/local-network access policy and block unsafe schemes/addresses where appropriate.
- Treat TLS validation, same-origin rules and CORS as security features, not obstacles to be disabled for compatibility.

**Exit criteria:** automated origin, redirect, cookie and CORS tests demonstrate correct allow/deny decisions, including cross-origin redirects and credential isolation.

#### N9. Cache and resource loading
- Implement HTTP cache semantics: Cache-Control, Expires, ETag, Last-Modified, conditional requests, Vary, freshness and revalidation.
- Load linked stylesheets, scripts, images, fonts and other supported subresources through the same guest network stack.
- Resolve relative URLs against the correct document/base URL and enforce per-origin connection/resource limits.
- Support cancellation when navigation changes, priority for critical resources, bounded concurrency and deterministic cleanup.
- Add range requests and resumable downloads after core response handling is reliable.

**Exit criteria:** a fixture page loads its HTML and all subresources from guest networking; repeat navigation demonstrates cache hits and revalidation without cross-origin cache leakage.

#### N10. HTTP/2 and HTTP/3 compatibility
- Add HTTP/2 over TLS with ALPN, HPACK, stream multiplexing, flow control, stream cancellation and connection error handling after HTTP/1.1 is stable.
- Evaluate HTTP/3 over QUIC as a separate, later project. It requires UDP-based QUIC transport, TLS 1.3 integration, loss recovery, congestion control and QPACK.
- Negotiate protocols safely and fall back to HTTP/1.1 when the server or guest implementation does not support a newer protocol.
- Do not advertise HTTP/2 or HTTP/3 until protocol conformance tests pass.

**Exit criteria:** known protocol test suites and controlled servers confirm negotiation, multiplexing, flow control, error handling and fallback. HTTP/3 remains explicitly unsupported until its own suite passes.

#### N11. Modern browser navigation behavior
- Add history, back/forward, reload, cancellation, downloads, MIME handling and clear error pages.
- Support authentication flows and credential prompts without exposing secrets to the host bridge.
- Implement service-worker interception and Cache API only after the secure origin model and storage layers exist.
- Define support for WebSocket and EventSource as separate protocols after TCP/TLS are stable.
- Add proxy configuration as an optional user-controlled network setting, never as an undocumented dependency.

**Exit criteria:** guest-owned navigation behaves consistently across redirects, reload, history, cancellation, downloads and session state.

### HTML source inspector requirements

The inspector becomes a network diagnostic/source tool rather than just a textarea:

- Show requested URL, final URL, redirect chain, HTTP status, protocol version, remote endpoint where available, content type, charset, content encoding, transfer encoding, content length, timing, and retrieval backend.
- Label source provenance precisely: guest HTTP response, host Fetch response, Reader-generated conversion, or local error document.
- Separate original response source from live DOM after scripts and mutations.
- Provide copy/save controls and a clear indication when the response is partial, truncated, decoded, transformed, or unavailable.
- Never label Reader output, host DOM serialization, or guest-generated error pages as original origin HTML.

### Test strategy and release gates

Build a deterministic local HTTP/TLS fixture server and test pages covering:
- Plain HTTP and HTTPS, valid and invalid certificates, multiple TLS versions and SNI.
- Redirect chains, redirect loops, relative redirects and method changes.
- Content-Length, chunked transfer, connection-close framing, empty and truncated bodies.
- gzip/deflate and unsupported encodings; UTF-8, legacy encodings, BOM and conflicting charset declarations.
- Large responses, slow servers, timeouts, resets, malformed headers and resource exhaustion.
- Cookies, authentication, cross-origin redirects, CORS preflight and credential isolation.
- Concurrent CSS/JS/image/font subresources, cache validation and cancellation.
- IPv4 first; IPv6 only after the network interface and routing model support it.
- HTTP/2 and HTTP/3 as separate conformance gates.

Every networking feature needs unit tests plus guest integration tests. A successful build, a host-side fetch, or a rendered demo is not proof of guest networking. Keep a compatibility matrix with protocol, feature, test fixture, result, known limitation and regression status.

### Performance, memory and reliability work required

- Replace the current 1 MiB guest browser heap with measured, configurable memory budgets; implement robust allocation failure handling and fragmentation monitoring.
- Add bounded packet/socket/HTTP buffers, streaming response bodies and incremental parsing so large pages do not require multiple full-size copies.
- Add per-origin and global connection limits, decompression limits, navigation timeouts and cancellation.
- Measure cold/warm navigation time, throughput, memory high-water marks and CPU use under v86.
- Add watchdogs and recoverable errors so one malformed response cannot hang the shell or corrupt the guest.
- Consider a larger guest memory profile and 64-bit guest only if measured compatibility/performance requires it; do not silently exceed the current address-space assumptions.

### Deployment constraints and fallback policy

- GitHub Pages remains static. It cannot run a server-side arbitrary-URL fetch proxy.
- A separately hosted proxy may be useful for diagnostics or as an optional fallback, but it is not the primary architecture and must have SSRF protections, destination/IP restrictions, response-size/time limits, rate limits, no credential forwarding, and explicit CORS policy.
- The preferred end state is guest-owned HTTP(S) over the virtual NIC. The host should transport packets, not fetch and rewrite page bodies.
- During development, retain host Fetch and Reader fallback only when clearly labelled. Provide a setting to disable fallbacks so tests can prove that a page was loaded entirely through the guest network stack.

### Definition of done for browser-grade HTML retrieval

This major objective is complete only when all of the following are true:

1. A user enters an ordinary HTTP or HTTPS URL in the existing WebViewOS address bar.
2. The guest initiates DNS and network traffic through its own networking stack; the host does not perform the destination-page fetch.
3. HTTPS uses authenticated TLS with certificate and hostname verification enabled.
4. The guest HTTP client correctly handles HTTP/1.1 framing, redirects, compression, charsets, status codes and bounded streaming.
5. The original decoded response body for the final HTML navigation is delivered directly to the guest HTML5 parser and is available in the source inspector with accurate provenance.
6. CSS, scripts, images and fonts are fetched as guest-owned subresources under the browser's origin/security rules.
7. The test suite passes with host Fetch/Reader fallback disabled.
8. Failures are explicit and diagnosable; the browser never fabricates or mislabels origin HTML.
9. The compatibility matrix documents remaining gaps, and no unsupported protocol/API is advertised as implemented.

This target aims for the core HTML retrieval behavior of modern browsers. It does not by itself make WebViewOS equivalent to Chrome, Firefox or Safari: full CSS layout, JavaScript/DOM APIs, storage, accessibility, media, extensions, WebAssembly, WebGPU/WebGL and broad web-platform conformance remain separate engine milestones. No browser can promise successful retrieval from literally every website under every network/server/security condition.


## Guest UDP receive integration milestone (implementation added; CI verification pending)

- Connected the existing assembly IPv4 receive path to the linked guest C runtime using C entry operation 3 and a bounded four-field call context.
- Every unfragmented IPv4 UDP packet that passes the assembly IPv4 checks is now passed through `wos_udp_parse_ipv4`; the C codec validates the UDP declared length and verifies nonzero checksums against the source/destination IPv4 pseudo-header. Zero UDP checksums remain accepted for IPv4.
- The assembly bridge passes the packet pointer, bounded UDP length and the raw source/destination address words; the C bridge converts the address byte order before checksum verification.
- DHCP remains the only UDP application protocol consumed after validation. Other valid UDP datagrams are currently counted and ignored.
- `netstat` now reports validated and invalid UDP datagram counters.
- **Important runtime consideration:** the existing C entry clears the C module's BSS on every call. The UDP bridge is stateless and uses only stack-local data plus the assembly-owned context, so it does not depend on persistent C globals.
- **Scope limitation:** this does not yet transmit DNS queries, parse DNS responses in the live receive path, implement ARP neighbor routing for arbitrary destinations, or provide TCP/TLS/HTTP. It establishes a live validation/dispatch seam from NE2000 receive frames into the C UDP codec.

## IPv4 UDP codec milestone (implementation added; integration pending)

- Added `guest/udp.c` and `guest/include/udp.h` with bounded IPv4 UDP datagram construction and parsing.
- The parser checks the UDP header and declared datagram length before exposing a payload. It verifies nonzero UDP checksums against the IPv4 pseudo-header and accepts a zero checksum as allowed for IPv4.
- The builder writes ports, length, payload and a computed checksum; it rejects null payloads, oversized lengths and insufficient output capacity.
- Added host-native smoke tests for round-trip parsing, odd-length payload checksum handling, corruption detection, malformed lengths, zero-checksum IPv4 datagrams and output-capacity rejection.
- The guest build compiles and links the codec and runs its smoke test under strict compiler warnings.
- **Scope limitation:** this is a reusable UDP codec, not yet wired into NE2000 receive dispatch or frame transmission. It does not open ports, resolve neighbors, send DNS queries or perform live networking. The next integration step is to connect the validated IPv4 receive path and packet transmitter to this API.

## DNS codec milestone (implementation added; CI verification pending)

- Added a freestanding guest DNS wire-format module in `guest/dns.c` with a public interface in `guest/include/dns.h`.
- The query builder emits recursive A/IN questions, lowercases ASCII labels, validates label/name lengths, and respects the caller-provided output capacity.
- The response parser validates transaction ID, response/opcode/truncation/rcode flags, exactly one matching A/IN question, bounded answer counts, record bounds, and compressed DNS names with pointer-jump limits. It returns an IPv4 address in host byte order only for an A record whose owner matches the queried name.
- Added host-native smoke tests for query bytes, case normalization, invalid names, insufficient buffers, compressed answer names, transaction-ID mismatch, NXDOMAIN, and truncated packets.
- The guest build now compiles and links the DNS codec and runs its smoke test under strict `-Wall -Wextra -Werror` flags.
- **Scope limitation:** this is DNS message construction/parsing only. It does not yet transmit UDP packets, perform DNS lookups, follow CNAME chains, cache results, support AAAA, or connect DNS to guest URL navigation. DNS transport depends on completing IPv4/UDP transmit, routing and receive dispatch.
- **Status:** implementation is committed; mark verified only after the latest GitHub Actions build and DNS smoke test pass.
