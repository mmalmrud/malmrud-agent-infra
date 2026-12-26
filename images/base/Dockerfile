# syntax=docker/dockerfile:1
ARG NODE_VERSION=22.22.2

# ---- build stage: compile node-pty and install pinned packages ----
FROM node:${NODE_VERSION}-bookworm-slim AS build
ARG PI_VERSION=1.12.0
ARG PIWEB_VERSION=1.202612.6
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 make g++ ca-certificates \
 && rm -rf /var/lib/apt/lists/*
RUN npm install -g --omit=dev --no-audit --no-fund \
      "@earendil-works/pi-coding-agent@${PI_VERSION}" \
      "@jmfederico/pi-web@${PIWEB_VERSION}" \
      --allow-scripts=node-pty

# ---- runtime stage ----
FROM node:${NODE_VERSION}-bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      git bash ca-certificates curl jq ripgrep python3 openssh-client tini \
 && rm -rf /var/lib/apt/lists/*

COPY --from=build /usr/local/lib/node_modules /usr/local/lib/node_modules
# Recreate the global bin links (npm made them in the build stage only).
RUN node -e 'const fs=require("fs"),path=require("path");const root="/usr/local/lib/node_modules";for(const pkg of ["@earendil-works/pi-coding-agent","@jmfederico/pi-web"]){const j=JSON.parse(fs.readFileSync(path.join(root,pkg,"package.json")));const bin=typeof j.bin==="string"?{[j.name.split("/").pop()]:j.bin}:(j.bin||{});for(const [n,t] of Object.entries(bin)){const tgt=path.join(root,pkg,t);fs.chmodSync(tgt,0o755);fs.symlinkSync(tgt,path.join("/usr/local/bin",n))}}'

COPY AGENTS.md /opt/piweb/AGENTS.md
COPY start.sh /usr/local/bin/start.sh
RUN chmod 0755 /usr/local/bin/start.sh \
 && mkdir -p /data /workspace && chown node:node /data /workspace

ENV HOME=/data/home \
    XDG_CONFIG_HOME=/data/config \
    PI_WEB_HOST=0.0.0.0 \
    PI_WEB_PORT=8504 \
    PI_WEB_DATA_DIR=/data/pi-web \
    PI_WEB_SESSIOND_SOCKET=/data/pi-web/sessiond.sock \
    PI_CODING_AGENT_DIR=/data/home/.pi/agent

USER node
WORKDIR /workspace
EXPOSE 8504
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD curl -fsS http://127.0.0.1:8504/api/pi-web/runtime || exit 1
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["/usr/local/bin/start.sh"]
