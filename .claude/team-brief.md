# Team brief: pi-web fleet (shared by all pairs)

Design (source of truth): docs/design.md
Read it in full before starting.

## Ownership map
| Pair | Owns | Must not touch |
|---|---|---|
| impl-images / rev-images | `images/**` | everything else |
| impl-fleet / rev-fleet | `agents.yaml`, `scripts/gen-compose`, `scripts/new-agent`, `scripts/remove-agent`, `scripts/build`, `.gitignore` | images/, net scripts |
| impl-net / rev-net | `scripts/grant-lan`, `scripts/revoke-lan`, `scripts/firewall-apply`, `systemd/**` | images/, fleet scripts |
| lead | `docs/**`, `.claude/team-brief.md`, merges | — |

## Conventions
- Each pair works on its own branch: `pair/<name>` (e.g. `pair/images`). The lead merges to `main`.
- Shell scripts: bash, `set -euo pipefail`, shellcheck-clean.
- Commit trailer: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
- Contract between the pairs: `agents.yaml`. Fleet writes it, and the net scripts read it (with `yq` v4). The schema is fixed by the lead:
  ```yaml
  gateway:
    # no ip key: the gateway is always .2 of each agent subnet
    bind: 127.0.0.1:8504     # host publish address
  agents:
    - name: proj-foo          # [a-z0-9-], unique; container = piweb-<name>, network = net-<name>
      type: agent-a           # image piweb/<type>:<tag>
      subnet: 172.30.1.0/24   # one /24 per agent, allocated sequentially from 172.30.1.0
      ip: 172.30.1.10         # agent's static IP; gateway is .2
      mem_limit: 4g
      cpus: 2
      lan_grants:             # managed by grant-lan / revoke-lan
        - {ip: 192.168.1.50, port: 22, note: "HA ssh"}
  ```
- Networks: one bridge network per agent, `net-<name>`, with the subnet above. The gateway joins every one of them at `.2`, plus its own `net-gateway` (172.30.0.0/24, gateway at 172.30.0.2, no agents on it) so that it always has a network for its published port. Agents get outbound internet through the bridge's NAT.
- Firewall chain: the net pair owns a custom iptables chain `PIWEB-FLEET`, jumped to from `DOCKER-USER`. Fleet scripts call `scripts/firewall-apply` after changing `agents.yaml`, and never edit iptables themselves.
- Data root on the VM: `/srv/agents/<name>/{workspace,config}`. Agent uid/gid is 1000.
- Secrets: `secrets/<name>.env` (gitignored). Never commit keys.

## Test commands
- `shellcheck scripts/*`
- `docker compose -f compose.yaml config`
- `docker build` for images (if docker is available locally)

## Verified pi-web / pi facts
Sources: repo https://github.com/jmfederico/pi-web (cloned at HEAD, 2026-12-26), docs https://pi-web.dev, npm registry, Pi repo https://github.com/earendil-works/pi (packages/coding-agent/docs).

