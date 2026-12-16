#!/bin/sh
# Tiny Core Linux COM1 URL bridge. The host writes one URL per line.
SERIAL=/dev/ttyS0
LOG=/tmp/webview-serial.log

emit() {
  printf '%s\n' "$1" >"$SERIAL"
}

# Bring up v86's emulated NE2000 adapter before attempting to install a browser.
# Load the standard 8250 UART driver before waiting for COM1 to appear.
if command -v modprobe >/dev/null 2>&1; then
  modprobe 8250 >/dev/null 2>&1 || true
  modprobe serial8250 >/dev/null 2>&1 || true
fi
tries=0
while [ ! -c "$SERIAL" ] && [ "$tries" -lt 30 ]; do
  sleep 1
  tries=$((tries + 1))
done
if [ ! -c "$SERIAL" ]; then
  mknod "$SERIAL" c 4 64 2>/dev/null || true
fi
if [ ! -c "$SERIAL" ]; then exit 1; fi
stty -F "$SERIAL" 115200 raw -echo -ixon -ixoff 2>/dev/null || true

emit "WEBVIEW_BOOT"
if command -v modprobe >/dev/null 2>&1; then
  modprobe 8390 >/dev/null 2>&1 || true
  modprobe ne2k-pci >/dev/null 2>&1 || true
fi
if command -v ifconfig >/dev/null 2>&1; then
  ifconfig eth0 up >/dev/null 2>&1 || true
fi

NETWORK_OK=0
if command -v udhcpc >/dev/null 2>&1; then
  attempt=1
  while [ "$attempt" -le 3 ]; do
    emit "WEBVIEW_NETWORK: requesting DHCP lease (attempt $attempt/3)"
    if udhcpc -i eth0 -q -n -t 5 -T 3 >>"$LOG" 2>&1; then
      NETWORK_OK=1
      break
    fi
    attempt=$((attempt + 1))
    sleep 2
  done
fi
if [ "$NETWORK_OK" -eq 1 ]; then
  emit "WEBVIEW_NETWORK_READY"
else
  emit "WEBVIEW_NETWORK_ERROR: no DHCP lease on eth0; browser download may fail"
fi

# bootlocal.sh may run before X starts. Report the wait instead of failing silently.
export DISPLAY=:0
tries=0
while [ ! -S /tmp/.X11-unix/X0 ] && [ "$tries" -lt 75 ]; do
  if [ $((tries % 10)) -eq 0 ]; then
    emit "WEBVIEW_WAIT_X"
  fi
  sleep 1
  tries=$((tries + 1))
done
if [ ! -S /tmp/.X11-unix/X0 ]; then
  emit "WEBVIEW_ERROR: X desktop did not start within 75 seconds"
  exit 1
fi

if ! command -v dillo >/dev/null 2>&1; then
  if [ "$NETWORK_OK" -ne 1 ]; then
    emit "WEBVIEW_ERROR: guest network is offline; cannot download Dillo"
    exit 1
  fi
  emit "WEBVIEW_INSTALLING_BROWSER"
  if command -v tce-load >/dev/null 2>&1; then
    # -w downloads Dillo and its dependencies; -i loads it for this session
    # and records it for subsequent boots when Tiny Core has persistent TCE storage.
    if ! tce-load -wi dillo >>"$LOG" 2>&1; then
      emit "WEBVIEW_ERROR: Dillo install failed; check /tmp/webview-serial.log and guest networking"
      exit 1
    fi
  fi
fi

if command -v dillo >/dev/null 2>&1; then
  emit "WEBVIEW_STARTING_BROWSER"
  dillo about:blank >>"$LOG" 2>&1 &
  DILLO_PID=$!
  sleep 3
  if kill -0 "$DILLO_PID" 2>/dev/null; then
    emit "WEBVIEW_READY"
  else
    emit "WEBVIEW_ERROR: Dillo exited during startup; see /tmp/webview-serial.log"
    exit 1
  fi
else
  emit "WEBVIEW_ERROR: Dillo unavailable; tce-load is missing or extension installation failed"
  exit 1
fi

# Keep COM1 open for host navigation commands.
while IFS= read -r url; do
  case "$url" in
    http://*|https://*)
      dillo "$url" >>"$LOG" 2>&1 &
      ;;
    *)
      emit "WEBVIEW_ERROR: invalid URL received over serial"
      ;;
  esac
done <"$SERIAL"
