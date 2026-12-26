# syntax=docker/dockerfile:1
# 3d agent: code-CAD for 3D printing (build123d + OpenSCAD) on top of the shared base.
ARG PIWEB_TAG=latest
FROM piweb/base:${PIWEB_TAG}

USER root
# - python3-venv: the CAD venv (the base python3 cannot create one).
# - libgl1 libx11-6 libexpat1: runtime libraries of the OCP (OpenCascade) wheel.
# - libosmesa6: offscreen rendering for f3d.
# - openscad xvfb xauth: OpenSCAD 2021.01 needs an X server to write PNGs.
# - fonts-dejavu-core: text() in OpenSCAD and labels on renders.
# - less procps file unzip: everyday inspection, pager and archives.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      python3-venv libgl1 libx11-6 libexpat1 libosmesa6 openscad xvfb xauth fonts-dejavu-core \
      less procps file unzip \
 && rm -rf /var/lib/apt/lists/*

# build123d 0.15 needs Python >= 3.12 (bookworm has 3.11). CadQuery is left out on purpose:
# its OCP build conflicts with build123d's. requirements.txt pins the direct dependencies,
# constraints.txt everything else.
COPY requirements.txt constraints.txt /opt/piweb/cad/
# Downloads from PyPI time out now and then: the cache mount keeps finished files between attempts
# and builds. --cache-dir is needed: the base sets HOME=/data/home, where root's cache is disabled.
RUN --mount=type=cache,target=/root/.cache/pip \
    python3 -m venv /opt/cad \
 && for try in 1 2 3 4 5 6 7 8; do \
      /opt/cad/bin/pip install --cache-dir=/root/.cache/pip --default-timeout=60 --retries 10 \
        -r /opt/piweb/cad/requirements.txt -c /opt/piweb/cad/constraints.txt && break; \
      [ "$try" = 8 ] && exit 1; echo "pip attempt $try failed, retrying" >&2; sleep 10; \
    done \
 && echo 'PATH="/opt/cad/bin:$PATH"' > /etc/profile.d/piweb-cad.sh

# Helper commands, their shared library, the project template and the example parts.
COPY --chmod=0755 bin/ /usr/local/bin/
COPY lib/ /usr/local/lib/cad3d/
COPY examples/ /opt/cad-examples/

# Skills (start.sh syncs them into $PI_CODING_AGENT_DIR/skills/) and type instructions
# (appended to the global AGENTS.md on every start).
COPY skills/ /opt/piweb/skills.type/
COPY AGENTS.type.md /opt/piweb/AGENTS.type.md

# Login shells reset PATH, hence the profile.d line above as well.
ENV PATH="/opt/cad/bin:${PATH}" \
    MPLBACKEND=Agg
USER node
