# Base image live tests

Health checks only: no model calls, no API key. Host: Docker 29.10.2, host uid 1000.

## Build
```
flock /tmp/piweb-docker.lock docker build -t piweb/base:2026-12 --build-arg PIWEB_TAG=2026-12 \
  --build-context piconfig=config/pi images/base
```
Succeeds (same arguments as `scripts/build`; image is about 970 MB on disk).

## Single agent
```
S=$(mktemp -d); mkdir -p $S/workspace $S/data
RUN="--init --user 1000:1000 --security-opt no-new-privileges:true --pids-limit 512 --memory 2g --cpus 2
  -e PI_WEB_HOST=0.0.0.0 -e PI_WEB_PORT=8504 -e PI_WEB_DATA_DIR=/data/pi-web -e HOME=/data/home
  -e XDG_CONFIG_HOME=/data/config -e PI_CODING_AGENT_DIR=/data/home/.pi/agent"
docker run -d --name test-base $RUN -e AGENT_NAME=test -e AGENT_TYPE=base \
  -v $S/workspace:/workspace -v $S/data:/data piweb/base:2026-12
```
| Check | Command | Result |
|---|---|---|
| Healthy | `docker inspect -f '{{.State.Health.Status}}' test-base` | `healthy` (also after `docker restart`) |
| API | `docker exec test-base curl -fsS http://127.0.0.1:8504/api/pi-web/runtime` | JSON, pi-web 1.202612.6, pi 1.12.0, web and sessiond available |
| Public key | `ssh-keygen -lf /workspace/.agent/ssh.pub` | ED25519, comment `agent-test` |
| Private key not in workspace | `grep -rl "PRIVATE KEY" $S/workspace` | no match; key is `/data/home/.ssh/id_ed25519`, mode 600 |
| AGENTS.md | `cat $PI_CODING_AGENT_DIR/AGENTS.md` | copied from the image |
| settings merge | set `theme` and `defaultModel` at runtime, then restart | `theme` kept, `defaultModel` reset to the repo value, pi-web's `packages` kept |
| Tools | `pi --version`, `gh --version`, `git`, `python3`, `rg`, `jq`, `ssh` | 1.12.0, gh 2.108.0, all present; uid 1000 |
| Terminal support | spawn `bash` through pi-web's `node-pty` | works |
| sessiond death | `kill -9` the `sessiond.js` process | container exits with code 1 |
| Stop | `docker stop test-base` | about 6 s, exit code 0 |

`tests/pi-merge-test.sh` (type and agent layers) passes, and `shellcheck` on `start.sh`,
`pi-merge.sh` and `bin/*` is clean.

## Gateway to agent
```
docker network create test-net
docker run -d --name test-base $RUN --network test-net -e AGENT_NAME=test ... piweb/base:2026-12
docker run -d --name test-gw $RUN --network test-net -v $S/gw:/data piweb/base:2026-12
```
From `test-gw`:
- `curl http://test-base:8504/api/pi-web/runtime` returns 200.
- `POST /api/machines {"name":"t","baseUrl":"http://test-base:8504"}` registers the agent, and
  `GET /api/machines/<id>/health` reports `ok: true, status: online`.

## Phase 2: common tools, skills, start-up defaults
Image about 1.06 GB on disk. All phase 1 checks were re-run and pass. A throwaway `test-skills` image
(`FROM piweb/base` plus `COPY type/ /opt/piweb/skills.type/` and `COPY agent/ /opt/piweb/skills.agent/`)
tested the layering, with a user skill `mine` created in the data volume beforehand.

| Check | Result |
|---|---|
| Skill layers | type overrides base `delegate`, agent overrides type `dummy`, `mine` untouched |
| Skill removed from a layer (recreate on plain base, same data) | `dummy` removed, `delegate` back to base, `mine` kept |
| pi loads the base skill | pi's `loadSkills` on `/opt/piweb/skills` finds `delegate`, no diagnostics |
| Git identity | `test (piweb agent)` / `test@users.noreply.github.com`; a changed `user.name` survives recreate |
| Project | `GET /api/projects` lists `/workspace`; its `/workspaces` endpoint returns `/workspace` |
| Gateway | no git identity, no `projects.json`; agent registers and reports `online` |
| Tools | `fd`, `uv` 0.14.0 (incl. `uv venv`), `python3 -m venv`, `file`, `less`, `ps`, `unzip`, `zip`, `patch` |
| PATH | `~/.local/bin` last, in both plain and login shells |

Not tested (no model calls): sub-sessions actually being spawned, and an agent following the workflow.
No manual project registration step is needed: `start.sh` writes `projects.json` on an agent's first boot.

## Fixed while testing
- With `init: true`, tini is not PID 1 and warned that it could not reap zombies. The entrypoint is now `tini -s`.

## Cleanup
`docker rm -f test-base test-gw; docker network rm test-net; docker rmi test-skills; rm -rf $S`