1. **Bind host/port.** `PI_WEB_HOST` (default `127.0.0.1`) and `PI_WEB_PORT` (default `8504`; `PORT` also read): `src/server/index.ts:18`, `src/config.ts:784`, `src/server/configRoutes.ts:286-287`. Also settable as `host`/`port` in the PI WEB config.json. In a container you MUST set `PI_WEB_HOST=0.0.0.0` (the official Docker image does; `docker/Dockerfile`, `docker/compose.yml`). The sessiond is separate: by default it listens on a unix socket `$PI_WEB_SESSIOND_SOCKET` (default under `$PI_WEB_DATA_DIR`), or TCP via `PI_WEB_SESSIOND_HOST` (default 127.0.0.1) + `PI_WEB_SESSIOND_PORT` (`src/server/sessiond.ts:580-590`). Keep sessiond private; use the socket.
2. **Auth: CONTRADICTS the plan if it assumes the server can require a bearer token.** pi-web-server has NO inbound auth. grep of `src/server` finds no Authorization check. docs/config.md ("Browser request security") and https://pi-web.dev/install say Host/Origin checks "are not authentication" and the reverse proxy must authenticate HTTP and WebSocket. The bearer token is outbound only: the gateway stores an optional per-machine token and sends `Authorization: Bearer <token>` to the remote (`src/server/machines/machineClient.ts:155`, `machineStore.ts`). It is meant for a token-checking proxy in front of the target. Consequence: authentication for the gateway UI AND for agent containers must be network-level (isolated Docker network, no published ports on agents, firewall/VPN) or a front proxy (nginx basic auth / forward-auth). Related: `hostAccess` policy (`PI_WEB_HOST_ACCESS='{"mode":"restricted","hosts":[...]}'`, `docs/config.md`): unlisted Host gets 403; default is "no policy" with a warning. Origin guard: a missing Origin is allowed (that is how the gateway reaches machines). If agents are reached by Docker DNS name (e.g. `http://agent-foo:8504`) hostAccess is not needed on them (only IPs/localhost are allowed by default when a restricted policy is set, so use `mode: any` or list the service name if you restrict).
3. **Machines.** Gateway UI: Actions -> Add Machine, enter base URL (http/https, may include a path prefix), optional display name, optional bearer token (https://pi-web.dev/machines). Stored in `$PI_WEB_DATA_DIR/machines.json` (`src/server/machines/machineStore.ts:25`; token and optional extra headers stored in plain text in that file). Docker image uses `PI_WEB_DATA_DIR=/data/pi-web`, so `/data/pi-web/machines.json`. There is no persistent connection to restore: the gateway proxies per request (`/api/machines/{id}/...`) and health-checks via `/api/pi-web/status` and `/api/pi-web/runtime` (`machineService.ts:155,179`), so it recovers automatically when a target restarts, as long as the URL resolves. Registry can be pre-seeded by writing machines.json (check schema in `machineStore.ts` first, UNVERIFIED that a hand-written file is supported). Gateway's own "local" machine is always present, so the gateway needs its own sessiond too, unless you accept a no-local-session gateway (UNVERIFIED whether web starts cleanly without sessiond).
4. **Binaries.** npm package bin: `pi-web`, `pi-web-server`, `pi-web-sessiond` (npm registry; launchers `dist/bin/*.sh`). The official Docker image does NOT use systemd or the launchers: it runs plain node via `tini`: `node /usr/local/lib/node_modules/@jmfederico/pi-web/dist/server/sessiond.js` (container 1) and `.../dist/server/index.js` (container 2), both with the same `/data` mount and env (`docker/compose.yml`, `docker/Dockerfile`, `docker/internal/bin/pi-web-service`). Upstream splits web and sessiond into two containers sharing a unix socket on a shared volume; start sessiond first (web depends_on sessiond healthy). Both-in-one-container is possible (two processes, tini or a tiny supervisor/entrypoint script running sessiond then server), UNVERIFIED as supported but both are independent processes (docs/architecture.md "One machine, two processes"). Restarting sessiond kills running agent sessions and terminals; restarting only web does not.
5. **Install.** `npm install -g @jmfederico/pi-web --allow-scripts=node-pty` is correct and is exactly what upstream's Dockerfile runs (`npm install -g --omit=dev --no-audit --no-fund @earendil-works/pi-coding-agent "@jmfederico/pi-web@${VER}" --allow-scripts=node-pty`; also https://pi-web.dev/install and docs/faq.html:215). node-pty 1.1.0 install script is `node scripts/prebuild.js || node-gyp rebuild`; node-pty is an optionalDependency, so a failed build gives a missing-terminal feature, not an install failure. On node:22-bookworm-slim install `python3 make g++` (upstream installs `build-essential python3 python3-dev`) as a build stage or keep them; also `git`, `ca-certificates`, `curl` (healthcheck), `tini`, `openssh-client`, `ripgrep` recommended for agent use. Pi is a peer dependency (`*`) of pi-web, so install `@earendil-works/pi-coding-agent` in the same command.
6. **Pi paths and keys.** Agent dir default `~/.pi/agent`, override with `PI_CODING_AGENT_DIR` (or `--agent-dir`) (docs/environment-variables.md:81, docs/configuration.md:9). Global instructions: `<agent-dir>/AGENTS.md` (also accepts `AGENTS.override.md`, `AGENTS.MD`, `CLAUDE.md`) (docs/configuration.md:18), so `~/.pi/agent/AGENTS.md` by default. Credentials: `<agent-dir>/auth.json` (API keys + OAuth), plus `settings.json`, `models.json`, `sessions/`, `mcp-auth.json` (docs/configuration.md:17, providers.md:14-20). Env var: `ANTHROPIC_API_KEY` is honored (docs/providers.md:27-35). pi-web also reads `PI_CODING_AGENT_DIR` (`src/config.ts:98`). Pi docs: https://github.com/earendil-works/pi/tree/main/packages/coding-agent/docs. Note pi-web's own config is separate: `$PI_WEB_CONFIG` or `$XDG_CONFIG_HOME/pi-web/config.json` or `~/.config/pi-web/config.json`; project config `<project>/.pi-web/config.json`.
7. **Version compatibility.** Docs: "Upgrade the gateway and target together: mixed-version plugin operation is unsupported in either upgrade order" (https://pi-web.dev/machines). No hard protocol check found; core proxying is version-tolerant but plugins/features may 404. So build one image, tag it, and roll gateway + all agents from the same pin.
8. **Versions.** Node `>=22.19.0` for both packages (npm `engines`). Upstream pins `node:22.22.2-bookworm-slim` (docker/Dockerfile). Latest as of 2026-12-26: `@jmfederico/pi-web` 1.202612.6 (CalVer-ish; verify peer range `*`), `@earendil-works/pi-coding-agent` 1.12.0 (dist-tag `legacy-node20` = 0.74.2, ignore). Pi packages `pi-ai`, `pi-agent-core` are peers too (`*`); pi-coding-agent pins its own sibling deps at 1.12.0. Pin both explicitly with build ARGs.
9. **Healthcheck.** `GET /api/pi-web/runtime` on the web server (upstream compose: `curl -fsS http://127.0.0.1:8504/api/pi-web/runtime`), also `/api/pi-web/status` and `/api/pi-web/identity` (`src/server/app.ts:265-266`). Needs curl in the image. Sessiond: upstream uses `test -S /data/pi-web/sessiond.sock`. No auth needed, so healthchecks work without tokens.
10. **Root.** Not required. Upstream runs both services as `user: 1000:1000` (`docker/compose.yml`, `USER pi-web` in Dockerfile; HOME=/data/home, XDG_CONFIG_HOME=/data/config). Node base image's built-in `node` user is already uid 1000 and can be reused. Needed writable: `$HOME`, `PI_WEB_DATA_DIR`, `PI_CODING_AGENT_DIR`, workspace.

### Upstream reference env (docker/Dockerfile, docker/compose.yml)
`HOME=/data/home XDG_CONFIG_HOME=/data/config PI_WEB_HOST=0.0.0.0 PI_WEB_PORT=8504 PI_WEB_DATA_DIR=/data/pi-web PI_WEB_SESSIOND_SOCKET=/data/pi-web/sessiond.sock PI_CODING_AGENT_DIR=/data/pi-agent`. Upstream's Docker setup mounts the host Docker socket and host paths (do NOT copy that; we do not want it). Upstream binds published port to 127.0.0.1 on the host.

## Ownership for the PR-workflow phase (supersedes the table above for these pairs)
| Pair | Owns |
|---|---|
| impl-overlay / rev-overlay | `agents/**` (example overlay), `scripts/gen-compose`, `scripts/build`, `scripts/deploy`, `scripts/lib.sh`, `scripts/new-agent`, `images/base/start.sh`, `images/base/pi-merge.sh`, `tests/pi-merge-test.sh`, `images/README.md` |
| impl-propose / rev-propose | `.github/**`, `scripts/check-pr-scope`, `tests/check-pr-scope-test.sh`, `images/base/bin/**` (gh token and credential helpers), `images/base/AGENTS.md` (only a new "Proposing changes" section), `docs/github-setup.md` |
| net pair (unchanged) | `scripts/grant-lan|revoke-lan|firewall-apply`, `systemd/**` |
Shared file `images/base/Dockerfile`: each pair edits only its own marked block, `# <overlay>` ... `# </overlay>` and `# <propose>` ... `# </propose>`. Add the block if it doesn't exist yet, and don't edit outside it.

## Phase v1: base image, plus the coder and 3d agents (supersedes earlier ownership tables)
Task: `.claude/next-task.md`. Docker works for user mikael, with no sudo needed.
| Pair | Owns |
|---|---|
| research-v1 (solo) | writes only `docs/research-v1.md` |
| impl-base / rev-base | `images/base/**` (Dockerfile, start.sh, pi-merge.sh, bin/, AGENTS.md), `images/README.md`, `config/pi/**` |
| impl-coder / rev-coder | `images/agent-coder/**`, an `agents.yaml` entry `coder` added only through `scripts/new-agent` |
| impl-3d / rev-3d | `images/agent-3d/**`, an `agents.yaml` entry `cad` added only through `scripts/new-agent` |
| lead | `docs/**` (except research-v1.md), `scripts/**`, `.claude/**`, merges |
- **Docker builds are serialized machine-wide** (4 CPUs, 7 GB RAM). Always wrap them: `flock /tmp/piweb-docker.lock docker build ...` (or `flock /tmp/piweb-docker.lock scripts/build`).
- **Don't change scripts.** If one is broken, report it to the lead.
- **Live test: health checks only, no model calls.** Check that the image builds, the container starts and turns healthy, `/api/pi-web/runtime` answers from the gateway container, and the toolchain commands work inside the container.
- **Clean up containers, networks and images you create for tests** (prefix their names `test-`). Leave base and type images tagged.
- **Skills layering contract (v1).** Images ship skills as `<name>/SKILL.md` under `/opt/piweb/skills/` (base), `/opt/piweb/skills.type/` (type) and `/opt/piweb/skills.agent/` (overlay). On every start, start.sh syncs them into `$PI_CODING_AGENT_DIR/skills/` in the order base, then type, then agent, so later layers override same-name skills. Runtime-created skills that aren't in any layer are kept.
- **Base phase 2 adds** uv, python3-venv, fd, file, less, procps, zip/unzip and patch. agent-coder drops its duplicates in a follow-up.
- **Sub-agents.** pi-web has built-in sub-sessions (research-v1 §A). AGENTS.md stays mechanism-agnostic (user directive), and skills may be concrete.
- **Delegation mechanism (lead decision, v1):** use pi-web's built-in sub-sessions. Don't install community sub-agent plugins such as pi-subagents in v1: they are unaudited third-party code going into every agent, and they don't show their child sessions in the gateway UI. Revisit this if the built-in sub-sessions fall short in practice.
- **User directive on the writing style of instructions and skills (applies to every AGENTS*.md and SKILL.md).** Say **what** to do, not **how**. Models work differently, so keep it general and brief:
  - **Do write** goals, steps of a work loop, required checks and acceptance criteria, deliverables, constraints and pitfalls to avoid, and which tools and helpers exist, with one line each on what they're for.
  - **Don't write** step-by-step command recipes, code snippets, specific API call sequences, or prescriptions on how to reason.
  - For weaker models, clarity comes from explicit checklists and criteria, not from recipes.

## Phase v2: credential proxy and gateway login
Design: `docs/design.md`, section "Credential proxy and gateway login (v2)". Two pairs run in parallel.
| Pair | Owns |
|---|---|
| impl-llmproxy / rev-llmproxy | `images/llm-proxy/**`, `scripts/firewall-apply` (the proxy allow rule), `tests/llm-proxy-test.sh`, the `# <llm-proxy>` … `# </llm-proxy>` blocks in `scripts/gen-compose`, `scripts/new-agent` and `README.md` |
| impl-login / rev-login | `images/gateway-auth/**`, `scripts/set-gateway-password` (new), `tests/gateway-auth-test.sh`, the `# <login>` … `# </login>` blocks in `scripts/gen-compose` and `README.md` |
- **Shared files** (`scripts/gen-compose`, `README.md`): each pair edits only inside its own marked block. Add the block if it's missing (in README, use HTML comments `<!-- <login> -->`). The gateway service's `ports:` belongs to the login pair. The agent `environment:` entries for the proxy belong to the llm-proxy pair.
- **Never touch the live `piweb-*` containers** or run `docker compose up` on the real project: a live test is running. Use `test-` containers, networks and images only, and builds under `flock /tmp/piweb-docker.lock`.
- **Secrets:** never print or commit them. Tests use dummy values. A real upstream call through the proxy may use the token only by mounting the existing `secrets/coder.env` read-only into a `test-` proxy container. Never echo it.
