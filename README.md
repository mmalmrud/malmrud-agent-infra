# malmrud-agent-infra

Infrastructure for a fleet of [pi-web](https://github.com/jmfederico/pi-web) coding/working agents on one VM. Each agent is a long-lived Docker container with its own network, data directory, API key and SSH key. A gateway container is the single UI that talks to all of them.

Everything is driven from `agents.yaml`; `compose.yaml` is generated from it. Design rationale: [docs/design.md](docs/design.md).

> **Verification status.** The scripts and generated compose are tested (`docker compose config`, unit tests, a rootless netns test of the firewall rules). **Not yet verified on real hardware:** the image build (`scripts/build`), the bridge firewall path (agent-to-gateway blocking on the same bridge, needs `br_netfilter`), and the GitHub App flow (token minting, PRs, the ruleset). Treat the first install as the verification run; sections below mark the steps where this matters with **[unverified]**.

## Architecture

```
            you (browser)
                 |  SSH tunnel / Tailscale
        127.0.0.1:8504 (only published port)
                 |
   +-------------v--------------+        Proxmox VM (Debian)
   |  piweb-gateway             |        /srv/agents  (data disk)
   |  (UI, holds machine list,  |          _gateway/data
   |   no model keys)           |          <name>/workspace   -> /workspace
   +--+----------+----------+---+          <name>/data        -> /data
      | .2       | .2       | .2
 net-proj-a   net-proj-b   net-...        one /24 per agent (172.30.N.0/24)
      |          |                        gateway = .2, agent = .10
 +----v---+  +---v----+
 | agent  |  | agent  |   no route to each other, no inbound to the gateway,
 | proj-a |  | proj-b |   no LAN except explicit grants; internet via NAT
 +--------+  +--------+
```

- pi-web has **no inbound authentication**. Isolation is by network only: agents publish no ports, the gateway is bound to `127.0.0.1`, and the `PIWEB-FLEET` iptables chain blocks agent-to-gateway, agent-to-agent and agent-to-LAN traffic.
- Agents are non-root (uid 1000), `no-new-privileges`, memory/cpu/pid limited. No `docker.sock` anywhere.
- Agents can propose changes to their own harness by pull request (GitHub App). They cannot merge or deploy.

## Prerequisites

- A Proxmox host with a VM for this (below), and a GitHub account/repo for the infra repo (`mmalmrud/malmrud-agent-infra`).
- An Anthropic API key per agent (or another provider key, see `config/pi/README.md`).
- Optional: Tailscale on the VM; a backup target the agents cannot reach (restic or PBS).

## Install from scratch

### 1. VM

- Debian 12 (bookworm) or newer, 4+ vCPU, 8 GB RAM minimum (plus the sum of agent `mem_limit`s you actually expect to use at once), 20-30 GB system disk.
- A **separate data disk** for `/srv/agents`, sized for your workloads (3D assets and large repos need much more than code). Format and mount it:

```sh
sudo mkfs.ext4 -L agents /dev/sdb          # check the device name first (lsblk)
echo 'LABEL=agents /srv/agents ext4 defaults,nofail 0 2' | sudo tee -a /etc/fstab
sudo mkdir -p /srv/agents && sudo mount /srv/agents
```

### 2. Docker and host packages

Docker CE with the compose and buildx plugins (see [docs.docker.com/engine/install/debian](https://docs.docker.com/engine/install/debian/)):

```sh
sudo apt-get update && sudo apt-get install -y ca-certificates curl gnupg git jq conntrack iptables
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
echo "deb [signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

`yq` must be **mikefarah's v4** (the Debian `yq` package is a different tool):

```sh
sudo curl -fsSL https://github.com/mikefarah/yq/releases/latest/download/yq_linux_amd64 -o /usr/local/bin/yq
sudo chmod +x /usr/local/bin/yq && yq --version    # must say v4
```

`conntrack` is used by `revoke-lan` to kill open connections; `jq` by the image and `list-agents --json`. The scripts that change firewall rules or chown data directories need root, so run fleet commands as root or with `sudo` (the examples below use `sudo` where it matters).

### 3. Clone with a read-only deploy key

The repo lives at `/opt/malmrud-agent-infra` (the systemd unit assumes this path). Create the key on the VM and register it as a **read-only** deploy key, as in [docs/github-setup.md](docs/github-setup.md) section 6:

```sh
ssh-keygen -t ed25519 -N '' -C piweb-vm-deploy -f ~/.ssh/piweb_deploy
gh repo deploy-key add ~/.ssh/piweb_deploy.pub --repo mmalmrud/malmrud-agent-infra --title piweb-vm   # or paste in GitHub settings
sudo mkdir -p /opt/malmrud-agent-infra && sudo chown "$USER" /opt/malmrud-agent-infra
GIT_SSH_COMMAND='ssh -i ~/.ssh/piweb_deploy -o IdentitiesOnly=yes' \
  git clone git@github.com:mmalmrud/malmrud-agent-infra.git /opt/malmrud-agent-infra
cd /opt/malmrud-agent-infra
git config core.sshCommand 'ssh -i ~/.ssh/piweb_deploy -o IdentitiesOnly=yes'   # so later pulls use it
```

If you run fleet scripts as root, put the key and this config under root's account instead.

### 4. Firewall unit

```sh
sudo cp systemd/piweb-firewall.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now piweb-firewall
```

It re-applies the `PIWEB-FLEET` chain after Docker starts and whenever Docker restarts. Edit `ExecStart` and `Environment=AGENTS_YAML=` in the unit if the repo is not in `/opt/malmrud-agent-infra`. There is a short window at boot (seconds) in which agents are unfiltered; this is accepted for the threat model.

### 5. GitHub App (for agent PRs)

Follow [docs/github-setup.md](docs/github-setup.md): create the App `malmrud-agents`, install it on this repo only, save `secrets/github-app.pem` and `secrets/github-app.env`, add the ruleset on `main` with the `pr-scope` check. This is optional for a first boot (agents run without it; they just can't open PRs) but do it before relying on the PR workflow. **[unverified on real hardware]**

### 6. First build and deploy

```sh
cd /opt/malmrud-agent-infra
sudo scripts/build            # piweb/base, every images/agent-*, agents/<name>/ overlays; tag = $PIWEB_TAG (default YYYY-MM)
sudo scripts/gen-compose      # writes compose.yaml (also pins PIWEB_TAG in .env)
sudo mkdir -p /srv/agents/_gateway/data && sudo chown -R 1000:1000 /srv/agents/_gateway
sudo scripts/firewall-apply   # needs the docker daemon running
sudo docker compose up -d
sudo docker compose ps        # all services should become healthy
```

`scripts/build` and the images have not been run on real hardware yet; expect to fix a build issue or two on the first run. **[unverified]** Afterwards, the update path is always `sudo scripts/deploy` (see below). `.env` and `secrets/` are gitignored, so `deploy`'s clean-tree check is not tripped by them.

Verify the firewall on the VM (the netns test cannot cover the same-bridge path):

```sh
sudo docker exec piweb-example curl -sS -m 3 http://172.30.1.2:8504/ || echo "blocked, good"   # agent -> gateway must fail
sudo iptables -S PIWEB-FLEET | head
```

and see "Security model" below for the rest of the checklist. **[bridge firewall path unverified]**

### 7. Reach the gateway

The gateway publishes only on `gateway.bind` in `agents.yaml` (default `127.0.0.1:8504`), and there is **no login**. To use a host-specific address without committing it, set `PIWEB_GATEWAY_BIND=<ip>:<port>` in the gitignored `.env`. The generated compose file prefers it over `gateway.bind`. Options:

- LAN (trusted network only): `PIWEB_GATEWAY_BIND=<host LAN IP>:8504` in `.env`, then `docker compose up -d gateway`. Anyone on that network gets a shell on every agent, so use this only where you trust every device, and give the host a fixed address (DHCP reservation).

- SSH tunnel from your workstation: `ssh -L 8504:127.0.0.1:8504 you@<vm>` then open <http://localhost:8504>; or
- Tailscale on the VM: set `gateway.bind` to the VM's tailscale IP and port (for example `100.x.y.z:8504`), run `scripts/gen-compose`, `docker compose up -d gateway`. Restrict access with Tailscale ACLs, since anyone who can reach that port has a shell on every agent.

<!-- <login> -->
#### Gateway login

The gateway itself publishes no port. `gateway-auth` (Caddy, `images/gateway-auth/`) publishes `gateway.bind` (or `PIWEB_GATEWAY_BIND`) instead and asks for a username and password on every request, WebSocket upgrades included. This replaces the "no login" statement above, and `up -d gateway` in the steps above becomes `up -d gateway gateway-auth`.

Set it up, on a fresh install and when upgrading an existing one (until the password is set, `gateway-auth` refuses to start and the UI is unreachable):

```sh
sudo scripts/set-gateway-password      # needs a terminal; writes secrets/gateway-auth.env (mode 600, bcrypt hash only)
sudo scripts/gen-compose
sudo docker compose up -d              # builds the gateway-auth image on first use
```

Then open `https://<ip>:<port>` (**https**, on the port from the bind address; with an SSH tunnel, `https://localhost:8504`).

**What it protects.** Anyone who can reach the published port needs the password before anything reaches pi-web. It does not protect against someone on the VM or with the docker socket, does not separate users (one shared login, which gives a shell on every agent), does not rate-limit guesses (use a long, random password), and does not add auth between the gateway and the agents. pi-web's hostname and Origin checks stay on: to open the gateway by DNS name, list it in `gateway.hostnames` (it also goes into the certificate). If the bind address is `0.0.0.0`, set `PIWEB_GATEWAY_NAMES=<ip or name>,...` in `.env` so the certificate covers the address you type.

**Certificate.** Caddy issues it from its own private CA, so browsers warn until you either accept the warning or trust the CA. The CA is kept in the `gateway-auth-data` volume (delete that volume and every device must trust the new one). Copy its certificate to your device:

```sh
sudo docker cp piweb-gateway-auth:/data/caddy/pki/authorities/local/root.crt piweb-ca.crt
```

- Linux: `sudo trust anchor piweb-ca.crt` (Arch, Fedora), or copy it to `/usr/local/share/ca-certificates/` and run `sudo update-ca-certificates` (Debian). Chrome and Firefox may also need it imported in their own certificate settings.
- macOS: open it in Keychain Access and set it to "Always Trust". Windows: install it into "Trusted Root Certification Authorities".
- iPhone/iPad: send the file to the device, install the profile, then enable it under Settings, General, About, Certificate Trust Settings.
- Android: Settings, Security, "Install a certificate", "CA certificate".

A device that trusts the CA would accept a certificate for any site signed with its key, and that key lives on the VM. Accepting the browser warning instead avoids this, after you have compared the certificate fingerprint. **[unverified on devices]** In particular, some Safari/iOS versions do not send the password on WebSocket connections; if the page loads but sessions never update on an iPhone, that is the likely cause.

**Behind Tailscale or another TLS terminator.** Set `PIWEB_GATEWAY_TLS=off` in `.env` to serve plain HTTP (still with the login). Only do this when the published address is loopback or a tailnet address, since the password otherwise crosses the network in clear text. The terminator must pass `Host` and `Origin` through unchanged, and the public name must be in `gateway.hostnames`.

**Change the password:** run `sudo scripts/set-gateway-password` again, then `sudo docker compose up -d gateway-auth`. **Remove it:** delete `secrets/gateway-auth.env` and run `sudo docker compose up -d gateway-auth`; the proxy then refuses to start, so the UI is closed rather than open. Browsers remember the password until they are closed.
<!-- </login> -->

#### Hostnames

The gateway and the agents each run with a restricted hostname policy (`PI_WEB_HOST_ACCESS`, set by `gen-compose`), which protects against DNS rebinding: a request whose `Host` header names an unlisted hostname gets `403`. `localhost` and literal IP addresses are always allowed, so opening the gateway by IP address always works.

To open it by DNS name (for example `pi.lan`, or a Tailscale MagicDNS name), list the name in `agents.yaml`:

```yaml
gateway:
  bind: 100.x.y.z:8504
  hostnames: [pi.lan, vm.tailnet-name.ts.net]   # optional, default []
```

Give bare hostnames, without `http://`, port or path. A leading dot (`.example.com`) allows the domain and all its subdomains. Then run `scripts/gen-compose` and `docker compose up -d gateway`. This setting does not change `gateway.bind`, and it is not a login. Each agent accepts only its own service name, `piweb-<name>`, which is how the gateway reaches it.

### 8. Register machines in the gateway

**[unverified]** The UI wording, the store path and the auto-reconnect come from upstream pi-web's docs and source (see https://pi-web.dev/machines), not from a run of this fleet.

In the gateway UI: Actions, Add Machine. For each agent enter `http://piweb-<name>:8504` and a display name; leave the token empty. The registry is stored in `/srv/agents/_gateway/data/pi-web/machines.json` and survives restarts; the gateway reconnects on its own when an agent restarts.

## Managing agents

Throughout: `<name>` is `[a-z0-9-]`, 1-40 chars; `<type>` is the name of a directory in `images/` (`agent-example`, ...).

### Create

```sh
sudo scripts/build                                   # if the type image is not built yet
sudo scripts/new-agent proj-foo agent-example --mem 4g --cpus 2
$EDITOR secrets/proj-foo.env                         # set ANTHROPIC_API_KEY=...
sudo docker compose up -d piweb-proj-foo             # pick up the key
```

`new-agent` allocates the next free `172.30.N.0/24` (agent at `.10`, gateway at `.2`), creates `secrets/<name>.env` (mode 600, key empty), the data dirs under `/srv/agents/<name>/`, adds it to `agents.yaml`, regenerates `compose.yaml`, starts the agent, joins the gateway to the new network and applies the firewall. `--no-up` only edits files. Then register `http://piweb-proj-foo:8504` in the gateway UI (Actions, Add Machine). Commit `agents.yaml` and `compose.yaml` if you track them on a branch (PR it; the VM only deploys `main`).

### Read

```sh
scripts/list-agents                    # name, type, image, ip, mem, cpus, LAN grants, container status
scripts/list-agents --json
sudo docker compose ps                 # health per service
sudo docker compose logs -f piweb-proj-foo
cat /srv/agents/proj-foo/workspace/.agent/ssh.pub     # the agent's SSH public key
```

`list-agents` works without docker (status shows `unknown`). The image column shows `overlay-<name>` when `agents/<name>/` exists.

### Update

| What | How |
|---|---|
| Type, memory, cpus | `sudo scripts/update-agent proj-foo --type agent-other --mem 6g --cpus 3` (add `--no-up` to only edit files). It edits `agents.yaml`, regenerates compose and recreates only that service. Data, subnet and IP never change. If the type's image is not built, run `scripts/build` first. |
| Per-agent overlay | Edit `agents/<name>/` (`pi/*.json`, `AGENTS.md`, optional `Dockerfile` starting `FROM piweb/<type>:${PIWEB_TAG}`), then `scripts/build && scripts/gen-compose && docker compose up -d piweb-<name>`. Agents propose these themselves by PR. See `images/README.md`. |
| Fleet-wide model/provider config | Edit `config/pi/` (see `config/pi/README.md`), then `scripts/build` and recreate the agents (a plain restart does not pick up a new image). |
| Type image (toolchain, type instructions) | Edit `images/agent-<type>/`, rebuild, recreate all agents of that type. |
| API key | Edit `secrets/<name>.env`, `docker compose up -d piweb-<name>`. |

### Delete

```sh
sudo scripts/remove-agent proj-foo                  # removes container, network, compose entry; KEEPS /srv/agents/proj-foo and secrets/proj-foo.env
sudo scripts/remove-agent proj-foo --purge-data     # also deletes both, after you retype the name
```

`remove-agent` never runs `docker compose down -v`. It prints any outstanding LAN grants as a reminder. Then clean up by hand:

1. In the gateway UI, remove the machine `http://piweb-proj-foo:8504`.
2. For each LAN grant it listed: remove the `agent-proj-foo` key line from `authorized_keys` on that host (the firewall rules disappear with the agent; the key does not).
3. Revoke or rotate the agent's API key at the provider if it should not be reusable.
4. Delete `agents/proj-foo/` (and any open agent PRs) if it exists.

To recreate from backup: `new-agent` with the same name, restore `/srv/agents/proj-foo` (keep uid/gid 1000), `docker compose up -d piweb-proj-foo`.

<!-- <llm-proxy> -->
## Model credential (llm-proxy)

The real Anthropic credential lives only in the `llm-proxy` service. Agent containers get a fixed,
non-secret placeholder and talk to `http://llm-proxy:8080`, which swaps in the real credential and
forwards to `api.anthropic.com` (only `/v1/`, TLS verified). The proxy is `.3` on every agent network,
publishes no port, and the firewall lets each agent reach it on TCP 8080 only. Details:
`images/llm-proxy/README.md`. This replaces the per-agent API keys mentioned elsewhere in this file.

**Set it up (once).** `new-agent` creates `secrets/llm-proxy.env` (mode 600); otherwise create it yourself.
Set exactly one, without quotes: `ANTHROPIC_OAUTH_TOKEN=...` (from `claude setup-token`) or
`ANTHROPIC_API_KEY=...`. Then `scripts/gen-compose && docker compose up -d`.
To rotate, edit the file and `docker compose up -d llm-proxy`. Run `gen-compose` again if you switch
between token and key.

**Migrate an existing install.**
1. `( umask 077; grep -h '^ANTHROPIC_OAUTH_TOKEN=' secrets/coder.env > secrets/llm-proxy.env )`
   (use your agent's file, and `ANTHROPIC_API_KEY` if that is what you have).
2. Remove the credential lines from every `secrets/<agent>.env` (keep the files).
3. `scripts/build && scripts/gen-compose && docker compose up -d && sudo scripts/firewall-apply`
   (or `sudo scripts/deploy` after step 2).
4. If anyone ran `/login` inside an agent, delete the `anthropic` entry in its `auth.json`: a stored
   credential overrides the placeholder, and it is a real secret inside the container.
5. The old credential has been readable by agents. Revoke it and put a fresh one in the proxy.

**Check.** `docker compose logs llm-proxy` shows one line per request (source IP, method, path, status).
`docker compose exec piweb-<name> pi -p "Reply with PONG"` should answer. A 502 means the proxy cannot
resolve or reach `api.anthropic.com`; after a host DNS change, `docker compose restart llm-proxy`.

**Residual risk.**
- A compromised agent can spend your quota through the proxy while it runs. It cannot read the credential.
- It can call any `/v1/` endpoint the credential allows. All agents share one credential, so with an API key
  that includes account-wide resources such as uploaded files and message batches.
- The gateway containers and the VM host can reach the proxy too; anyone with Docker access on the VM can
  read the credential (`docker inspect`).
<!-- </llm-proxy> -->

## LAN access grants

Agents cannot reach RFC1918 / link-local addresses by default. Grant one host and port at a time:

```sh
sudo scripts/grant-lan proj-foo 192.168.1.50 22 "HA ssh"
```

It records the grant in `agents.yaml`, re-applies the firewall and prints the line to add on the receiving host, which looks like:

```
from="<VM IP>" ssh-ed25519 AAAA... agent-proj-foo
```

Append it to `~/.ssh/authorized_keys` of the target user there. Because containers are NATed, the target sees the **VM's** address, so `from=` is the VM IP and the per-agent restriction is enforced on the VM, not the target.

Revoke:

```sh
sudo scripts/revoke-lan proj-foo 192.168.1.50 22     # port optional: omit to revoke every port on that IP
```

then remove the `agent-proj-foo` line on the target host. `revoke-lan` also kills open connections with `conntrack` (install it, see step 2). Grants survive reboots (the systemd unit re-applies them).

## Agent-proposed changes

Agents with the GitHub App can open PRs against this repo from branches `agent/<name>/<topic>`, limited to `images/agent-<type>/**` and `agents/<name>/**`. The `pr-scope` check enforces that, the ruleset requires your approval, and nothing deploys without you.

1. Open the PR and **read the whole diff**, especially Dockerfile `RUN` lines and anything touching networking or secrets. `pr-scope` only checks paths.
2. Approve and merge on GitHub.
3. On the VM: `sudo scripts/deploy` (below). Use `scripts/deploy --dry-run` first to see the incoming commits.

## Deploy

```sh
cd /opt/malmrud-agent-infra
sudo scripts/deploy --dry-run    # shows what would be pulled and run
sudo scripts/deploy              # git pull --ff-only, scripts/build, scripts/gen-compose, docker compose up -d, scripts/firewall-apply
```

It refuses to run on a dirty tree. Containers whose image or config changed are recreated; the others are left alone. Run it by hand only; nothing deploys automatically.

## Upgrades

pi-web needs the gateway and every agent on the **same version**; mixed versions are unsupported. Build once, roll everything.

1. Bump the pins in `images/base/Dockerfile`: `NODE_VERSION` (>= 22.19), `PI_VERSION` (`@earendil-works/pi-coding-agent`), `PIWEB_VERSION` (`@jmfederico/pi-web`). Commit via PR.
2. `sudo scripts/deploy` (rebuilds everything with a new `PIWEB_TAG`; the tag is the month by default, set `PIWEB_TAG=...` to force a fresh one within the same month).
3. `docker compose up -d` recreates the gateway and agents on the new image together. Restarting an agent's sessiond ends its running sessions, so do it when idle.
4. Check `docker compose ps` for healthy services and open each machine in the gateway.

Roll back by deploying the previous commit (or `PIWEB_TAG=<old tag> docker compose up -d`) since old images stay on disk until pruned.

## Backup and restore

What to back up:

- `/srv/agents/` (all workspaces, pi-web state, SSH keys, pi sessions and `auth.json`), including `_gateway/data` (the machine list);
- `/opt/malmrud-agent-infra/secrets/` (API keys, GitHub App key; **not in git**);
- the repo itself is in GitHub.

Pull backups **from the VM host** to a target the agents cannot reach (restic or PBS snapshotting the data disk, versioned), never from inside an agent. Example:

```sh
restic -r <repo> backup /srv/agents /opt/malmrud-agent-infra/secrets
```

Restore: reinstall the VM per above, restore `/srv/agents` and `secrets/`, check ownership (`chown -R 1000:1000 /srv/agents`), then `scripts/build`, `scripts/gen-compose`, `scripts/firewall-apply`, `docker compose up -d`. To restore one agent: stop it (`docker compose stop piweb-<name>`), restore `/srv/agents/<name>`, start it.

## Security model in brief

- **No inbound auth in pi-web.** Anyone who can reach an agent or the gateway port can run commands. So the gateway publishes only on localhost/Tailscale and agents publish nothing.
- **Host allowlist.** Gateway and agents accept only `localhost`, IP addresses and their listed hostnames (see "Hostnames"), and pi-web rejects cross-origin writes. Neither is authentication: a non-browser client can send any header.
- **Network isolation.** One bridge network per agent; only that agent and the gateway are on it. Rules in `PIWEB-FLEET` (called from `DOCKER-USER`, generated by `scripts/firewall-apply` from `agents.yaml`): allow established, allow upstream DNS, allow granted `ip:port`, drop new connections to the gateway, drop RFC1918/CGNAT/link-local, allow the rest (internet). A second chain drops agent connections to the VM itself. This needs `br_netfilter` (loaded by `firewall-apply`); do not set `enable_icc=false`.
- **Blast radius.** A compromised agent can damage its own workspace, the hosts it was granted, and open PRs on this repo (which you review). It cannot merge, deploy, or reach other agents' data. Secrets are per container; the GitHub App key is shared by all agents.
- **Verify on the VM** after install and after any firewall change:
  - from an agent, `curl` to the gateway (`172.30.N.2:8504`) fails, to another agent fails, to a LAN IP fails, to the internet works;
  - after `grant-lan`, `ssh` to the granted host works; after `revoke-lan`, it fails;
  - `tests/net/netns-test.sh` covers the routed ruleset rootlessly (`unshare` needed), but not the same-bridge path above.

## Troubleshooting

- **No DNS or internet from an agent.** `firewall-apply` allows DNS only to the VM's non-loopback resolvers from `/etc/resolv.conf` (else `8.8.8.8,8.8.4.4,1.1.1.1`). If your VM resolves via a local stub or a different server, set it: `sudo PIWEB_DNS=192.168.1.1 scripts/firewall-apply` (and put the same `Environment=PIWEB_DNS=...` in the systemd unit).
- **`firewall-apply` says it cannot enable `bridge-nf-call-iptables`.** `sudo modprobe br_netfilter && sudo sysctl -w net.bridge.bridge-nf-call-iptables=1`. Without it, agent-to-gateway traffic on the same bridge bypasses the rules.
- **`DOCKER-USER chain missing`.** Docker is not running; start it, then re-run.
- **Agents unfiltered after a Docker restart.** `sudo systemctl restart piweb-firewall` (it should happen automatically; check `systemctl status piweb-firewall`).
- **Container `unhealthy`.** The healthcheck is `curl -fsS http://127.0.0.1:8504/api/pi-web/runtime` inside the container. Check `docker compose logs piweb-<name>`; `start.sh` exits the container if sessiond or the web server dies, and compose restarts it. Persistent failures usually mean a bad JSON in `config/pi/` or an overlay (the container refuses to start on purpose) or wrong ownership of `/srv/agents/<name>` (must be uid 1000).
- **Gateway cannot reach an agent.** Is the machine URL `http://piweb-<name>:8504`, is the agent healthy, did `docker compose up -d gateway` run after the agent was added (the gateway must join the new network)?
- **`403 Host not allowed`.** You opened the gateway by a name that is not in `gateway.hostnames` (see "Hostnames"): add it, run `scripts/gen-compose`, then `docker compose up -d gateway`. From an agent's machine entry, the URL must be `http://piweb-<name>:8504` (or its IP), not another alias.
- **The UI says the hostname policy is read-only, or a change in Settings has no effect.** That is expected: `PI_WEB_HOST_ACCESS` overrides saved settings. Change `agents.yaml` instead.
- **`yq` errors.** You have the wrong `yq`; install mikefarah v4.
- **Agent can't push PRs.** `secrets/github-app.pem`/`.env` missing at the time compose was generated: add them, then `scripts/gen-compose` and recreate.

## Repo layout

| Path | Purpose |
|---|---|
| `agents.yaml` | Fleet definition (source of truth): gateway bind, agents, LAN grants |
| `compose.yaml` | Generated from `agents.yaml` by `scripts/gen-compose`; do not edit |
| `images/base/` | Base image (node, pi, pi-web), `start.sh`, `pi-merge.sh`, global `AGENTS.md`, `bin/` helpers |
| `images/agent-<type>/` | Per-type images (toolchain, `AGENTS.type.md`, optional `pi/*.json`) |
| `images/README.md` | Image build, ARGs, overlay details |
| `agents/<name>/` | Optional per-agent overlay (`pi/`, `AGENTS.md`, `Dockerfile`) |
| `config/pi/` | Fleet-wide pi model/provider config, baked into the base image |
| `scripts/` | `build`, `deploy`, `gen-compose`, `new-agent`, `list-agents`, `update-agent`, `remove-agent`, `grant-lan`, `revoke-lan`, `firewall-apply`, `check-pr-scope`, `lib.sh` |
| `systemd/piweb-firewall.service` | Re-applies the firewall at boot and after Docker restarts |
| `tests/` | `agent-crud-test.sh`, `pi-merge-test.sh`, `check-pr-scope-test.sh`, `net/netns-test.sh` |
| `docs/design.md` | Design and decisions |
| `docs/github-setup.md` | GitHub App, ruleset and deploy key runbook |
| `secrets/` | Gitignored: `<name>.env`, `github-app.pem`, `github-app.env` |
| `/srv/agents/` (VM) | Data root: `<name>/{workspace,data}`, `_gateway/data` |
