(() => {
  "use strict";
  const $ = (id) => document.getElementById(id);
  const screen = $("screen");
  const placeholder = $("screen-placeholder");
  const status = $("status");
  const footerStatus = $("footer-status");
  const statusDot = $("status-dot");
  const serialOutput = $("serial-output");
  const buttons = ["pause","resume","reset","save","restore","stop"].reduce((o,id)=>(o[id]=$(id),o),{});
  let emulator = null;
  let running = false;
  let savedState = null;

  function setStatus(message, live = running) {
    status.textContent = message;
    footerStatus.textContent = live ? "Running" : message;
    statusDot.classList.toggle("live", live);
  }
  function enableControls(active) {
    Object.values(buttons).forEach(button => button.disabled = !active);
  }
  function appendSerial(text) {
    serialOutput.textContent += String(text);
    serialOutput.scrollTop = serialOutput.scrollHeight;
  }
  function runtimeAvailable() {
    return typeof window.V86Starter === "function";
  }
  async function startVM() {
    if (emulator) return;
    if (!runtimeAvailable()) {
      setStatus("v86 runtime not found. Add the v86 distribution under ./v86/.");
      $("runtime-hint").textContent = "Missing ./v86/build/libv86.js";
      return;
    }
    const diskUrl = new URLSearchParams(location.search).get("disk") || "./images/disk.img";
    const biosUrl = "./v86/bios/seabios.bin";
    const vgaBiosUrl = "./v86/bios/vgabios.bin";
    if (!window.V86Starter) return;
    $("start").disabled = true;
    setStatus("Loading virtual machine…", false);
    try {
      emulator = new V86Starter({
        wasm_path: "./v86/build/v86.wasm",
        memory_size: 256 * 1024 * 1024,
        vga_memory_size: 8 * 1024 * 1024,
        screen_container: screen,
        bios: { url: biosUrl },
        vga_bios: { url: vgaBiosUrl },
        cdrom: { url: diskUrl },
        autostart: true
      });
      emulator.add_listener("emulator-ready", () => {
        placeholder.hidden = true;
        running = true;
        enableControls(true);
        setStatus("Virtual machine ready", true);
        $("runtime-hint").textContent = "VM active";
      });
      emulator.add_listener("download-progress", progress => {
        if (progress && progress.total) setStatus("Downloading disk " + Math.round(progress.loaded / progress.total * 100) + "%", false);
      });
      emulator.add_listener("serial0-output-byte", byte => appendSerial(String.fromCharCode(byte)));
      emulator.add_listener("emulator-stopped", () => {
        running = false;
        setStatus("Stopped", false);
      });
    } catch (error) {
      console.error(error);
      emulator = null;
      $("start").disabled = false;
      setStatus("Could not start VM: " + error.message, false);
    }
  }
  function requireVM() {
    if (!emulator) throw new Error("Start the virtual machine first.");
    return emulator;
  }
  $("start").addEventListener("click", startVM);
  buttons.pause.addEventListener("click", () => { if (emulator) { emulator.stop(); running = false; setStatus("Paused", false); } });
  buttons.resume.addEventListener("click", () => { if (emulator) { emulator.run(); running = true; setStatus("Running", true); } });
  buttons.reset.addEventListener("click", () => { if (emulator) { emulator.restart(); setStatus("Restarting…", true); } });
  buttons.stop.addEventListener("click", () => {
    if (!emulator) return;
    emulator.stop();
    emulator.destroy();
    emulator = null;
    running = false;
    placeholder.hidden = false;
    $("start").disabled = false;
    enableControls(false);
    setStatus("Stopped", false);
  });
  buttons.save.addEventListener("click", async () => {
    try {
      savedState = await requireVM().save_state();
      const blob = new Blob([savedState], {type:"application/octet-stream"});
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url; a.download = "v86-state.bin"; a.click();
      URL.revokeObjectURL(url);
      setStatus("State downloaded", running);
    } catch (error) { setStatus("Save failed: " + error.message, running); }
  });
  buttons.restore.addEventListener("click", async () => {
    try {
      const picker = document.createElement("input");
      picker.type = "file"; picker.accept = ".bin,.state,application/octet-stream";
      picker.onchange = async () => {
        const file = picker.files && picker.files[0];
        if (!file) return;
        try { await requireVM().restore_state(await file.arrayBuffer()); setStatus("State restored", running); }
        catch (error) { setStatus("Restore failed: " + error.message, running); }
      };
      picker.click();
    } catch (error) { setStatus("Restore failed: " + error.message, running); }
  });
  $("address-form").addEventListener("submit", event => {
    event.preventDefault();
    const value = $("address").value.trim();
    if (!value) return;
    // The address bar is a guest-facing command hint; it does not navigate the host page.
    appendSerial("\n[Address requested] " + value + "\n");
    $("serial-drawer").hidden = false;
    setStatus("Address entered in console; guest OS navigation is required", running);
  });
  $("serial-toggle").addEventListener("click", () => $("serial-drawer").hidden = !$("serial-drawer").hidden);
  $("serial-close").addEventListener("click", () => $("serial-drawer").hidden = true);
  $("serial-form").addEventListener("submit", event => {
    event.preventDefault();
    const input = $("serial-input");
    if (!input.value || !emulator) return;
    for (const char of input.value + "\n") emulator.serial0_send(char);
    input.value = "";
  });
  $("fullscreen").addEventListener("click", async () => {
    try {
      if (!document.fullscreenElement) await screen.requestFullscreen();
      else await document.exitFullscreen();
    } catch (error) { setStatus("Fullscreen unavailable: " + error.message, running); }
  });
  if ("serviceWorker" in navigator && location.protocol !== "file:") {
    window.addEventListener("load", () => navigator.serviceWorker.register("./sw.js").catch(console.warn));
  }
  enableControls(false);
  if (!runtimeAvailable()) setStatus("Ready · add v86 runtime assets to start", false);
})();