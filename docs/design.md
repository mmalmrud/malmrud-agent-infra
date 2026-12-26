# pi-web fleet: revised plan

## Context
Mikael's sketch runs a pi-web gateway plus one container per agent "session" on a single Proxmox VM.
The review found that the "total isolation" claim doesn't hold as written: agents share a network, tokens are optional,
everything runs as root, and agents can reach the whole LAN. It also found build issues: the bind address, node-pty on slim,
start.sh without supervision, and the danger of `down -v`. The repo `malmrud-agent-infra` is empty.

Decisions from the Q&A:
- **Threat model: mostly trusted, hygiene.** Hardening should be cheap defaults, not a fortress.
- **Unit: one long-lived container per project.** Many pi chats inside one container is fine.
- **Model auth:** one credential per model provider for the fleet, held by `llm-proxy`, never by an agent (v2, below; v1 used a key per container).
- **Files: the workspace bind mount is the source of truth**, not git. Some agents do non-code work (3D modelling, chat),
  so `/srv/agents/<name>/` holds everything. Git is optional per agent type.
- **Blast radius:** a compromised agent may damage only its own project files and the hosts it has been granted.
  Recovery is by backup or redeploy.
- **LAN: deny by default, with temporary per-project grants** (e.g. Home Assistant over SSH). Each agent gets its own SSH key at
  creation, and the agent can show its pubkey on request.
- **Docker in agents: not yet.** Leave room for a Sysbox runtime later; never mount docker.sock.

## Key design corrections to the sketch
1. **Per-agent network.** Each agent gets network `net-<name>`, which only that agent, the gateway and `llm-proxy` join. Agents can't reach each other.
   Give each agent a static IP on its network, so firewall rules can target it.
2. **pi-web has no auth of its own,** so agents publish no ports and the gateway sits behind the `gateway-auth` login (v2, below).
   No model credential goes on the gateway.
3. **Non-root `agent` user (uid 1000)** in the base image, matching the bind-mount owner. Also `init: true`,
   `no-new-privileges`, `pids_limit`, `mem_limit`, and `cpus`. Not `cap_drop ALL`, which would be overkill for hygiene and breaks some tools.
4. **Supervised start.sh.** Run sessiond and the server, use `wait -n` to exit if either dies, and add a HEALTHCHECK on `/` or the API.
5. **Bind explicitly to 0.0.0.0** through pi-web's host env var (name to be verified).
6. **Builds:** pin Node/pi/pi-web with ARG and date-tag the images. Add `build-essential`/`python3` in a builder stage, or drop them after
   installing node-pty. Check the npm flag.
7. **Generated compose.** Run `agents.yaml` (name, type, LAN grants) through `scripts/gen-compose` to produce `compose.yaml`. Don't use
   `container_name` copy-paste. Removing an agent is a script, never `down -v`.

## Blast-radius containment (compromised agent → only its own files and granted hosts)
- **Only its own data is mounted:** `/srv/agents/<name>/{workspace,config}`. No shared volumes, no docker.sock, and no host paths beyond that.
- **Agents can't call the gateway.** Connections go one way, gateway → agent. A DOCKER-USER rule drops new connections from agent IPs
  to the gateway's IP and allows only established and related traffic. Without this rule, an agent could reach the gateway, and the gateway drives every agent and has a shell.
- **The agent can't touch its backups.** Backups are pulled from the VM host, using restic or PBS to a target the agents have no route to.
  They are versioned, so a compromised agent that deletes its workspace loses nothing older than the last snapshot.
- **Scoped credentials only:** no model credential in the agent (see `llm-proxy`), and git deploy keys per repo rather than account-wide PATs.
- **Non-root plus `no-new-privileges`** as defaults. A container escape is still outside this threat model, and the VM remains the outer boundary.
- **Redeploy:** `remove-agent` + `new-agent` + restoring `/srv/agents/<name>` from backup gives a clean container with the project's data.

## Non-code agents
- Agent types can be any toolchain, for example `agent-3d` with Blender, CLI only, headless. The image hierarchy already allows this.
- Large binary files: put `/srv/agents` on a dedicated VM data disk, sized for 3D assets, and keep it in the backup set.
- Open item: whether 3D work needs a GPU or a GUI (VNC or noVNC in the container, or GPU passthrough to the VM). Decide this when the first 3D agent type is designed.

## Image agent

`agent-image` produces images from text and from images. The VM has no GPU able to run image models, so generation is remote (OpenAI, Gemini, fal, Replicate) or on a ComfyUI server the user runs. Its `img` CLI reaches every backend only through the credential proxy, so the agent holds no image API key either; result files offered as public download links are fetched directly, without a credential. Backends are provider table entries (fal needed the auth style `key`), ComfyUI as a keyless entry the user enables. Defaults live in `img.json`, layered like the pi config. The chat model stays the fleet default, which can view the results.

