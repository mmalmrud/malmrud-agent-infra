# syntax=docker/dockerfile:1
ARG NODE_VERSION=22.22.2
ARG UV_VERSION=0.14.0

# Official static uv binaries.
FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv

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
# Beyond pi-web's needs: fd-find for pi's file search (else pi downloads it), python3-venv so any agent can
# make a venv, file/less/procps for inspection and process control, unzip/zip/patch for archives and diffs,
# uv for fast Python installs.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      git bash ca-certificates curl jq ripgrep python3 openssh-client tini \
      python3-venv fd-find file less procps unzip zip patch \
 && rm -rf /var/lib/apt/lists/* \
 && ln -s /usr/bin/fdfind /usr/bin/fd \
 && echo 'PATH="$PATH:$HOME/.local/bin"' > /etc/profile.d/piweb-local-bin.sh
COPY --from=uv /uv /uvx /usr/local/bin/

COPY --from=build /usr/local/lib/node_modules /usr/local/lib/node_modules
# Recreate the global bin links (npm made them in the build stage only).
RUN node -e 'const fs=require("fs"),path=require("path");const root="/usr/local/lib/node_modules";for(const pkg of ["@earendil-works/pi-coding-agent","@jmfederico/pi-web"]){const j=JSON.parse(fs.readFileSync(path.join(root,pkg,"package.json")));const bin=typeof j.bin==="string"?{[j.name.split("/").pop()]:j.bin}:(j.bin||{});for(const [n,t] of Object.entries(bin)){const tgt=path.join(root,pkg,t);fs.chmodSync(tgt,0o755);fs.symlinkSync(tgt,path.join("/usr/local/bin",n))}}'

COPY AGENTS.md /opt/piweb/AGENTS.md
# Fleet-wide pi model/provider config: named build context `piconfig` (= config/pi).
# Build with: docker build --build-context piconfig=config/pi ... (scripts/build does this).
# If the context is missing, this COPY fails (piconfig is not an image) or the check below does.
COPY --from=piconfig . /opt/piweb/pi/
RUN ls /opt/piweb/pi/*.json >/dev/null 2>&1 \
 || { echo "ERROR: build context 'piconfig' missing or has no *.json; use scripts/build or --build-context piconfig=config/pi" >&2; exit 1; }
COPY pi-merge.sh /usr/local/lib/piweb/pi-merge.sh
COPY skills-sync.sh /usr/local/lib/piweb/skills-sync.sh
COPY skills/ /opt/piweb/skills/
COPY start.sh /usr/local/bin/start.sh
RUN chmod 0755 /usr/local/bin/start.sh \
 && mkdir -p /data /workspace && chown node:node /data /workspace

# <propose>
# GitHub CLI (official apt repo) + helpers for proposing changes to the harness via PR.
USER root
RUN mkdir -p -m 755 /etc/apt/keyrings \
 && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o /etc/apt/keyrings/githubcli-archive-keyring.gpg \
 && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" > /etc/apt/sources.list.d/github-cli.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends gh openssl \
 && rm -rf /var/lib/apt/lists/*
COPY bin/ /usr/local/bin/
RUN chmod 0755 /usr/local/bin/piweb-gh-token /usr/local/bin/git-credential-piweb /usr/local/bin/piweb-propose \
 && git config --system credential.https://github.com.helper piweb
# </propose>

ENV HOME=/data/home \
    XDG_CONFIG_HOME=/data/config \
    PI_WEB_HOST=0.0.0.0 \
    PI_WEB_PORT=8504 \
    PI_WEB_DATA_DIR=/data/pi-web \
    PI_WEB_SESSIOND_SOCKET=/data/pi-web/sessiond.sock \
    PI_CODING_AGENT_DIR=/data/home/.pi/agent

# ~/.local/bin (`uv tool install`, `pip install --user`) goes last so it cannot shadow system tools;
# login shells reset PATH, hence the profile.d line above as well.
# /data and /workspace are separate mounts, so uv cannot hardlink from its cache.
ENV PATH="${PATH}:/data/home/.local/bin" \
    UV_LINK_MODE=copy

USER node
WORKDIR /workspace
EXPOSE 8504
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD curl -fsS http://127.0.0.1:8504/api/pi-web/runtime || exit 1
# -s: compose `init: true` makes docker-init PID 1, so tini registers as a child subreaper.
ENTRYPOINT ["/usr/bin/tini", "-s", "--"]
CMD ["/usr/local/bin/start.sh"]
