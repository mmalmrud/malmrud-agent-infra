# syntax=docker/dockerfile:1
# Coder agent: general-purpose software engineering on top of the shared base.
ARG PIWEB_TAG=latest
ARG UV_VERSION=0.14.0
ARG PNPM_VERSION=10.34.10

# Official static uv binaries (no pip bootstrap, pinned version).
FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv

FROM piweb/base:${PIWEB_TAG}
ARG PNPM_VERSION

USER root
# The base already has git, gh, curl, jq, ripgrep, python3, openssh-client and Node/npm.
# - build-essential (gcc, g++, make, patch), pkg-config, python3-dev: native extensions
#   for Python and Node packages, and C/C++ projects.
# - python3-venv, python3-pip: `python3 -m venv` and pip (absent from the base python3).
# - sqlite3, shellcheck, fd-find (installed as `fd`), tree: everyday inspection and linting.
# - less, procps, file, unzip: git pager, ps/pkill for dev servers, file types, archives.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential pkg-config python3-dev python3-venv python3-pip \
      sqlite3 shellcheck fd-find tree less procps file unzip \
 && rm -rf /var/lib/apt/lists/* \
 && ln -s /usr/bin/fdfind /usr/local/bin/fd \
 && echo 'PATH="$PATH:$HOME/.local/bin"' > /etc/profile.d/piweb-local-bin.sh

COPY --from=uv /uv /uvx /usr/local/bin/

# Installed with npm rather than corepack: corepack would download pnpm on first use,
# into the data volume. pnpm still follows a project's "packageManager" field itself.
RUN npm install -g --no-audit --no-fund "pnpm@${PNPM_VERSION}" \
 && npm cache clean --force

# /data and /workspace are separate mounts, so uv cannot hardlink from its cache.
# ~/.local/bin (`uv tool install`, `pip install --user`) goes last so it cannot shadow system tools.
# Login shells reset PATH, hence the profile.d line above as well.
ENV UV_LINK_MODE=copy \
    PATH="${PATH}:/data/home/.local/bin"
USER node

# Type-specific instructions: start.sh appends this to the global AGENTS.md on every start.
COPY AGENTS.type.md /opt/piweb/AGENTS.type.md