## Shared base instructions
- The base image ships a global instructions file for all agents (pi's global AGENTS.md, path to be verified): `images/base/AGENTS.md`.
  **Its contents are deferred.** Create a placeholder now. It will also hold the SSH-pubkey line below.
  Agent-type images may append their own type-specific instructions.

## SSH key + temporary LAN access
- On first boot, start.sh runs `ssh-keygen -t ed25519 -C "agent-<name>"` if `~/.ssh/id_ed25519` is missing (persisted in the config volume).
  It also copies the pubkey to `/workspace/.agent/ssh.pub`, so you can read it from the host bind mount too.
- A shared global prompt baked into the base image (pi's global AGENTS.md, path to be verified) says: "Your SSH public key is at
  ~/.ssh/id_ed25519.pub. Show it when the user asks for it or when you need access to a host."
- **NAT hole:** containers are masqueraded behind the VM's IP, so the receiving host sees the VM's address, not the agent's. So:
  - The per-agent restriction is enforced **on the VM**. `scripts/grant-lan <agent> <ip> <port>` adds a DOCKER-USER
    iptables ACCEPT for the agent's static IP to that ip:port, then prints the pubkey. `revoke-lan` removes it. The default rule
    drops RFC1918 from agent networks, except the gateway and DNS.
  - On the receiving host, add the key to authorized_keys with `from="<VM IP>"` and the agent-name comment. Revocation is
    removing that line plus `revoke-lan`. `remove-agent` lists outstanding grants as a reminder.
- Grants are recorded in `agents.yaml`, so they survive reboot. A systemd unit on the VM re-applies the iptables rules after Docker starts.

## Repo layout
- `images/base/` Dockerfile, start.sh, AGENTS.md (the global prompt)
- `images/agent-<type>/Dockerfile`
- `agents.yaml`, generated `compose.yaml`
- `scripts/` build, gen-compose, new-agent, remove-agent, grant-lan, revoke-lan, firewall-apply
- `secrets/` (gitignored), with `/srv/agents/<name>/workspace` on the VM as the bind root
- `docs/` (the revised design doc and runbook)

## Execution (agent-team workflow, per CLAUDE.md)
0. A research teammate (Sonnet, no reviewer) checks the pi-web and pi facts: the bind host env var, the auth token config, gateway registry
   persistence and auto-reconnect, the global AGENTS.md path, the node-pty install flag, and the version-mismatch rule.
   Its findings go into `.claude/team-brief.md`, the shared brief (ownership map, conventions, test commands).
1. In parallel:
   - `impl-images`/`rev-images` own `images/**`.
   - `impl-fleet`/`rev-fleet` own `agents.yaml`, `scripts/gen-compose`, `new-agent`, and `remove-agent`.
   - `impl-net`/`rev-net` own `scripts/grant-lan`, `revoke-lan`, `firewall-apply`, and the systemd unit.
2. The lead merges one pair at a time and updates `docs/`.

## Verification
- `docker compose config` passes, and the images build from clean with the pinned versions.
- From agent A, `curl` to agent B's 8504 fails, and `curl` to the gateway fails at the network level.
- From inside an agent, the backup target and other agents' `/srv/agents/*` paths can't be reached.
- Delete an agent's workspace, restore it from backup, and redeploy → the project's files are back.
- From an agent, the HA IP is unreachable. After `grant-lan`, `ssh` with the agent key works. After `revoke-lan`, it fails again.
- `/workspace/.agent/ssh.pub` exists, and asking the agent "what's your ssh key" returns it.
- Kill sessiond → the container restarts and the healthcheck reports unhealthy in the meantime.
- Reboot the VM → the containers come up, the firewall rules are re-applied, and the gateway shows all machines reachable.

## Model/provider config (single source)
- Pi's model and provider config lives in the repo at `config/pi/` (pi's own `settings.json` / `models.json` formats). It is the only place to edit fleet-wide model choices.
- The base image gets it through a named build context (`--build-context piconfig=config/pi`) and bakes it into `/opt/piweb/pi/`.
- Agent types override it by shipping `images/agent-<type>/pi/*.json`, baked into `/opt/piweb/pi.type/`.
- At every container start, start.sh deep-merges base, then type, then the existing runtime file in `$PI_CODING_AGENT_DIR` with jq. Keys defined in the repo always win, and other runtime state is kept. A rebuild plus a recreate rolls out a change.
- Secrets never go in these files. Model credentials stay in `secrets/llm-proxy.env`. The provider and model are chosen here (`defaultProvider`, `defaultModel`); the proxy routes are added by `gen-compose`.

## Agent-proposed changes (PR workflow)
Agents can propose changes to their own harness. They can never merge or deploy one.

**Identity: GitHub App `malmrud-agents`.**
- Installed on `mmalmrud/malmrud-agent-infra` only.
- Permissions: Contents RW, Pull requests RW, Metadata R. It has **no Workflows permission**, so it can't change `.github/workflows/**`, and no Administration permission.
- The App private key is in `secrets/github-app.pem`, mounted read-only into agents at `/run/secrets/github-app.pem`.
- `piweb-gh-token` mints a 1-hour installation token, and git and `gh` use it through a credential helper.

**Ruleset on `main`:**
- PR required, with 1 approval from the owner.
- The `pr-scope` status check is required. The owner can bypass it.
- No force push or deletion, and the App is not on the bypass list.

**Scope per agent `<name>` of type `<type>`.** Allowed paths:
- `images/agent-<type>/**`, the type's image and config, shared with every agent of that type;
- `agents/<name>/**`, the per-agent overlay.

Branches are `agent/<name>/<topic>`. The `pr-scope` workflow, which runs `scripts/check-pr-scope`, fails a PR that touches anything else or uses a different branch name. The owner can still merge one deliberately.

**Per-agent overlay `agents/<name>/`.** Everything in it is optional:
- `Dockerfile`, which must start with `FROM piweb/<type>:${PIWEB_TAG}`;
- `pi/*.json`, a config layer baked into `/opt/piweb/pi.agent/`;
- `AGENTS.md`, instructions appended after the type's.

If the overlay exists, `scripts/build` builds `piweb/overlay-<name>` (not `agent-<name>`, which would clash with type image names), and gen-compose uses that image for the agent. The config merge order becomes runtime ← base ← type ← agent.

**Deploy is manual and on the VM only.**
- `scripts/deploy` runs `git pull --ff-only`, then build, gen-compose, `docker compose up -d`, then firewall-apply.
- The VM pulls with a read-only deploy key.
- No CI deploys anything.

**What an agent knows.**
- `AGENT_NAME` and `AGENT_TYPE` are set in its env.
- The base AGENTS.md has a short section on the proposal workflow: clone into `/workspace/.infra`, branch, edit only the allowed paths, push, `gh pr create`.

**Residual risk.** Every agent holds the same App key. A compromised agent can push branches and open or close PRs on this repo, which is contained: nothing merges without the owner, and nothing deploys without the owner running deploy. Review must still read diffs, especially Dockerfile RUN lines.

## Operator README (queued)
- Root `README.md`, written for a human operator. It covers:
  - installing the infra from scratch: the Proxmox VM, Docker, host packages, the data disk, `systemd/piweb-firewall.service`, the GitHub App per `docs/github-setup.md`, the first build and deploy, and registering machines in the gateway;
  - full CRUD for agents: create (`new-agent`), read (`list-agents`, status, logs, ssh.pub), update (`update-agent` for type, mem and cpus, plus the overlay and config edit paths) and delete (`remove-agent`, with and without purge);
  - LAN grants, reviewing and merging agent PRs, deploy, upgrades, and backup and restore.
- New scripts it needs: `scripts/list-agents` and `scripts/update-agent`.
- Written after the net, overlay and propose pairs merge, so the commands it shows match the code.

## Credential proxy and gateway login (v2)
**Credential proxy (`llm-proxy`).** The real model credentials (API keys or tokens) never enter an agent container. The design is independent of the provider: any provider pi supports that authenticates with a static header can be used, with Anthropic as one of them.
- A proxy service holds the credentials, from the gitignored `secrets/llm-proxy.env`.
- It joins every agent network at `.3`. It publishes no port.
- One table, `config/llm-proxy/providers.conf`, lists per provider: pi's provider id, the upstream base URL, the auth header style, the credential variable and the allowed paths. A provider is served at `http://llm-proxy:<port>/<id>/`, only when its credential is set. Local model servers are served only if listed.
- It forwards only to the listed upstreams, over verified TLS, dropping every credential header the agent sent and adding the real one.
- `gen-compose` gives agents a `models.json` that points each configured provider at its route, and a non-secret placeholder of the right shape. The firewall allows each agent to reach `.3:<port>` and nothing else on the bridge.
- It logs per agent, keyed by source IP: method, path and status, never headers or bodies.
- If an agent is compromised, it can spend quota through the proxy while it runs, but it can't exfiltrate a credential.
- Credentials that pi must refresh or sign with (subscription sign-ins, cloud IAM) can't be proxied. They are unsupported unless the operator deliberately hands one to a single agent (`images/llm-proxy/README.md`).

**Gateway login (`gateway-auth`).** A reverse proxy in front of the gateway, so the gateway no longer publishes a port.
- The proxy publishes `${PIWEB_GATEWAY_BIND}`.
- It requires a login (bcrypt password, stored hashed in the gitignored `secrets/gateway-auth.env`) for all HTTP and WebSocket traffic.
- It serves TLS from its own internal CA, or plain HTTP behind Tailscale if configured.
- It preserves `Host` and `Origin` exactly, because pi-web's Origin guard needs them.
- pi-web's own hostname policy stays restricted.
