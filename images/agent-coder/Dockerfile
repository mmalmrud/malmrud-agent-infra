# syntax=docker/dockerfile:1
# Coder agent: general-purpose software engineering on top of the shared base.
ARG PIWEB_TAG=latest
ARG PNPM_VERSION=10.34.10

FROM piweb/base:${PIWEB_TAG}
ARG PNPM_VERSION

USER root
# Only what the base lacks:
# - build-essential (gcc, g++, make), pkg-config, python3-dev: native extensions
#   for Python and Node packages, and C/C++ projects.
# - python3-pip: pip outside a venv (`pip install --user`).
# - sqlite3, shellcheck, tree: everyday inspection and linting.
# - python3-regex: the `regex` module for text tasks, importable by the system python
#   (venvs need --system-site-packages or their own install). jq is already in the base.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential pkg-config python3-dev python3-pip \
      sqlite3 shellcheck tree python3-regex \
 && rm -rf /var/lib/apt/lists/*

# Installed with npm rather than corepack: corepack would download pnpm on first use,
# into the data volume. pnpm still follows a project's "packageManager" field itself.
RUN npm install -g --no-audit --no-fund "pnpm@${PNPM_VERSION}" \
 && npm cache clean --force
USER node

# Type-specific instructions: start.sh appends this to the global AGENTS.md on every start.
COPY AGENTS.type.md /opt/piweb/AGENTS.type.md
