(() => {
  "use strict";

  const $ = (id) => document.getElementById(id);
  const DB_NAME = "webvm-state-db";
  const DB_VERSION = 1;
  const STATE_KEY = "latest";
  const VM_CONFIG = {
    wasm_path: "./v86/v86.wasm",
    memory_size: 256 * 1024 * 1024,
    vga_memory_size: 8 * 1024 * 1024,
    bios: { url: "./v86/seabios.bin" },
    vga_bios: { url: "./v86/vgabios.bin" },
    cdrom: { url: "./iso/linux.iso" },
    net_device: {
      type: "ne2k",
      // Use v86's in-browser fetch backend. It supplies virtual DHCP, ARP
      // and DNS itself, avoiding dependence on an external raw-Ethernet
      // WebSocket relay that currently delivers no receive frames.
      relay_url: "fetch",
      router_mac: "52:54:00:01:02:03",
      router_ip: "192.168.86.1",
      vm_ip: "192.168.86.100",
      masquerade: true,
      dns_method: "static"
    },
    screen_container: $("screen_container"),
    autostart: false
  };

  let emulator = null;
  let vmReady = false;
  let vmStarted = false;
  let osBooted = false;
  let imageLoadFailed = false;
  let serialBuffer = "";
  const diagnosticEntries = [];
  let diagnosticsPaused = false;
  const MAX_DIAGNOSTICS = 5000;
  let serialDrawerOpen = false;
  let virtualKeyboardOpen = false;
  let pendingUrl = "";
  let guestBrowserMode = false;
  let pageLoadSequence = 0;
  let activePageLinks = [];
  let activePageText = "";
  let pageLineOffset = 0;
  let currentHtmlSource = "";
  let currentHtmlUrl = "";
  let currentHtmlTransport = "";
  const PAGE_WINDOW_LINES = 24;
  const addressHistory = [];
  let historyIndex = -1;

  function setStatus(label, kind = "loading") {
    const status = $("status");
    status.textContent = label;
    status.className = "status status-" + kind;
  }

  function progress(label, detail, percent) {
    $("progress_title").textContent = label;
    $("progress_text").textContent = detail;
    $("progress_bar").style.width = Math.max(0, Math.min(100, percent)) + "%";
  }

  function hideProgress() {
    $("progress_overlay").classList.add("hidden");
  }

  function showProgress() {
    $("progress_overlay").classList.remove("hidden");
  }

  function inferSeverity(message) {
    if (/\b(error|failed|failure|fatal|exception|denied|unable|timeout|timed out)\b/i.test(message)) return "error";
    if (/\b(warn|warning|retry|deprecated|slow|not found|missing)\b/i.test(message)) return "warning";
    if (/\b(debug|trace)\b/i.test(message)) return "debug";
    return "info";
  }

  function renderDiagnostics() {
    const level = $("diagnostic_level").value;
    const category = $("diagnostic_category").value;
    const query = $("diagnostic_search").value.trim().toLowerCase();
    const filtered = diagnosticEntries.filter((entry) =>
      (level === "all" || entry.level === level) &&
      (category === "all" || entry.category === category) &&
      (!query || entry.message.toLowerCase().includes(query) || entry.category.includes(query))
    );
    $("serial_output").textContent = filtered.map((entry) =>
      "[" + entry.time + "] [" + entry.level.toUpperCase() + "] [" + entry.category.toUpperCase() + "] " + entry.message
    ).join("\n");
    $("serial_output").scrollTop = $("serial_output").scrollHeight;
    const counts = ["info","warning","error","debug"].map((name) =>
      name + " " + diagnosticEntries.filter((entry) => entry.level === name).length
    ).join(" · ");
    $("diagnostic_counts").textContent = filtered.length + "/" + diagnosticEntries.length + " shown · " + counts;
  }

  function logDiagnostic(level, category, message) {
    if (message === undefined || message === null || message === "") return;
    const text = String(message).replace(/\r/g, "").trim();
    if (!text) return;
    const inferred = level || inferSeverity(text);
    diagnosticEntries.push({
      time: new Date().toLocaleTimeString(),
      level: inferred,
      category: category || "system",
      message: text
    });
    if (diagnosticEntries.length > MAX_DIAGNOSTICS) diagnosticEntries.splice(0, diagnosticEntries.length - MAX_DIAGNOSTICS);
    if (!diagnosticsPaused) renderDiagnostics();
  }

  function appendSerial(text) {
    if (!text) return;
    serialBuffer += text;
    if (serialBuffer.length > 120000) serialBuffer = serialBuffer.slice(-90000);
    const lines = String(text).split(/\r?\n/).filter((line) => line.trim());
    for (const line of lines) {
      let category = "serial";
      if (/WEBVIEW_(BOOT|WAIT_X|NETWORK|NETWORK_READY|NETWORK_ERROR|INSTALLING_BROWSER|STARTING_BROWSER|READY|ERROR)/.test(line)) category = "boot";
      else if (/network|relay|socket|fetch|download/i.test(line)) category = "network";
      else if (/save|restore|indexeddb|storage/i.test(line)) category = "storage";
      logDiagnostic(null, category, line);
    }
  }

  function openDatabase() {
    return new Promise((resolve, reject) => {
      const request = indexedDB.open(DB_NAME, DB_VERSION);
      request.onupgradeneeded = () => {
        const db = request.result;
        if (!db.objectStoreNames.contains("states")) db.createObjectStore("states");
      };
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error || new Error("Could not open IndexedDB"));
    });
  }

  async function databasePut(key, value) {
    const db = await openDatabase();
    try {
      await new Promise((resolve, reject) => {
        const tx = db.transaction("states", "readwrite");
        tx.objectStore("states").put(value, key);
        tx.oncomplete = resolve;
        tx.onerror = () => reject(tx.error);
        tx.onabort = () => reject(tx.error || new Error("Save transaction aborted"));
      });
    } finally { db.close(); }
  }

  async function databaseGet(key) {
    const db = await openDatabase();
    try {
      return await new Promise((resolve, reject) => {
        const tx = db.transaction("states", "readonly");
        const request = tx.objectStore("states").get(key);
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
      });
    } finally { db.close(); }
  }

  // Supports callback-based and Promise-based v86 state APIs.
  function callStateMethod(method, state) {
    return new Promise((resolve, reject) => {
      let settled = false;
      const done = (error, value) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        if (error) reject(error instanceof Error ? error : new Error(String(error)));
        else resolve(value);
      };
      const timer = setTimeout(() => done(new Error("VM state operation timed out")), 60000);
      try {
        const callback = (error, value) => done(error, value);
        const result = state === undefined ? method.call(emulator, callback) : method.call(emulator, state, callback);
        if (result && typeof result.then === "function") {
          result.then((value) => done(null, value), done);
        } else if (result !== undefined && method.length === 0) {
          done(null, result);
        }
      } catch (error) { done(error); }
    });
  }

  async function save_state() {
    if (!emulator || !vmReady) throw new Error("The virtual machine is not ready yet.");
    const button = $("save_state");
    button.disabled = true;
    setStatus("Saving", "loading");
    try {
      const state = await callStateMethod(emulator.save_state);
      await databasePut(STATE_KEY, { savedAt: Date.now(), state });
      setStatus("Saved", "ready");
      appendSerial("\n[WebVM] Machine state saved locally.\n");
    } finally {
      button.disabled = false;
    }
  }

  async function restore_state() {
    if (!emulator) throw new Error("The virtual machine has not initialized.");
    const saved = await databaseGet(STATE_KEY);
    if (!saved || !saved.state) throw new Error("No saved VM state was found on this device.");
    $("restore_state").disabled = true;
    setStatus("Restoring", "loading");
    showProgress();
    progress("Restoring virtual PC", "Loading saved memory and device state…", 70);
    try {
      await callStateMethod(emulator.restore_state, saved.state);
      vmReady = true;
      setStatus("Restored", "ready");
      appendSerial("\n[WebVM] Saved machine state restored.\n");
      hideProgress();
    } finally {
      $("restore_state").disabled = false;
    }
  }

  function sendScancodes(codes) {
    if (!emulator || !vmStarted) return;
    emulator.keyboard_send_scancodes(codes);
  }

  // v86 accepts scan-code make/break bytes. Send each key with its release.
  function pressKey(codes) {
    const sequence = [];
    for (const code of codes) sequence.push(code);
    for (const code of [...codes].reverse()) sequence.push(code < 0x80 ? code | 0x80 : code);
    sendScancodes(sequence);
  }

  function keyAltArrow(direction) {
    // Set-1: left Alt, extended Left/Right, then release.
    const arrow = direction === "left" ? [0xe0, 0x4b] : [0xe0, 0x4d];
    sendScancodes([0x38, ...arrow, 0xe0, arrow[1] | 0x80, 0xb8]);
  }

  function normalizeUrl(value) {
    let url = value.trim();
    if (!url) return null;
    if (/^(\.\.\/|\.\/|\/)/.test(url)) {
      try { return new URL(url, location.href).href; } catch { return null; }
    }
    if (!/^[a-zA-Z][a-zA-Z\d+.-]*:/.test(url)) {
      url = /^(localhost|\d{1,3}(\.\d{1,3}){3}|\[[\da-f:]+\])(:\d+)?([/?#]|$)/i.test(url)
        ? "http://" + url
        : "https://" + url;
    }
    try {
      const parsed = new URL(url);
      if (!["http:", "https:"].includes(parsed.protocol)) return null;
      return parsed.href;
    } catch { return null; }
  }

  function shellQuote(value) {
    return "'" + value.replace(/'/g, "'\\''") + "'";
  }

  function waitForGuestBrowserMode(timeoutMs = 10000) {
    if (guestBrowserMode) return Promise.resolve();
    emulator.serial0_send("webview\n");
    return new Promise((resolve, reject) => {
      const started = Date.now();
      const poll = () => {
        if (guestBrowserMode) return resolve();
        if (Date.now() - started > timeoutMs) return reject(new Error("Guest browser display did not acknowledge browser mode."));
        setTimeout(poll, 25);
      };
      poll();
    });
  }

  function renderPageLinks() {
    const panel = $("page_links");
    const container = $("page_link_buttons");
    container.replaceChildren();
    activePageLinks.forEach((link, index) => {
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = (index + 1) + ". " + link.label;
      button.title = link.url;
      button.setAttribute("aria-label", "Open link " + (index + 1) + ": " + link.label);
      button.addEventListener("click", () => navigate(link.url));
      container.appendChild(button);
    });
    panel.hidden = activePageLinks.length === 0 && !activePageText;
    $("page_scroll_controls").hidden = !activePageText;
    $("page_scroll_position").textContent = activePageText ? `Lines ${pageLineOffset + 1}–${Math.min(pageLineOffset + PAGE_WINDOW_LINES, activePageText.split("\n").length)} of ${activePageText.split("\n").length}` : "";
    $("page_scroll_up").disabled = pageLineOffset <= 0;
    $("page_scroll_down").disabled = !activePageText || pageLineOffset + PAGE_WINDOW_LINES >= activePageText.split("\\n").length;
  }

  function cssColorIndex(value) {
    const named = { black:0, red:1, green:2, yellow:3, blue:4, magenta:5, cyan:6, white:7, gray:7, grey:7, orange:3, purple:5, teal:6, navy:4 };
    const text = value.toLowerCase().trim();
    if (Object.prototype.hasOwnProperty.call(named, text)) return named[text];
    let raw = text;
    if (/^#[0-9a-f]{3}$/i.test(raw)) raw = "#" + raw.slice(1).split("").map(c=>c+c).join("");
    if (/^#[0-9a-f]{6}$/i.test(raw)) {
      const r=parseInt(raw.slice(1,3),16), g=parseInt(raw.slice(3,5),16), b=parseInt(raw.slice(5,7),16);
      if(r>190&&g>190&&b>190)return 7;
      if(r>g*1.35&&r>b*1.35)return 1;
      if(g>r*1.25&&g>b*1.25)return 2;
      if(b>r*1.25&&b>g*1.25)return 4;
      if(r>180&&g>90&&b<90)return 3;
      if(r>100&&b>100)return 5;
      if(g>100&&b>100)return 6;
      return 0;
    }
    const rgb=text.match(/^rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)$/);
    if(rgb)return cssColorIndex("#"+rgb.slice(1).map(v=>Number(v).toString(16).padStart(2,"0")).join(""));
    return null;
  }

  function cssFontScale(value) {
    const size = value.toLowerCase().trim();
    if (/^(large|larger|x-large|xx-large)$/.test(size)) return 2;
    if (/^(small|smaller|x-small|xx-small)$/.test(size)) return 1;
    const match = size.match(/^([0-9]*\.?[0-9]+)(px|pt|em|rem|%)?$/);
    if (!match) return null;
    const amount = Number(match[1]);
    const unit = match[2] || "px";
    const pixels = unit === "pt" ? amount * 4 / 3 :
      unit === "em" || unit === "rem" ? amount * 16 :
      unit === "%" ? amount * 0.16 : amount;
    return pixels >= 16 ? 2 : 1;
  }

  function extractGuestDocument(source, baseUrl) {
    const parsed = new DOMParser().parseFromString(source, "text/html");
    // Basic embedded/inline CSS color subset.
    const cssRules = [];
    parsed.querySelectorAll("style").forEach((styleNode) => {
      for (const match of (styleNode.textContent || "").matchAll(/([^{}]+)\{([^{}]+)\}/g)) {
        for (const property of ["color", "background-color", "background", "font-size"]) {
          const declaration = match[2].match(new RegExp("(?:^|;)\\s*" + property + "\\s*:\\s*([^;]+)", "i"));
          if (declaration) {
            const rawValue = declaration[1].trim().split(/\s+/)[0];
            const palette = property === "font-size" ? cssFontScale(rawValue) : cssColorIndex(rawValue);
            if (palette !== null) cssRules.push({ selector: match[1].trim(), property, palette });
          }
        }
      }
    });
    parsed.querySelectorAll("style, script, noscript, template, svg, canvas").forEach((node) => node.remove());
    const styledNodes = new Map();
    for (const rule of cssRules) {
      try {
        parsed.querySelectorAll(rule.selector).forEach((node) => {
          const styles = styledNodes.get(node) || {};
          styles[rule.property] = rule.palette;
          styledNodes.set(node, styles);
        });
      } catch (_) {}
    }

    const blocks = new Set(["ADDRESS", "ARTICLE", "ASIDE", "BLOCKQUOTE", "DIV", "DL", "DT", "DD", "FIELDSET", "FIGCAPTION", "FIGURE", "FOOTER", "FORM", "H1", "H2", "H3", "H4", "H5", "H6", "HEADER", "HR", "MAIN", "NAV", "OL", "P", "PRE", "SECTION", "TABLE", "TR", "UL"]);
    const output = [];
    const links = [];
    const linkIndexes = new Map();
    function addText(value) {
      if (value) output.push(value.replace(/[\t\r\n ]+/g, " "));
    }
    function visit(node) {
      if (node.nodeType === Node.TEXT_NODE) {
        addText(node.nodeValue);
        return;
      }
      if (node.nodeType !== Node.ELEMENT_NODE) return;
      const tag = node.tagName;
      const styles = styledNodes.get(node) || {};
      const inlineColor = node.style && node.style.color ? cssColorIndex(node.style.color) : null;
      const inlineBackground = node.style ? cssColorIndex(node.style.backgroundColor || node.style.background) : null;
      const selectedColor = inlineColor !== null ? inlineColor : styles.color;
      const selectedBackground = inlineBackground !== null ? inlineBackground : styles["background-color"] !== undefined ? styles["background-color"] : styles.background;
      const inlineSize = node.style && node.style.fontSize ? cssFontScale(node.style.fontSize) : null;
      const selectedSize = inlineSize !== null ? inlineSize : styles["font-size"];
      if (selectedColor !== undefined && selectedColor !== null) output.push(String.fromCharCode(0x1C, selectedColor));
      if (selectedBackground !== undefined && selectedBackground !== null) output.push(String.fromCharCode(0x1D, selectedBackground));
      if (selectedSize !== undefined && selectedSize !== null) output.push(String.fromCharCode(0x1E, selectedSize));
      if (tag === "BR" || tag === "HR") output.push("\n");
      if (blocks.has(tag)) output.push("\n");
      if (tag === "LI") output.push("* ");
      if (tag === "IMG") {
        const alt = node.getAttribute("alt");
        if (alt) addText("[Image: " + alt + "]");
      }
      if (tag === "INPUT") {
        const type = (node.getAttribute("type") || "text").toLowerCase();
        if (["text", "search", "email", "url"].includes(type)) {
          const label = node.getAttribute("aria-label") || node.getAttribute("placeholder") || node.getAttribute("name") || "Text input";
          addText("[ " + label + " ]");
        } else if (type === "submit" || type === "button") {
          const label = node.getAttribute("value");
          if (label) addText("[ " + label + " ]");
        }
      }
      let linkIndex = 0;
      if (tag === "A") {
        const href = node.getAttribute("href");
        if (href) {
          try {
            const target = new URL(href, baseUrl);
            if (["http:", "https:"].includes(target.protocol)) {
              if (linkIndexes.has(target.href)) linkIndex = linkIndexes.get(target.href);
              else if (links.length < 9) {
                links.push({ url: target.href, label: (node.textContent || "").replace(/\s+/g, " ").trim() || target.hostname });
                linkIndex = links.length;
                linkIndexes.set(target.href, linkIndex);
              }
            }
          } catch (_) {}
        }
      }
      const textStart = output.length;
      for (const child of node.childNodes) visit(child);
      if (selectedColor !== undefined && selectedColor !== null) output.push(String.fromCharCode(0x1C, 7));
      if (selectedBackground !== undefined && selectedBackground !== null) output.push(String.fromCharCode(0x1D, 0));
      if (selectedSize !== undefined && selectedSize !== null) output.push(String.fromCharCode(0x1E, 1));
      if (linkIndex) output.push(" [F" + linkIndex + "]");
      if (/^H[1-6]$/.test(tag)) {
        for (let i = textStart; i < output.length; i++) output[i] = output[i].toUpperCase();
      }
      if (blocks.has(tag)) output.push("\n");
    }
    visit(parsed.body || parsed.documentElement);
    let text = output.join("")
      .replace(/[ \t]+\n/g, "\n")
      .replace(/\n[ \t]+/g, "\n")
      .replace(/\n{3,}/g, "\n\n")
      .trim();
    if (links.length) {
      text += "\n\nPAGE LINKS (press F1-F" + links.length + " to open):";
      links.forEach((link, index) => {
        let host = "";
        try { host = new URL(link.url).hostname; } catch (_) {}
        text += "\nF" + (index + 1) + " - " + link.label + (host ? " (" + host + ")" : "");
      });
    }
    return { text, links };
  }

  async function sendGuestPage(htmlSource, sequence) {
    // Transfer original UTF-8 HTML; Hubbub and LibDOM parse it inside the guest.
    const bytes = new TextEncoder().encode(htmlSource);
    if (bytes.length > 65535) throw new Error("HTML document exceeds the current 65,535-byte guest transfer limit.");
    const header = "\x02" + bytes.length.toString(16).toUpperCase().padStart(4, "0") + "\n";
    emulator.serial0_send(header);
    for (let offset = 0; offset < bytes.length; offset += 8) {
      if (sequence !== pageLoadSequence) return;
      const chunk = bytes.subarray(offset, Math.min(offset + 8, bytes.length));
      emulator.serial0_send(String.fromCharCode(...chunk));
      await new Promise((resolve) => setTimeout(resolve, 10));
    }
  }

  async function renderGuestPageWindow(sequence = pageLoadSequence) {
    if (!activePageText || sequence !== pageLoadSequence) return;
    const lines = activePageText.split("\n");
    const windowText = lines.slice(pageLineOffset, pageLineOffset + PAGE_WINDOW_LINES).join("\n");
    setStatus("Rendering page", "loading");
    await sendGuestPage(windowText, sequence);
    if (sequence === pageLoadSequence) {
      setStatus("Ready", "ready");
      renderPageLinks();
    }
  }

  function moveGuestPageWindow(direction, step = 12) {
    if (!activePageText) return;
    const total = activePageText.split("\n").length;
    const next = Math.max(0, Math.min(Math.max(0, total - PAGE_WINDOW_LINES), pageLineOffset + direction * step));
    if (next === pageLineOffset) return;
    pageLineOffset = next;
    renderPageLinks();
    const sequence = ++pageLoadSequence;
    renderGuestPageWindow(sequence).catch((error) => {
      setStatus("Scroll failed", "error");
      appendSerial("[WebViewOS] Page scroll error: " + (error.message || String(error)) + "\n");
    });
  }

  function markdownReaderResponseToHtml(markdown, baseUrl) {
    const escapeHtml = (value) => value.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
    const inline = (value) => {
      let text = escapeHtml(value);
      text = text.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
      text = text.replace(/__([^_]+)__/g, '<strong>$1</strong>');
      text = text.replace(/\*([^*]+)\*/g, '<em>$1</em>');
      text = text.replace(/_([^_]+)_/g, '<em>$1</em>');
      text = text.replace(/\[([^\]]+)\]\((https?:\/\/[^ )]+)\)/g, (_, label, href) =>
        '<a href="' + href.replace(/&amp;/g, "&amp;").replace(/"/g, "&quot;") + '">' + label + '</a>');
      return text;
    };
    const lines = markdown.replace(/\r/g, "").split("\n");
    const contentStart = lines.findIndex((line) => /^Markdown Content:\s*/i.test(line));
    const bodyLines = contentStart >= 0 ? lines.slice(contentStart + 1) : lines.filter((line) => !/^(Title|URL Source|Published Time):/i.test(line));
    const out = [];
    let paragraph = [];
    let inList = false;
    const flushParagraph = () => {
      if (!paragraph.length) return;
      const text = paragraph.join(" ").trim();
      if (text) out.push("<p>" + inline(text) + "</p>");
      paragraph = [];
    };
    for (const raw of bodyLines) {
      const line = raw.trim();
      if (!line) {
        flushParagraph();
        if (inList) { out.push("</ul>"); inList = false; }
        continue;
      }
      const heading = /^(#{1,6})\s+(.+)$/.exec(line);
      const item = /^(?:[-*+]\s+|\d+\.\s+)(.+)$/.exec(line);
      const quote = /^>\s?(.*)$/.exec(line);
      if (heading) {
        flushParagraph();
        if (inList) { out.push("</ul>"); inList = false; }
        const level = heading[1].length;
        out.push("<h" + level + ">" + inline(heading[2]) + "</h" + level + ">");
      } else if (item) {
        flushParagraph();
        if (!inList) { out.push("<ul>"); inList = true; }
        out.push("<li>" + inline(item[1]) + "</li>");
      } else if (quote) {
        flushParagraph();
        if (inList) { out.push("</ul>"); inList = false; }
        out.push("<blockquote>" + inline(quote[1]) + "</blockquote>");
      } else {
        if (inList) { out.push("</ul>"); inList = false; }
        paragraph.push(line);
      }
    }
    flushParagraph();
    if (inList) out.push("</ul>");
    const css = [
      "body { color: #ffffff; }",
      "h1 { color: #55ffff; font-size: 24px; }",
      "h2 { color: #55ff55; font-size: 18px; }",
      "h3, h4, h5, h6 { color: #ffff55; }",
      "a { color: #5588ff; }",
      "strong { color: #ffffff; }",
      "em { color: #55ffff; }",
      "blockquote { color: #55ffff; }",
      "li { color: #ffffff; }"
    ].join("\n");
    return '<!doctype html><html><head><base href="' + escapeHtml(baseUrl) + '"><style>' +
      css + '</style></head><body>' + out.join("\n") + '</body></html>';
  }

  async function loadGuestPage(url) {
    const sequence = ++pageLoadSequence;
    setStatus("Loading page", "loading");
    appendSerial("[WebViewOS] Fetching " + url + "\n");
    let source = "";
    let transport = "Origin response (CORS-readable)";
    try {
      const response = await fetch(url, { mode: "cors", credentials: "omit", cache: "no-store", redirect: "follow" });
      if (!response.ok) throw new Error("Page request failed with HTTP " + response.status + ".");
      source = await response.text();
    } catch (directError) {
      // Most public sites do not grant CORS access to a GitHub Pages origin.
      // Reader fetches the destination server-side and returns its page DOM.
      // Use this for any public HTTP(S) destination, not just Google.
      // Keep the destination URL in the path. Request raw DOM through the
      // documented X-Respond-With header; never append this option to the
      // destination URL, where it would become that site's query string.
      const readerUrl = "https://r.jina.ai/" + url;
      let readerResponse;
      let requestedHtml = true;
      try {
        readerResponse = await fetch(readerUrl, {
          mode: "cors", credentials: "omit", cache: "no-store",
          headers: { "X-Respond-With": "html" }
        });
      } catch (readerError) {
        requestedHtml = false;
        try {
          readerResponse = await fetch(readerUrl, {
            mode: "cors", credentials: "omit", cache: "no-store"
          });
        } catch (fallbackError) {
          throw new Error("Direct page access failed (" + (directError.message || "CORS") +
            "); Reader HTML request failed (" + (readerError.message || "CORS preflight") +
            ") and text fallback failed (" + (fallbackError.message || "network error") + ").");
        }
      }
      if (!readerResponse.ok) {
        throw new Error("Direct page access failed (" + (directError.message || "CORS") +
          "); Reader returned HTTP " + readerResponse.status + ".");
      }
      source = await readerResponse.text();
      const contentType = readerResponse.headers.get("content-type") || "";
      if (!/(?:<!doctype\s+html|<html[\s>])/i.test(source)) {
        if (requestedHtml) {
          const fallbackResponse = await fetch(readerUrl, {
            mode: "cors", credentials: "omit", cache: "no-store"
          });
          if (!fallbackResponse.ok) {
            throw new Error("Reader returned no HTML and text fallback returned HTTP " + fallbackResponse.status + ".");
          }
          source = await fallbackResponse.text();
        }
        source = markdownReaderResponseToHtml(source, url);
        if (!/<html[\s>]/i.test(source)) {
          const preview = source.slice(0, 180).replace(/\s+/g, " ").trim();
          throw new Error("Reader returned no usable page content (content type: " +
            (contentType || "unknown") + "). Response starts: " + preview);
        }
        transport = "Reader text converted to HTML (not origin source)";
      } else {
        transport = "Reader-generated HTML (not guaranteed origin source)";
      }
      appendSerial("[WebViewOS] External page retrieved through " + transport +
        "; page scripts are not executed by the guest renderer.\n");

      appendSerial("[WebViewOS] External HTML retrieved through the reader bridge; page scripts are not executed by the guest renderer.\\n");
    }
    if (sequence !== pageLoadSequence) return;
    currentHtmlSource = source;
    currentHtmlUrl = url;
    currentHtmlTransport = transport;
    $("view_html").disabled = false;
    $("html_source_meta").textContent = url + " · " + new TextEncoder().encode(source).length.toLocaleString() + " bytes · " + transport;
    const document = extractGuestDocument(source, url);
    await waitForGuestBrowserMode();
    if (sequence !== pageLoadSequence) return;
    activePageLinks = document.links;
    activePageText = "";
    pageLineOffset = 0;
    renderPageLinks();
    await sendGuestPage(source, sequence);
    if (sequence === pageLoadSequence) setStatus("HTML sent to guest; waiting for render confirmation", "loading");
    appendSerial("[WebViewOS] " + transport + " sent " + new TextEncoder().encode(source).length + " original HTML bytes to the native guest renderer and indexed " + activePageLinks.length + " links.\n");
  }

  function navigate(url, addHistory = true) {
    const normalized = normalizeUrl(url);
    if (!normalized) {
      appendSerial("\n[WebVM] Enter a valid http:// or https:// URL.\n");
      return;
    }
    $("address").value = normalized;
    activePageLinks = [];
    activePageText = "";
    pageLineOffset = 0;
    currentHtmlSource = "";
    currentHtmlUrl = "";
    currentHtmlTransport = "";
    $("view_html").disabled = true;
    $("html_source_meta").textContent = "Load a page to inspect its response HTML.";
    renderPageLinks();
    if (addHistory) {
      addressHistory.splice(historyIndex + 1);
      addressHistory.push(normalized);
      historyIndex = addressHistory.length - 1;
    }
    if (!emulator || !osBooted) {
      pendingUrl = normalized;
      appendSerial("[WebVM] URL queued until the guest OS is ready: " + normalized + "\n");
      return;
    }
    loadGuestPage(normalized).catch((error) => {
      setStatus("Page load failed", "error");
      appendSerial("[WebViewOS] Page load error: " + (error.message || String(error)) + "\n");
    });
  }

  function sendTerminalCommand(command) {
    if (!emulator || !vmReady || !command.trim()) return;
    emulator.serial0_send(command + "\n");
    appendSerial("guest$ " + command + "\n");
  }

  function toggleSerial(open = !serialDrawerOpen) {
    serialDrawerOpen = open;
    $("serial_drawer").classList.toggle("open", open);
    $("serial_drawer").setAttribute("aria-hidden", String(!open));
    $("serial_toggle").setAttribute("aria-expanded", String(open));
    if (open) $("serial_input").focus();
  }

  function setCanvasDisplay() {
    const canvas = $("screen_canvas");
    canvas.style.maxWidth = "100%";
    canvas.style.maxHeight = "100%";
  }

  async function initializeVM() {
    const V86Constructor = window.V86 || window.V86Starter;
    if (typeof V86Constructor !== "function") {
      throw new Error(
        "v86 library did not load from ./v86/libv86.js (expected window.V86). " +
        "Check that the deployment contains ./v86/libv86.js and ./v86/v86.wasm, " +
        "then refresh the page after the Pages deployment finishes."
      );
    }
    progress("Preparing virtual PC", "Checking the split guest image…", 6);
    setStatus("Loading", "loading");
    const sizeResponse = await fetch("./iso/linux.iso.size", { cache: "no-store" });
    if (!sizeResponse.ok) {
      throw new Error("Guest image size manifest could not be loaded (HTTP " + sizeResponse.status + ").");
    }
    const imageSize = Number((await sizeResponse.text()).trim());
    if (!Number.isSafeInteger(imageSize) || imageSize <= 0) {
      throw new Error("Guest image size manifest is invalid.");
    }
    const imageChunkSize = 4 * 1024 * 1024;
    logDiagnostic("info", "storage", "Guest ISO: " + imageSize.toLocaleString() + " bytes; loading in " + (Math.ceil(imageSize / imageChunkSize)) + " static-hosting chunks.");

    const config = {
      ...VM_CONFIG,
      cdrom: {
        url: "./iso/linux.iso",
        async: true,
        size: imageSize,
        use_parts: true,
        fixed_chunk_size: imageChunkSize
      },
      screen_container: $("screen_container"),
      memory_size: 256 * 1024 * 1024,
      autostart: false
    };
    // Explicit canvas/text children are used by v86 as its screen output targets.
    config.screen_container = $("screen_container");
    // Register listeners before starting the CPU so startup errors are visible.
    emulator = new V86Constructor(config);
    // Route browser pointer movement and button events into v86's emulated
    // 8042 auxiliary port so the guest receives real PS/2 mouse packets.
    if (typeof emulator.mouse_set_enabled === "function") emulator.mouse_set_enabled(true);

    emulator.add_listener("download-progress", (event) => {
      if (event && Number.isFinite(event.loaded) && Number.isFinite(event.total) && event.total > 0) {
        const pct = Math.round(event.loaded / event.total * 100);
        progress("Downloading virtual machine", Math.max(0, pct) + "% downloaded", pct);
      }
    });
    emulator.add_listener("download-error", (error) => {
      imageLoadFailed = true;
      clearTimeout(startupWatchdog);
      const fileName = error && error.file_name ? error.file_name : "unknown VM asset";
      const requestStatus = error && error.request && error.request.status ? " (HTTP " + error.request.status + ")" : "";
      const message = "Failed to load " + fileName + requestStatus + ". " + (error && error.message ? error.message : "The browser could not retrieve this VM asset.");
      setStatus("Download error", "error");
      progress("Download failed", message, 0);
      logDiagnostic("error", "network", message);
    });
    let serialOutputLine = "";
    emulator.add_listener("serial0-output-byte", (output) => {
      const character = String.fromCharCode(output);
      serialOutputLine += character;
      if (character !== "\n") return;
      const text = serialOutputLine;
      serialOutputLine = "";
      appendSerial(text);
      const stage = text.match(/WEBVIEW_(BOOT|WAIT_X|NETWORK|NETWORK_READY|NETWORK_ERROR|INSTALLING_BROWSER|STARTING_BROWSER):?([^\r\n]*)/);
      if (stage) {
        const labels = {
          BOOT: ["Guest serial bridge started", "Waiting for the Linux desktop…", 94],
          WAIT_X: ["Waiting for Linux desktop", "The guest has not created its X display yet.", 95],
          NETWORK: ["Connecting Linux to the internet", "Requesting a network address from the virtual network…", 95],
          NETWORK_READY: ["Linux network connected", "Installing the guest browser…", 96],
          NETWORK_ERROR: ["Linux network unavailable", "The guest could not obtain a DHCP lease; browser download may fail.", 96],
          INSTALLING_BROWSER: ["Installing guest browser", "Tiny Core is downloading Dillo and its dependencies…", 97],
          STARTING_BROWSER: ["Starting guest browser", "Opening Dillo inside the Linux desktop…", 98]
        };
        const detail = labels[stage[1]];
        if (detail) {
          setStatus(detail[0], "loading");
          progress(detail[0], detail[1], detail[2]);
        }
      }
      const errorMatch = text.match(/WEBVIEW_ERROR:?([^\r\n]*)/);
      if (errorMatch) {
        vmReady = false;
        clearTimeout(startupWatchdog);
        const reason = errorMatch[1].trim() || "The guest browser could not start.";
        setStatus("Guest startup failed", "error");
        progress("Guest browser failed to start", reason, 0);
      }
      if (text.includes("WEBVIEW_MODE_READY")) guestBrowserMode = true;
      if (text.includes("WEBVIEW_RENDER_ERROR")) {
        setStatus("Guest HTML rendering failed", "error");
        logDiagnostic("error", "guest", "The guest received the HTML but its native renderer returned an error.");
      }
      if (text.includes("WEBVIEW_PAGE_RENDERED")) {
        setStatus("Guest renderer completed", "ready");
        logDiagnostic("info", "guest", "The guest confirmed that its HTML renderer completed the page pass.");
      }
      if (text.includes("WEBVIEW_OS_BOOTED")) {
        osBooted = true;
        clearTimeout(startupWatchdog);
        setStatus("WebViewOS booted · guest renderer ready", "ready");
        logDiagnostic("info", "guest", "Custom WebViewOS assembly kernel booted and reported readiness.");
        const queued = pendingUrl || normalizeUrl($("address").value);
        pendingUrl = "";
        if (queued) setTimeout(() => navigate(queued, false), 0);
      }
      if (text.includes("WEBVIEW_READY")) {
        vmReady = true;
        clearTimeout(startupWatchdog);
        setStatus("Guest ready", "ready");
        progress("Browser ready", "The guest browser is accepting URLs over serial.", 100);
        setTimeout(hideProgress, 1000);
        if (pendingUrl) {
          const queued = pendingUrl;
          pendingUrl = "";
          navigate(queued, false);
        }
      }
    });
    emulator.add_listener("emulator-ready", () => {
      if (imageLoadFailed) {
        setStatus("Guest image unavailable", "error");
        progress("WebViewOS image could not be loaded", "The emulator is not starting because one or more VM assets failed to download. Open Diagnostics for the failed filename.", 0);
        return;
      }
      // No CI snapshot is currently published; start the guest immediately.
      progress("Starting WebViewOS", "Launching the custom x86 guest OS…", 92);
      setStatus("Booting WebViewOS", "loading");
      logDiagnostic("info", "emulator", "Emulator assets loaded; starting virtual CPU.");
      emulator.run().catch((error) => {
        setStatus("WebViewOS boot failed", "error");
        logDiagnostic("error", "emulator", "VM run failed: " + (error.message || String(error)));
        progress("WebViewOS could not start", error.message || String(error), 0);
      });
    });
    emulator.add_listener("emulator-started", () => {
      vmStarted = true;
      setStatus("WebViewOS running · browser engine pending", "loading");
      progress("WebViewOS is running", "The custom assembly kernel is active. The browser engine has not been integrated yet.", 96);
      // The guest display is already live; get the loading card out of the way
      // so mouse, keyboard and desktop interaction are immediately available.
      hideProgress();
      logDiagnostic("info", "emulator", "Guest CPU started; loading overlay hidden and desktop input enabled.");
      // CPU start is not guest readiness; WEBVIEW_OS_BOOTED from the custom kernel confirms boot.
      if (addressHistory.length === 0) {
        const initial = normalizeUrl($("address").value);
        if (initial) {
          addressHistory.push(initial);
          historyIndex = 0;
        }
      }
      appendSerial("\n[WebViewOS] Emulator started. Waiting for the custom assembly kernel.\n");
    });
    setCanvasDisplay();
  }

  $("view_html").addEventListener("click", () => {
    if (!currentHtmlSource) return;
    $("html_source_meta").textContent = currentHtmlUrl + " · " +
      new TextEncoder().encode(currentHtmlSource).length.toLocaleString() + " bytes · " + currentHtmlTransport;
    $("html_source_text").value = currentHtmlSource;
    $("html_source_dialog").showModal();
  });
  $("html_source_close").addEventListener("click", () => $("html_source_dialog").close());
  $("html_source_copy").addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(currentHtmlSource);
      $("html_source_copy").textContent = "Copied";
      setTimeout(() => { $("html_source_copy").textContent = "Copy"; }, 1500);
    } catch (error) {
      appendSerial("[WebViewOS] Could not copy HTML source: " + (error.message || String(error)) + "\n");
    }
  });
  $("html_source_download").addEventListener("click", () => {
    if (!currentHtmlSource) return;
    const blob = new Blob([currentHtmlSource], { type: "text/html;charset=utf-8" });
    const objectUrl = URL.createObjectURL(blob);
    const anchor = document.createElement("a");
    anchor.href = objectUrl;
    anchor.download = (new URL(currentHtmlUrl)).hostname.replace(/[^a-z0-9.-]/gi, "_") + ".html";
    anchor.click();
    URL.revokeObjectURL(objectUrl);
  });
  $("address_form").addEventListener("submit", (event) => {
    event.preventDefault();
    navigate($("address").value);
  });
  $("back").addEventListener("click", () => keyAltArrow("left"));
  $("forward").addEventListener("click", () => keyAltArrow("right"));
  $("reload").addEventListener("click", () => pressKey([0x3f])); // F5
  $("save_state").addEventListener("click", () => save_state().catch((e) => {
    setStatus("Save failed", "error"); appendSerial("\n[WebVM] Save error: " + e.message + "\n");
  }));
  $("restore_state").addEventListener("click", () => restore_state().catch((e) => {
    setStatus("Restore failed", "error"); appendSerial("\n[WebVM] Restore error: " + e.message + "\n");
  }));
  $("serial_toggle").addEventListener("click", () => toggleSerial());
  $("keyboard_toggle").addEventListener("click", () => {
    virtualKeyboardOpen = !virtualKeyboardOpen;
    $("virtual_keyboard").classList.toggle("open", virtualKeyboardOpen);
    $("virtual_keyboard").setAttribute("aria-hidden", String(!virtualKeyboardOpen));
    $("keyboard_toggle").setAttribute("aria-expanded", String(virtualKeyboardOpen));
    if (virtualKeyboardOpen) $("guest_text").focus();
  });
  $("keyboard_close").addEventListener("click", () => {
    virtualKeyboardOpen = false;
    $("virtual_keyboard").classList.remove("open");
    $("virtual_keyboard").setAttribute("aria-hidden", "true");
    $("keyboard_toggle").setAttribute("aria-expanded", "false");
  });
  const virtualKeySequences = {
    enter: [0x1c, 0x9c],
    tab: [0x0f, 0x8f],
    escape: [0x01, 0x81],
    backspace: [0x0e, 0x8e],
    space: [0x39, 0xb9],
    ctrl: [0x1d, 0x9d],
    alt: [0x38, 0xb8],
    left: [0xe0, 0x4b, 0xe0, 0xcb],
    up: [0xe0, 0x48, 0xe0, 0xc8],
    down: [0xe0, 0x50, 0xe0, 0xd0],
    right: [0xe0, 0x4d, 0xe0, 0xcd]
  };
  $("virtual_keyboard").addEventListener("click", (event) => {
    const key = event.target.closest("[data-vkey]");
    if (!key || !emulator || !vmStarted) return;
    const sequence = virtualKeySequences[key.dataset.vkey];
    if (sequence) emulator.keyboard_send_scancodes(sequence);
  });
  $("keyboard_send").addEventListener("click", async () => {
    if (!emulator || !vmStarted) return;
    const input = $("guest_text");
    const send = $("keyboard_send");
    const value = input.value.slice(0, 127);
    if (!value) return;
    send.disabled = true;
    input.disabled = true;
    try {
      // Pace mobile text in short bursts so the guest IRQ keyboard queue
      // can drain between bursts instead of dropping characters.
      for (let offset = 0; offset < value.length; offset += 6) {
        emulator.keyboard_send_text(value.slice(offset, offset + 6));
        await new Promise((resolve) => setTimeout(resolve, 80));
      }
    } finally {
      input.value = "";
      input.disabled = false;
      send.disabled = false;
      input.blur();
    }
  });
  $("guest_text").addEventListener("keydown", (event) => {
    if (event.key === "Enter") {
      event.preventDefault();
      $("keyboard_send").click();
    }
  });
  $("page_scroll_up").addEventListener("click", () => moveGuestPageWindow(-1));
  $("page_scroll_down").addEventListener("click", () => moveGuestPageWindow(1));
  // A vertical swipe on the guest display moves through the retained page text.
  let guestSwipeStartY = null;
  $("screen_container").addEventListener("pointerdown", (event) => {
    if (!activePageText || event.target.closest("button, input, form")) return;
    guestSwipeStartY = event.clientY;
  });
  $("screen_container").addEventListener("pointerup", (event) => {
    if (guestSwipeStartY === null) return;
    const delta = event.clientY - guestSwipeStartY;
    guestSwipeStartY = null;
    if (Math.abs(delta) < 35) return;
    moveGuestPageWindow(delta > 0 ? -1 : 1);
  });
  $("screen_container").addEventListener("pointercancel", () => { guestSwipeStartY = null; });
    $("serial_close").addEventListener("click", () => toggleSerial(false));
  $("clear_serial").addEventListener("click", () => {
    serialBuffer = "";
    diagnosticEntries.length = 0;
    renderDiagnostics();
  });
  ["diagnostic_level", "diagnostic_category", "diagnostic_search"].forEach((id) =>
    $(id).addEventListener(id === "diagnostic_search" ? "input" : "change", renderDiagnostics)
  );
  $("pause_diagnostics").addEventListener("click", () => {
    diagnosticsPaused = !diagnosticsPaused;
    $("pause_diagnostics").textContent = diagnosticsPaused ? "Resume" : "Pause";
    $("pause_diagnostics").setAttribute("aria-pressed", String(diagnosticsPaused));
    if (!diagnosticsPaused) renderDiagnostics();
  });
  $("copy_diagnostics").addEventListener("click", async () => {
    const level = $("diagnostic_level").value;
    const category = $("diagnostic_category").value;
    const query = $("diagnostic_search").value.trim().toLowerCase();
    const filtered = diagnosticEntries.filter((entry) =>
      (level === "all" || entry.level === level) &&
      (category === "all" || entry.category === category) &&
      (!query || entry.message.toLowerCase().includes(query) || entry.category.includes(query))
    );
    const content = filtered.map((entry) =>
      "[" + entry.time + "] [" + entry.level.toUpperCase() + "] [" + entry.category.toUpperCase() + "] " + entry.message
    ).join("\n");
    try {
      if (navigator.clipboard && window.isSecureContext) await navigator.clipboard.writeText(content);
      else {
        const temporary = document.createElement("textarea");
        temporary.value = content;
        temporary.style.position = "fixed";
        temporary.style.opacity = "0";
        document.body.appendChild(temporary);
        temporary.select();
        document.execCommand("copy");
        temporary.remove();
      }
      logDiagnostic("info", "system", "Copied " + filtered.length + " filtered diagnostic entries.");
    } catch (error) {
      logDiagnostic("error", "system", "Could not copy diagnostics: " + (error.message || String(error)));
    }
  });
  $("serial_form").addEventListener("submit", (event) => {
    event.preventDefault();
    const input = $("serial_input");
    sendTerminalCommand(input.value);
    input.value = "";
  });
  $("fullscreen").addEventListener("click", async () => {
    try {
      if (!document.fullscreenElement) await $("screen_container").requestFullscreen();
      else await document.exitFullscreen();
    } catch (error) { appendSerial("[WebVM] Fullscreen unavailable: " + error.message + "\n"); }
  });

  // Convert touch taps/drags into mouse events understood by v86's screen handlers.
  const guestScreen = $("screen_container");
  let activeTouchId = null;
  let touchIsDown = false;
  function dispatchTouchMouse(type, touch, buttons) {
    const target = document.elementFromPoint(touch.clientX, touch.clientY);
    const event = new MouseEvent(type, {
      bubbles: true, cancelable: true, view: window,
      clientX: touch.clientX, clientY: touch.clientY,
      screenX: touch.screenX, screenY: touch.screenY,
      button: 0, buttons
    });
    (target && guestScreen.contains(target) ? target : guestScreen).dispatchEvent(event);
  }
  guestScreen.addEventListener("touchstart", (event) => {
    if (!event.changedTouches.length) return;
    event.preventDefault();
    const touch = event.changedTouches[0];
    activeTouchId = touch.identifier;
    touchIsDown = true;
    dispatchTouchMouse("mousedown", touch, 1);
  }, { passive: false });
  guestScreen.addEventListener("touchmove", (event) => {
    if (!touchIsDown) return;
    const touch = Array.from(event.changedTouches).find((item) => item.identifier === activeTouchId);
    if (!touch) return;
    event.preventDefault();
    dispatchTouchMouse("mousemove", touch, 1);
  }, { passive: false });
  const finishTouch = (event) => {
    if (!touchIsDown) return;
    const touch = Array.from(event.changedTouches).find((item) => item.identifier === activeTouchId);
    if (touch) {
      event.preventDefault();
      dispatchTouchMouse("mouseup", touch, 0);
    }
    touchIsDown = false;
    activeTouchId = null;
  };
  guestScreen.addEventListener("touchend", finishTouch, { passive: false });
  guestScreen.addEventListener("touchcancel", finishTouch, { passive: false });

  $("screen_container").addEventListener("click", () => {
    if (!("ontouchstart" in window) && document.pointerLockElement !== $("screen_container") && $("screen_container").requestPointerLock) {
      $("screen_container").requestPointerLock();
    }
  });
  $("toolbar").addEventListener("click", () => {
    if (document.pointerLockElement && document.exitPointerLock) document.exitPointerLock();
  });
  // Arrow keys scroll the currently loaded guest document without sending
  // those keys into the emulated keyboard. PageUp/PageDown move a larger step.
  window.addEventListener("keydown", (event) => {
    if (!activePageText || !osBooted || event.altKey || event.ctrlKey || event.metaKey) return;
    const target = event.target;
    if (target && target.closest && target.closest("input, textarea, select, button, [contenteditable=true]")) return;
    if (event.key === "ArrowUp") {
      event.preventDefault();
      event.stopPropagation();
      moveGuestPageWindow(-1, 3);
    } else if (event.key === "ArrowDown") {
      event.preventDefault();
      event.stopPropagation();
      moveGuestPageWindow(1, 3);
    } else if (event.key === "PageUp") {
      event.preventDefault();
      event.stopPropagation();
      moveGuestPageWindow(-1, 18);
    } else if (event.key === "PageDown") {
      event.preventDefault();
      event.stopPropagation();
      moveGuestPageWindow(1, 18);
    } else if (event.key === "Home") {
      event.preventDefault();
      event.stopPropagation();
      pageLineOffset = 0;
      const sequence = ++pageLoadSequence;
      renderPageLinks();
      renderGuestPageWindow(sequence).catch((error) => appendSerial("[WebViewOS] Page scroll error: " + (error.message || String(error)) + "\\n"));
    } else if (event.key === "End") {
      event.preventDefault();
      event.stopPropagation();
      pageLineOffset = Math.max(0, activePageText.split("\\n").length - PAGE_WINDOW_LINES);
      const sequence = ++pageLoadSequence;
      renderPageLinks();
      renderGuestPageWindow(sequence).catch((error) => appendSerial("[WebViewOS] Page scroll error: " + (error.message || String(error)) + "\\n"));
    }
  }, true);

  // Link references are rendered inside the guest page as [F1]...[F9].
  // Capture these function keys before v86 so they navigate through the host fetch bridge.
  window.addEventListener("keydown", (event) => {
    const match = /^F([1-9])$/.exec(event.key);
    if (!match || !osBooted || !activePageLinks[Number(match[1]) - 1]) return;
    if (event.target && event.target.closest && event.target.closest("input, textarea, select, button")) return;
    event.preventDefault();
    event.stopPropagation();
    navigate(activePageLinks[Number(match[1]) - 1].url);
  }, true);

  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && document.pointerLockElement && document.exitPointerLock) {
      document.exitPointerLock();
    }
  });
  document.addEventListener("pointerlockchange", () => {
    if (document.pointerLockElement !== $("screen_container")) return;
    // v86's own mouse handler consumes pointer events on the screen container.
  });

  if ("serviceWorker" in navigator && location.protocol.startsWith("http")) {
    window.addEventListener("load", () => {
      navigator.serviceWorker.register("./sw.js", { updateViaCache: "none" })
        .then((registration) => registration.update())
        .catch((error) => {
          console.warn("Service worker registration/update failed:", error);
        });
    });
  }

  // Surface browser-console warnings and errors in the same filterable diagnostics stream.
  ["warn", "error"].forEach((method) => {
    const original = console[method].bind(console);
    console[method] = (...args) => {
      try {
        logDiagnostic(method === "error" ? "error" : "warning", "browser",
          args.map((item) => item instanceof Error ? (item.stack || item.message) : String(item)).join(" "));
      } catch (_) {}
      original(...args);
    };
  });

  window.addEventListener("online", () => logDiagnostic("info", "network", "Browser network connection restored."));
  window.addEventListener("offline", () => logDiagnostic("warning", "network", "Browser reports offline mode."));
  document.addEventListener("visibilitychange", () =>
    logDiagnostic("debug", "system", "Document visibility changed: " + document.visibilityState)
  );

  logDiagnostic("info", "system", "Diagnostics initialized.");

  // Start v86 directly: it reports its own download progress and errors.
  // Avoid a separate chain of HEAD requests that can stall silently on mobile browsers.
  let startupWatchdog = setTimeout(() => {
    if (vmReady || osBooted) return;
    const message = "WebViewOS did not report its kernel boot signal within 3 minutes. Check the serial diagnostics for the last boot output.";
    setStatus("WebViewOS startup timeout", "error");
    progress("WebViewOS is taking too long", message, 0);
    appendSerial("[WebVM] " + message + "\n");
  }, 180000);

  window.addEventListener("error", (event) => {
    if (!vmReady && event.message) {
      appendSerial("[WebVM] Browser error: " + event.message + "\n");
    }
  });
  window.addEventListener("unhandledrejection", (event) => {
    if (!vmReady) {
      const reason = event.reason && (event.reason.message || event.reason);
      appendSerial("[WebVM] Startup rejection: " + String(reason || "Unknown error") + "\n");
    }
  });

  initializeVM().catch((error) => {
    clearTimeout(startupWatchdog);
    console.error(error);
    setStatus("VM unavailable", "error");
    progress("Could not start virtual PC", error.message || String(error), 0);
    appendSerial("[WebVM] Startup error: " + (error.message || String(error)) + "\n");
  });

  // Expose state operations for debugging and console use.
  window.save_state = save_state;
  window.restore_state = restore_state;
})();
