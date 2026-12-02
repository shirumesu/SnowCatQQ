# syntax=docker/dockerfile:1
# SnowCat on Linux QQ: lets macOS (arm64) and Linux hosts run the bot in a container.
# The Windows 9.9.37 path is release-tools/build/snowcat-run.ps1.
#
# Tencent's CDN refuses scripted downloads, so fetch the Linux QQ .deb that matches the
# host CPU in a browser (https://im.qq.com/linuxqq/index.shtml) and save it as
# docker/linuxqq.deb before building. Packet offsets exist for 3.2.33-52892; on newer
# builds (e.g. 3.2.35-54395) login and messaging work but packet-based actions are off.

FROM node:24-bookworm-slim AS build
WORKDIR /src
RUN corepack enable && corepack prepare pnpm@9.15.9 --activate
COPY . .
RUN pnpm install --frozen-lockfile --ignore-scripts \
 && pnpm --filter snowcat-webui-frontend run build \
 && pnpm run build:shell \
 && cp -r packages/snowcat-shell/dist /out \
 && cd /out \
 && npm install --omit=dev --no-audit --no-fund

FROM debian:bookworm-slim
COPY docker/linuxqq.deb /tmp/linuxqq.deb
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      /tmp/linuxqq.deb tini xvfb xauth ca-certificates fonts-noto-cjk \
      libgbm1 libasound2 libnss3 libxss1 libsecret-1-0 libnotify4 \
 && rm -rf /var/lib/apt/lists/* /tmp/linuxqq.deb \
 && useradd --create-home --uid 1000 snowcat \
 && mkdir -p /data /home/snowcat/.config/QQ \
 && chown -R snowcat:snowcat /data /home/snowcat/.config

# npm must run outside the pnpm workspace (same as CI), hence /out
COPY --from=build /out /app/napcat
# Point QQ's Electron entry at the SnowCat loader; QQ's own code keeps running after it.
RUN printf "(async () => { await import('file:///app/napcat/napcat.mjs'); })();\n" > /opt/QQ/resources/app/loadNapCat.js \
 && sed -i 's|"main": *"[^"]*"|"main": "./loadNapCat.js"|' /opt/QQ/resources/app/package.json \
 && grep -q '"main": "./loadNapCat.js"' /opt/QQ/resources/app/package.json

COPY docker/entrypoint.sh /entrypoint.sh
USER snowcat
# config / logs / plugins live in NAPCAT_WORKDIR; QQ login state lives in ~/.config/QQ
ENV NAPCAT_WORKDIR=/data
VOLUME ["/data", "/home/snowcat/.config/QQ"]
EXPOSE 6099
# tini as PID 1: xvfb-run never sees Xvfb's ready signal as PID 1, and Electron does not reap zombies
ENTRYPOINT ["/usr/bin/tini", "--", "/entrypoint.sh"]
