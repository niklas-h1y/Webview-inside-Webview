# Webview-inside-Webview

A zero-build fullscreen PWA shell for running [v86](https://github.com/copy/v86) in the browser.

## Files

- `index.html` — app layout and v86 runtime entry point
- `styles.css` — responsive dark interface
- `app.js` — VM lifecycle, serial console, state save/restore and fullscreen
- `manifest.json` — installable PWA metadata
- `sw.js` — offline app-shell cache
- `icon.svg` — app icon

## Add the v86 runtime and boot media

This repository intentionally does not include third-party v86 binaries, firmware, or an operating-system disk image. Add a compatible v86 distribution and boot media that you are licensed to use:

```
v86/
  build/
    libv86.js
    v86.wasm
  bios/
    seabios.bin
    vgabios.bin
images/
  disk.img
```

The app expects the paths shown above. The default disk path is `./images/disk.img`; you can override it with the `?disk=./images/your-image.img` query parameter.

## Run locally

Serve the repository over HTTP (service workers and WebAssembly do not work reliably from `file://`). For example:

```bash
python3 -m http.server 8000
```

Then open `http://localhost:8000`.

## Notes

- This is a browser-hosted VM interface, not a native Android WebView wrapper.
- The address bar is a UI/guest-command placeholder; it does not proxy arbitrary websites or navigate the host page.
- Serial input/output uses COM1 (v86 serial port 0); the guest OS must be configured to use it.
- Save state downloads a state file; restore state accepts a previously saved state file.
- The service worker caches the app shell and same-origin assets after they are requested. Large disk images are not precached, to avoid unexpectedly consuming storage.
- Deploy over HTTPS for PWA installation outside localhost.
