# 3d image live tests

2026-12-26. Health checks only: no model calls, no API key. Host: Docker 29.10.2, host uid 1000.
Base: `piweb/base:2026-12` (image id `e7d9d512e17e`, with the skills sync).

## Build
    flock /tmp/piweb-docker.lock docker build -t piweb/agent-3d:2026-12 --build-arg PIWEB_TAG=2026-12 images/agent-3d
Succeeds. PyPI downloads stall now and then on this network; the Dockerfile retries and keeps a pip cache mount.

Size: 3.22 GB in `docker images` (748 MB compressed), against 1.06 GB (231 MB) for the base. The added layers are
about 1.65 GB uncompressed: 1.31 GB `/opt/cad`, 333 MB apt.

## Run
Flags, env and mounts as `scripts/gen-compose` sets them (no API key, no GitHub App files), with `docker run` and
temporary directories; `test-3d-gw` is a second container from the base on the same network.

    S=$(mktemp -d); mkdir -p $S/workspace $S/data $S/gw
    RUN="--init --user 1000:1000 --security-opt no-new-privileges:true --pids-limit 512 --memory 4g --cpus 2
      -e PI_WEB_HOST=0.0.0.0 -e PI_WEB_PORT=8504 -e PI_WEB_DATA_DIR=/data/pi-web -e HOME=/data/home
      -e XDG_CONFIG_HOME=/data/config -e PI_CODING_AGENT_DIR=/data/home/.pi/agent"
    docker network create test-3d-net
    docker run -d --name test-3d $RUN --network test-3d-net -e AGENT_NAME=test-3d -e AGENT_TYPE=agent-3d \
      -v $S/workspace:/workspace -v $S/data:/data piweb/agent-3d:2026-12
    docker run -d --name test-3d-gw $RUN --network test-3d-net -v $S/gw:/data piweb/base:2026-12

## Smoke test (inside `test-3d`, uid 1000)
    cp -r /opt/cad-examples/snap-lid-box /workspace/ && cd /workspace/snap-lid-box
    cad-export snap_box.py
    cad-render out/snap_box-box.stl renders/box.png
    cad-render out/snap_box-box.step renders/box-section.png --section x
    cad-render out/snap_box-lid.3mf renders/lid.png
    cad-check out/snap_box-box.stl --expect 70x45x25
    cad-check out/snap_box-lid.3mf --expect 70x45x9

The renders from this run are in `TESTING/`.

## Results
| Check | Result |
|---|---|
| Health | `healthy` |
| From `test-3d-gw`: `curl http://test-3d:8504/api/pi-web/runtime` | HTTP 200 |
| Export | box 70 x 45 x 25 mm, lid 70 x 45 x 9 mm; STEP, STL, 3MF each; lid/box overlap guard passes |
| `cad-check` | both PASS; thinnest wall 2.0 mm (box), 1.4 mm (lid); overhang 0 mm2 |
| Renders | STL, STEP (with section) and 3MF inputs all render |
| `$PI_CODING_AGENT_DIR/AGENTS.md` | base sections followed by `3D agent` |
| `$PI_CODING_AGENT_DIR/skills/` | the 8 type skills plus the base `delegate` skill |
| Versions | build123d 0.14.0, f3d 4.0.1, trimesh 5.2.6, embreex 4.4.0.post1, OpenSCAD 2021.01 |
| `xvfb-run openscad -o x.png` | writes a PNG |

Also checked on a probe build with the same packages: `cad-new` output builds and passes; `cad-check` exits 1 on
an open mesh and on a part larger than the bed, and warns on a 0.6 mm fin and a flat overhang; `.scad` input works in
export, check and render; bad input (missing file, wrong type, no `result`, failing script, invalid name) gives a
readable error.

## Cleanup
    docker rm -f test-3d test-3d-gw; docker network rm test-3d-net; rm -rf $S
