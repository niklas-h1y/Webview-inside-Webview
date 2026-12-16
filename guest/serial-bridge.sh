#!/bin/sh
# Tiny Core Linux COM1 URL bridge. The host writes one URL per line.
SERIAL=/dev/ttyS0
LOG=/tmp/webview-serial.log

while [ ! -c "$SERIAL" ]; do sleep 1; done
stty -F "$SERIAL" 115200 raw -echo -ixon -ixoff 2>/dev/null || true

# bootlocal.sh can run before X starts; wait for the desktop before launching Dillo.
export DISPLAY=:0
tries=0
while [ ! -S /tmp/.X11-unix/X0 ] && [ "$tries" -lt 180 ]; do
  sleep 1
  tries=$((tries + 1))
done
if [ ! -S /tmp/.X11-unix/X0 ]; then
  echo "WEBVIEW_ERROR: X desktop did not start" >"$SERIAL"
  exit 1
fi

if ! command -v dillo >/dev/null 2>&1; then
  if command -v tce-load >/dev/null 2>&1; then
    tce-load -wi dillo >>"$LOG" 2>&1
  fi
fi

if command -v dillo >/dev/null 2>&1; then
  dillo about:blank >>"$LOG" 2>&1 &
  DILLO_PID=$!
  sleep 2
  if kill -0 "$DILLO_PID" 2>/dev/null; then
    echo "WEBVIEW_READY" >"$SERIAL"
  else
    echo "WEBVIEW_ERROR: Dillo failed to start; see $LOG" >"$SERIAL"
    exit 1
  fi
else
  echo "WEBVIEW_ERROR: dillo unavailable" >"$SERIAL"
fi

while IFS= read -r url; do
  case "$url" in
    http://*|https://*)
      if command -v dillo >/dev/null 2>&1; then
        dillo "$url" >>"$LOG" 2>&1 &
      fi
      ;;
    *)
      echo "WEBVIEW_ERROR: invalid URL" >"$SERIAL"
      ;;
  esac
done <"$SERIAL"
