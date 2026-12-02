#!/bin/sh
set -eu
# ACCOUNT: optional QQ uin for quick login; without it the WebUI / logs show a QR code.
# Chromium's sandbox needs privileges a container doesn't have; the container is the sandbox.
# --disable-gpu: Xvfb has no GPU, so don't let Chromium try (and crash-loop) the GPU process.
if [ -n "${ACCOUNT:-}" ]; then
  set -- -q "$ACCOUNT"
fi
exec xvfb-run -a -s '-screen 0 1280x720x24' qq --no-sandbox --disable-gpu "$@"
