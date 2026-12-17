const CACHE_NAME = "webviewos-pwa-v12";
const APP_SHELL = [
  "./",
  "./index.html",
  "./styles.css",
  "./app.js",
  "./browser-demo.html",
  "./manifest.json"
];
const SMALL_VM_ASSETS = [
  "./v86/libv86.js",
  "./v86/v86.wasm",
  "./v86/seabios.bin",
  "./v86/vgabios.bin"
];
const ISO_PATH = new URL("./iso/linux.iso", self.location).pathname;

self.addEventListener("install", (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE_NAME);
    await cache.addAll(APP_SHELL);

    // Cache only small runtime files. Never eagerly download the guest ISO.
    await Promise.all(SMALL_VM_ASSETS.map(async (path) => {
      try {
        const response = await fetch(path, { cache: "no-cache" });
        if (response.ok && response.type !== "opaque") {
          await cache.put(path, response);
        }
      } catch (error) {
        console.warn("Could not cache VM asset:", path, error);
      }
    }));

    await self.skipWaiting();
  })());
});

self.addEventListener("activate", (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(
      keys.filter((key) => (key.startsWith("webvm-pwa-") || key.startsWith("webviewos-pwa-")) && key !== CACHE_NAME)
        .map((key) => caches.delete(key))
    );
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  // Preserve v86 range requests and never cache the guest ISO or its
  // fixed-size split chunks. v86 loads the split files directly when
  // use_parts is enabled, so checking only linux.iso leaves stale guest
  // kernels in the service-worker cache after a Pages deployment.
  const isGuestImage = url.pathname === ISO_PATH ||
    /\/iso\/linux-\d+-\d+\.iso$/.test(url.pathname);
  if (isGuestImage || request.headers.has("Range")) {
    // Bypass both the service-worker CacheStorage and the browser HTTP cache.
    // Reusing stable split-ISO URLs otherwise allows a previous kernel image
    // to survive a Pages deployment even when the service worker is updated.
    event.respondWith(fetch(new Request(request, { cache: "no-store" })));
    return;
  }

  event.respondWith((async () => {
    const cache = await caches.open(CACHE_NAME);
    const cached = await cache.match(request, { ignoreSearch: true });
    if (cached) return cached;

    try {
      const response = await fetch(request);
      if (!response.ok) return response;

      const isShell = APP_SHELL.some(
        (path) => new URL(path, self.location).pathname === url.pathname
      );
      const isRuntime = SMALL_VM_ASSETS.some(
        (path) => new URL(path, self.location).pathname === url.pathname
      );

      if (isShell || isRuntime) {
        await cache.put(request, response.clone());
      }
      return response;
    } catch (error) {
      if (request.mode === "navigate") {
        const fallback = await cache.match("./index.html");
        if (fallback) return fallback;
      }
      throw error;
    }
  })());
});
