# syntax=docker/dockerfile:1
# Image agent: text to image and image to image through remote or LAN backends (no local GPU).
ARG PIWEB_TAG=latest
FROM piweb/base:${PIWEB_TAG}

USER root
# Pillow for the img CLI; DejaVu for contact-sheet labels.
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3-pil fonts-dejavu-core \
 && rm -rf /var/lib/apt/lists/*

COPY --chmod=0755 bin/ /usr/local/bin/
COPY workflows/ /usr/local/share/img/workflows/

# Defaults of the img CLI (backend, models, size): merged into $PI_CODING_AGENT_DIR/img.json on every
# start like the pi config, so agents/<name>/pi/img.json overrides them.
COPY pi/ /opt/piweb/pi.type/

# Skills (start.sh syncs them into $PI_CODING_AGENT_DIR/skills/) and type instructions.
COPY skills/ /opt/piweb/skills.type/
COPY AGENTS.type.md /opt/piweb/AGENTS.type.md
USER node
