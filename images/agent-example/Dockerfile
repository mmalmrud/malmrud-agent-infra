# syntax=docker/dockerfile:1
# Example agent type. Copy this directory to images/agent-<type>/ and edit.
ARG PIWEB_TAG=latest
FROM piweb/base:${PIWEB_TAG}

USER root
# Toolchain template (uncomment / adapt):
# RUN apt-get update \
#  && apt-get install -y --no-install-recommends build-essential golang-go \
#  && rm -rf /var/lib/apt/lists/*
USER node

# Type-specific instructions: start.sh appends this to the global AGENTS.md on every start.
COPY AGENTS.type.md /opt/piweb/AGENTS.type.md

# Optional pi config override, deep-merged over the fleet default (config/pi) at start.
# Only the keys you set are overridden. No secrets here.
COPY pi/ /opt/piweb/pi.type/
