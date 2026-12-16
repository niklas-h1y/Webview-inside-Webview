#!/bin/sh
# Tiny Core Linux COM1 URL bridge. The host writes one URL per line.
SERIAL=/dev/ttyS0
LOG=/tmp/webview-serial.log

while [ ! -c "$SERIAL" ]; do sleep 1; done
stty -F "$SERIAL" 115200 raw -echo -ixon -ixoff 2>/dev/null || true

# Tiny Core's bootlocal runs after the X session is normally available.
export DISPLAY=:0
if ! command -v dillo >/dev/null 2>&1; then
  tce-load -wi dillo >>"$LOG" 2>&1
fi

if command -v dillo >/dev/null 2>&1; then
  dillo about:blank >>"$LOG" 2>&1 &
  echo "WEBVIEW_READY" >"$SERIAL"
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
