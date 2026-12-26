# Coder image live tests

2026-12-26. Health checks only: no model calls, no API key. Host: Docker 29.10.2, host uid 1000.
Base: `piweb/base:2026-12` (image id `ff2779a504b8`).

## Build
```
flock /tmp/piweb-docker.lock docker build -t piweb/agent-coder:2026-12 --build-arg PIWEB_TAG=2026-12 images/agent-coder
```
Succeeds (same arguments as `scripts/build`).

## Run
Flags, env and mounts as `scripts/gen-compose` sets them for an agent (no API key, no GitHub App files),
started with `docker run` and temporary directories; `test-coder-gw` is a second container from the base.
```
S=$(mktemp -d); mkdir -p $S/workspace $S/data $S/gw
RUN="--init --user 1000:1000 --security-opt no-new-privileges:true --pids-limit 512 --memory 4g --cpus 2
  -e PI_WEB_HOST=0.0.0.0 -e PI_WEB_PORT=8504 -e PI_WEB_DATA_DIR=/data/pi-web -e HOME=/data/home
  -e XDG_CONFIG_HOME=/data/config -e PI_CODING_AGENT_DIR=/data/home/.pi/agent"
docker network create test-coder-net
docker run -d --name test-coder $RUN --network test-coder-net -e AGENT_NAME=test-coder -e AGENT_TYPE=agent-coder \
  -e INFRA_REPO=mmalmrud/malmrud-agent-infra -v $S/workspace:/workspace -v $S/data:/data piweb/agent-coder:2026-12
docker run -d --name test-coder-gw $RUN --network test-coder-net -v $S/gw:/data piweb/base:2026-12
```

## Results
| Check | Result |
|---|---|
| Health | `healthy` |
| `$PI_CODING_AGENT_DIR/AGENTS.md` | base headings (`Shared agent instructions`, `Proposing changes`) followed by `Coder agent` |
| From `test-coder-gw`: `curl http://test-coder:8504/api/pi-web/runtime` | HTTP 200; web and sessiond available, pi-web 1.202612.6 |
| Versions | uv 0.14.0, gcc/g++ 12.2.0, make 4.3, pkg-config 1.8.1, pnpm 10.34.10, npm 10.9.7, node 22.22.2, git 2.39.5, pi 1.12.0, sqlite 3.40.1, shellcheck 0.9.0, fd 8.6.0, tree 2.1.0, rg 13.0.0 |
| `python3 -m venv` + pip | works (pip 23.0.1) |
| `uv venv`, `uv pip install six`, import | works |
| `uv tool install pycowsay` | installed to `/data/home/.local/bin`, found on `PATH` |
| Compile against `Python.h` | works |
| `pnpm init`, `pnpm add is-number`, require | works |
| `~/.local/bin` in a login shell | on `PATH` |
| Git identity | `test-coder (piweb agent)` / `test-coder@users.noreply.github.com`, set by the base; `git commit` works |

## All images and the suite
Built in this order under the same lock: base, agent-coder, agent-3d, all tagged `2026-12`.

| Image | On disk | Compressed |
|---|---|---|
| `piweb/base` | 1.06 GB | 231 MB |
| `piweb/agent-coder` | 1.55 GB | 350 MB |
| `piweb/agent-3d` | 3.22 GB | 748 MB |

| Check | Result |
|---|---|
| `test-coder`, `test-3d` | `healthy`; `runtime` answers 200 from a second container, web and sessiond available |
| `AGENTS.md`, `skills/` | base sections then the type section; coder has `delegate`, 3d has `delegate` and its 8 skills |
| 3d example as uid 1000 | export, render and check pass; renders identical to `agent-3d/TESTING/` |
| Overlay with only `skills/` | generated Dockerfile builds; the skill is in `/opt/piweb/skills.agent/` |
| `tests/*.sh` | all pass |
| `tests/net/netns-test.sh` | 10 passed, 0 failed |
| `shellcheck` on `scripts/`, `images/base/`, `tests/` | clean |

Docker's resolver on a user-defined network takes the host's DNS servers when a container joins. A container
started while the host's `/etc/resolv.conf` was stale could not resolve names until it was recreated.

## Cleanup
`docker rm -f test-coder test-coder-gw; docker network rm test-coder-net; rm -rf $S`, and the same for `test-3d`.
