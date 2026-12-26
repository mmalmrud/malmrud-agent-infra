# malmrud-agent-infra

Infrastructure for a fleet of [pi-web](https://github.com/jmfederico/pi-web) coding/working agents on one VM. Each agent is a long-lived Docker container with its own network, data directory and SSH key. One gateway UI talks to all of them, behind a login, and one proxy holds the model provider credentials.

Everything is driven from `agents.yaml`; `compose.yaml` is generated from it. Design rationale: [docs/design.md](docs/design.md).

> **Verification status.** The scripts, generated compose, firewall rules (rootless netns test), credential proxy and login proxy have tests. The image build, gateway registration and agent runs were checked on a real host before v2 ([docs/live-test-v1.md](docs/live-test-v1.md)). **Not yet verified on real hardware:** the bridge firewall path (agent-to-gateway blocking on the same bridge, needs `br_netfilter`), the GitHub App flow, and the v2 login on devices. Those spots are marked **[unverified]**.

## Architecture

```
            you (browser)
                 |  https + password
      gateway.bind (default 127.0.0.1:8504, the only published port)
                 |
   +-------------v--------------+        Proxmox VM (Debian)
   |  piweb-gateway-auth        |        /srv/agents  (data disk)
   |  (Caddy: TLS, login)       |          _gateway/data
   +-------------+--------------+          <name>/workspace   -> /workspace
                 |                         <name>/data        -> /data
   +-------------v--------------+
   |  piweb-gateway (UI)        |
   +------+--------------+------+
          | .2           | .2
      net-coder       net-cad              one /24 per agent (172.30.N.0/24)
          | .10          | .10
     +----v----+    +----v----+            no route between agents,
     |  coder  |    |   cad   |            no LAN except explicit grants,
     +----+----+    +----+----+            internet via NAT
          | .3           | .3
   +------v--------------v------+
   |  piweb-llm-proxy           |  ----->  model provider APIs
   |  (holds the credentials)   |
   +----------------------------+
```

- **Login.** pi-web has no authentication of its own. `gateway-auth` asks for a username and password before anything reaches it. The gateway and the agents publish no ports.
- **Credentials.** The real model provider credentials live only in `llm-proxy`. Agents get placeholders.
- **Isolation.** The `PIWEB-FLEET` iptables chain blocks agent-to-gateway, agent-to-agent and agent-to-LAN traffic.
- Agents are non-root (uid 1000), `no-new-privileges`, memory/cpu/pid limited. No `docker.sock` anywhere.
- Agents can propose changes to their own harness by pull request (GitHub App). They cannot merge or deploy.

## Prerequisites

- A Proxmox host with a VM for this (below), and a GitHub account/repo for the infra repo (`mmalmrud/malmrud-agent-infra`).
- A credential for at least one model provider that pi supports (an API key, or a Claude subscription token from `claude setup-token`), or a local model server. See "Model providers and credentials".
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

`conntrack` is used by `revoke-lan` to kill open connections; `jq` by the image and `list-agents --json`. The scripts that change firewall rules or chown data directories need root, so run fleet commands as root or with `sudo`.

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

Follow [docs/github-setup.md](docs/github-setup.md): create the App `malmrud-agents`, install it on this repo only, save `secrets/github-app.pem` and `secrets/github-app.env`, add the ruleset on `main` with the `pr-scope` check. This is optional for a first boot (agents run without it; they just can't open PRs) but do it before relying on the PR workflow. **[unverified]**

### 6. Secrets and data directories

The repo already defines the agents `coder` and `cad`. Create their env files (they must exist, and never hold a model credential), the data directories and the credential file. For other agents in `agents.yaml`, adjust the names.

```sh
cd /opt/malmrud-agent-infra
sudo install -d -m 700 secrets
sudo install -m 600 /dev/null secrets/coder.env
sudo install -m 600 /dev/null secrets/cad.env
sudo install -m 600 /dev/null secrets/llm-proxy.env
sudo mkdir -p /srv/agents/_gateway/data /srv/agents/{coder,cad}/{workspace,data}
sudo chown -R 1000:1000 /srv/agents
sudoedit secrets/llm-proxy.env
```

In `secrets/llm-proxy.env` put one line per model provider you use, without quotes. The variable names are those in [config/llm-proxy/providers.conf](config/llm-proxy/providers.conf) (pi's own names), for example:

```
OPENAI_API_KEY=<key>
OPENROUTER_API_KEY=<key>
# Anthropic: one of ANTHROPIC_API_KEY, or ANTHROPIC_OAUTH_TOKEN (from "claude setup-token")
```

The fleet starts on the provider in `config/pi/settings.json` (`defaultProvider`, `defaultModel`; shipped: Anthropic). Change it if you use another provider.

Then set the UI login. It prompts, so **run it in your own terminal** (a real TTY), not through an agent or tool:

```sh
sudo scripts/set-gateway-password   # password: at least 10 characters
```

It writes a bcrypt hash to `secrets/gateway-auth.env`. Use a long, random password.

### 7. Build and start

```sh
sudo scripts/build            # piweb/base, every images/agent-*, agents/<name>/ overlays; tag = $PIWEB_TAG (default YYYY-MM)
sudo scripts/gen-compose      # writes compose.yaml (also pins PIWEB_TAG in .env)
sudo scripts/firewall-apply   # needs the docker daemon running
sudo docker compose up -d     # also builds llm-proxy and gateway-auth
sudo docker compose ps        # all services should become healthy
```

Run `gen-compose` after filling in `llm-proxy.env`: it sets up the agents for the providers found there. Later updates go through `sudo scripts/deploy` (below). `.env` and `secrets/` are gitignored.

Verify the firewall on the VM (the netns test cannot cover the same-bridge path):

```sh
sudo docker exec piweb-coder curl -sS -m 3 http://172.30.2.2:8504/ || echo "blocked, good"   # agent -> gateway must fail
sudo iptables -S PIWEB-FLEET | head
```

See "Security model" for the rest of the checklist. **[bridge firewall path unverified]**

### 8. Open the UI

Open `https://<address>:8504` (**https**) and log in. The address comes from `gateway.bind` in `agents.yaml` (default `127.0.0.1:8504`). To use a host-specific address without committing it, set `PIWEB_GATEWAY_BIND=<ip>:<port>` in the gitignored `.env`, then `sudo docker compose up -d gateway-auth`.

- **SSH tunnel** (default bind): `ssh -L 8504:127.0.0.1:8504 <user>@<vm>`, then <https://localhost:8504>.
- **LAN**: `PIWEB_GATEWAY_BIND=<host LAN IP>:8504`. Anyone with the password gets a shell on every agent. Give the host a fixed address (DHCP reservation).
- **Tailscale**: `PIWEB_GATEWAY_BIND=<tailnet IP>:8504`. Restrict access with Tailscale ACLs too.
- **All interfaces** (`0.0.0.0`): also set `PIWEB_GATEWAY_NAMES=<ip or name>,...` in `.env` so the certificate covers the address you type.

**Certificate.** Caddy issues it from its own private CA, so browsers warn until you accept the warning (compare the fingerprint first) or trust the CA. The CA is kept in the `gateway-auth-data` volume; if you delete that volume, every device must trust the new one. To get the CA certificate:

```sh
sudo docker cp piweb-gateway-auth:/data/caddy/pki/authorities/local/root.crt piweb-ca.crt
```

- Linux: `sudo trust anchor piweb-ca.crt` (Arch, Fedora), or copy it to `/usr/local/share/ca-certificates/` and run `sudo update-ca-certificates` (Debian). Chrome and Firefox may also need it imported in their own settings.
- macOS: open it in Keychain Access and set it to "Always Trust". Windows: install it into "Trusted Root Certification Authorities".
- iPhone/iPad: install the profile, then enable it under Settings, General, About, Certificate Trust Settings.
- Android: Settings, Security, "Install a certificate", "CA certificate".

A device that trusts the CA would accept a certificate for any site signed with its key, and that key lives on the VM. Accepting the warning avoids this. **[unverified on devices]**

**Behind Tailscale or another TLS terminator.** Set `PIWEB_GATEWAY_TLS=off` in `.env` for plain HTTP (the login stays). Only do this when the published address is loopback or a tailnet address, or the password crosses the network in clear text. The terminator must pass `Host` and `Origin` through unchanged, and the public name must be in `gateway.hostnames`.

**Change the password:** `sudo scripts/set-gateway-password`, then `sudo docker compose up -d gateway-auth`. Deleting `secrets/gateway-auth.env` and recreating the service closes the UI (the proxy refuses to start without it). Browsers remember the password until they are closed.

#### Hostnames

The gateway and agents accept only listed `Host` names (`PI_WEB_HOST_ACCESS`, set by `gen-compose`), which protects against DNS rebinding; an unlisted name gets `403`. `localhost` and IP addresses always work. To open the gateway by DNS name (for example `pi.lan` or a MagicDNS name), list it in `agents.yaml`:

```yaml
gateway:
  bind: 127.0.0.1:8504
  hostnames: [pi.lan, vm.tailnet-name.ts.net]   # optional, default []
```

Give bare hostnames, without `http://`, port or path. A leading dot (`.example.com`) allows the domain and all its subdomains. The names also go into the certificate. Then `sudo scripts/gen-compose && sudo docker compose up -d gateway gateway-auth`. Each agent accepts only its own service name, `piweb-<name>`.

### 9. Register machines in the gateway

In the gateway UI: Actions, Add Machine. For each agent enter `http://piweb-<name>:8504` and a display name; leave the token empty. The registry is stored in `/srv/agents/_gateway/data/pi-web/machines.json` and survives restarts; the gateway reconnects on its own when an agent restarts. (The UI wording comes from [upstream docs](https://pi-web.dev/machines); the live test registered machines through the API.)

## Model providers and credentials

Agents talk to `http://llm-proxy:8080/<provider>/` with fixed, non-secret placeholders. The proxy swaps in the real credential and forwards to that provider over verified TLS. It is `.3` on every agent network, publishes no port, and the firewall allows each agent only TCP 8080 to it. Any provider pi supports with a static API key or token works; local model servers can be listed too. Details, how to add a provider, and what cannot be proxied: [images/llm-proxy/README.md](images/llm-proxy/README.md).

- `secrets/llm-proxy.env` holds the credential of each provider you use. A provider without one is rejected.
- **Rotate:** edit the file, then `sudo docker compose up -d --force-recreate llm-proxy`.
- **Add, remove or switch a provider** (or switch between Anthropic token and key): `sudo scripts/gen-compose && sudo docker compose up -d`.
- **Choose the model:** `config/pi/settings.json`, or per type or agent ([config/pi/README.md](config/pi/README.md)).
- **Check:** `sudo docker compose exec piweb-coder pi -p "Reply with PONG"` should answer, and `sudo docker compose logs llm-proxy` shows one line per request (source IP, method, path, status).
- Never run `/login` inside an agent: a stored credential overrides the placeholder and puts a real secret in the container. Subscription sign-ins cannot be proxied.

## Managing agents

`<name>` is `[a-z0-9-]`, 1-40 chars; `<type>` is the name of a directory in `images/` (`agent-coder`, `agent-3d`, ...).

### Create

```sh
sudo scripts/build                                   # if the type image is not built yet
sudo scripts/new-agent proj-foo agent-example --mem 4g --cpus 2
```

`new-agent` allocates the next free `172.30.N.0/24` (gateway `.2`, proxy `.3`, agent `.10`), creates `secrets/<name>.env` (for extra env, never a model credential), creates `secrets/llm-proxy.env` if missing, creates the data dirs, adds the agent to `agents.yaml`, regenerates `compose.yaml`, starts the agent, joins the gateway and proxy to the new network and applies the firewall. `--no-up` only edits files. Then register `http://piweb-proj-foo:8504` in the UI. Commit `agents.yaml` and `compose.yaml` if you track them on a branch (PR it; the VM only deploys `main`).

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
| Type, memory, cpus | `sudo scripts/update-agent proj-foo --type agent-coder --mem 6g --cpus 3` (add `--no-up` to only edit files). It edits `agents.yaml`, regenerates compose and recreates only that service. Data, subnet and IP never change. If the type's image is not built, run `scripts/build` first. |
| Per-agent overlay | Edit `agents/<name>/` (`pi/*.json`, `AGENTS.md`, `skills/`, optional `Dockerfile` starting `FROM piweb/<type>:${PIWEB_TAG}`), then `sudo scripts/build && sudo scripts/gen-compose && sudo docker compose up -d piweb-<name>`. Agents propose these themselves by PR. See [images/README.md](images/README.md). |
| Fleet-wide model config | Edit `config/pi/` (see [config/pi/README.md](config/pi/README.md)), then `scripts/build`, `scripts/gen-compose` and recreate the agents (a plain restart does not pick up a new image). |
| Type image (toolchain, type instructions) | Edit `images/agent-<type>/`, rebuild, recreate all agents of that type. |
| Extra agent env | Edit `secrets/<name>.env`, `sudo docker compose up -d piweb-<name>`. |

### Delete

```sh
sudo scripts/remove-agent proj-foo                  # removes container and compose entry; KEEPS /srv/agents/proj-foo and secrets/proj-foo.env
sudo scripts/remove-agent proj-foo --purge-data     # also deletes both, after you retype the name
```

`remove-agent` never runs `docker compose down -v`. It removes the agent's network too: it recreates the gateway (open UI connections are dropped) and `llm-proxy` (requests in flight are cut off) without it.

It also prints any outstanding LAN grants. Clean up by hand:

1. In the gateway UI, remove the machine `http://piweb-proj-foo:8504`.
2. For each LAN grant it listed: remove the `agent-proj-foo` key line from `authorized_keys` on that host (the firewall rules disappear with the agent; the key does not).
3. Delete `agents/proj-foo/` (and any open agent PRs) if it exists.

To recreate from backup: `new-agent` with the same name, restore `/srv/agents/proj-foo` (keep uid/gid 1000), `sudo docker compose up -d piweb-proj-foo`.

### Agent type: image generation (`agent-image`)

Text to image and image to image (edit, variations, masked inpainting) with the `img` tool. The VM needs no GPU: the images come from the backends you enable, each through the credential proxy, and the chat model stays the fleet default. Cloud backends charge per image, and get the prompts and input images.

```sh
sudo scripts/build
sudo scripts/new-agent art agent-image
```

| Backend | What you provide | Can do |
|---|---|---|
| `openai` | `OPENAI_API_KEY` | generate, edit, mask |
| `google` (Gemini) | `GEMINI_API_KEY` | generate, edit |
| `fal` | `FAL_KEY` | generate, edit, mask, seed |
| `replicate` | `REPLICATE_API_TOKEN` | generate, edit, mask, seed |
| `comfyui` | your own ComfyUI server on the LAN, started with `--listen`, with a checkpoint installed | generate, edit, mask, seed, negative prompt |

Put the keys in `secrets/llm-proxy.env`; for ComfyUI, uncomment its line in `config/llm-proxy/providers.conf` and set the address. Then `sudo scripts/gen-compose && sudo docker compose up -d`. Every agent in the fleet can use an enabled backend, and ComfyUI needs no LAN grant. `sudo docker compose exec piweb-art img backends` shows the result.

The default backend (`auto`: the first configured one that can do the job), size and models are in `images/agent-image/pi/img.json`; override them per agent in `agents/<name>/pi/img.json`, or with `IMG_BACKEND`, `IMG_MODEL` and `IMG_SIZE` in `secrets/<name>.env`. **[backends tested against stubs only, not the live APIs]**

## LAN access grants

Agents cannot reach RFC1918 / link-local addresses by default. Grant one host and port at a time:

```sh
sudo scripts/grant-lan proj-foo <LAN target IP> 22 "HA ssh"
```

It records the grant in `agents.yaml`, re-applies the firewall and prints the line to add on the receiving host, which looks like:

```
from="<VM IP>" ssh-ed25519 AAAA... agent-proj-foo
```

Append it to `~/.ssh/authorized_keys` of the target user there. Containers are NATed, so the target sees the **VM's** address: the per-agent restriction is enforced on the VM, not the target.

Revoke:

```sh
sudo scripts/revoke-lan proj-foo <LAN target IP> 22     # omit the port to revoke every port on that IP
```

then remove the `agent-proj-foo` line on the target host. `revoke-lan` also kills open connections with `conntrack`. Grants survive reboots (the systemd unit re-applies them).

## Agent-proposed changes

Agents with the GitHub App can open PRs against this repo from branches `agent/<name>/<topic>`, limited to `images/agent-<type>/**` and `agents/<name>/**`. The `pr-scope` check enforces that, the ruleset requires your approval, and nothing deploys without you.

1. Open the PR and **read the whole diff**, especially Dockerfile `RUN` lines and anything touching networking or secrets. `pr-scope` only checks paths.
2. Approve and merge on GitHub.
3. On the VM: `sudo scripts/deploy`. Use `sudo scripts/deploy --dry-run` first to see the incoming commits.

## Deploy

```sh
cd /opt/malmrud-agent-infra
sudo scripts/deploy --dry-run    # shows what would be pulled and run
sudo scripts/deploy              # git pull --ff-only, build, gen-compose, docker compose up -d, firewall-apply
```

It refuses to run on a dirty tree. Containers whose image or config changed are recreated; the others are left alone. Nothing deploys automatically.

## Upgrades

pi-web needs the gateway and every agent on the **same version**. Build once, roll everything.

1. Bump the pins in `images/base/Dockerfile`: `NODE_VERSION` (>= 22.19), `PI_VERSION`, `PIWEB_VERSION`. Commit via PR. The proxy base images are pinned by digest in `images/llm-proxy/` and `images/gateway-auth/`.
2. `sudo scripts/deploy` (rebuilds with a new `PIWEB_TAG`; the tag is the month by default, set `PIWEB_TAG=...` to force a fresh one within the same month). This recreates containers, which ends running sessions, so do it when idle.
3. Check `sudo docker compose ps` for healthy services and open each machine in the gateway.

Roll back by deploying the previous commit; old images stay on disk until pruned.

## Migrating from v1

v1 had a model credential in each `secrets/<agent>.env` and a gateway without a login. On the VM, in `/opt/malmrud-agent-infra`, after `git pull --ff-only`:

1. Move the credential to the proxy, then remove it from every agent env file. Use your agent's file and your provider's variable; here an Anthropic token:

   ```sh
   VAR=ANTHROPIC_OAUTH_TOKEN   # or OPENAI_API_KEY, OPENROUTER_API_KEY, ...
   sudo sh -c "umask 077; grep -h '^$VAR=' secrets/coder.env > secrets/llm-proxy.env"
   sudo sed -i "/^$VAR=/d" secrets/coder.env secrets/cad.env
   ```

2. Run `sudo scripts/build && sudo scripts/gen-compose`.
3. Set the password, in your own terminal: `sudo scripts/set-gateway-password`.
4. Recreate the stack: `sudo docker compose up -d && sudo scripts/firewall-apply`. The UI is now `https://`.
5. If anyone ran `/login` inside an agent, delete that provider's entry in its `auth.json`.
6. **Rotate the old credential**, which agents could read: make a new one at your provider (`claude setup-token` for a Claude subscription), revoke the old one, put the new one in `secrets/llm-proxy.env` and run `sudo docker compose up -d --force-recreate llm-proxy`.

## Backup and restore

What to back up:

- `/srv/agents/` (workspaces, pi-web state, SSH keys, pi sessions), including `_gateway/data` (the machine list);
- `/opt/malmrud-agent-infra/secrets/` (model credentials, login hash, GitHub App key; **not in git**) and `.env`;
- the repo itself is in GitHub.

Pull backups **from the VM host** to a target the agents cannot reach (restic or PBS snapshotting the data disk, versioned), never from inside an agent. Example:

```sh
restic -r <repo> backup /srv/agents /opt/malmrud-agent-infra/secrets /opt/malmrud-agent-infra/.env
```

Restore: reinstall the VM per above, restore `/srv/agents`, `secrets/` and `.env`, check ownership (`sudo chown -R 1000:1000 /srv/agents`), then step 7. The login proxy makes a new CA, so devices that trusted the old one must trust the new one. To restore one agent: `sudo docker compose stop piweb-<name>`, restore `/srv/agents/<name>`, start it.

## Security model

- **Login.** pi-web has no inbound auth; `gateway-auth` is the only way in from outside. It does not protect against someone on the VM or with the docker socket, does not separate users, and adds no auth between the gateway and the agents.
- **Network isolation.** One bridge network per agent, shared only with the gateway and llm-proxy. Rules in `PIWEB-FLEET` (called from `DOCKER-USER`, generated by `scripts/firewall-apply` from `agents.yaml`): allow established, upstream DNS, granted `ip:port` and the proxy on 8080; drop new connections to the gateway and to RFC1918/CGNAT/link-local; allow the rest (internet). A second chain drops agent connections to the VM itself. This needs `br_netfilter` (loaded by `firewall-apply`); do not set `enable_icc=false`.
- **Host allowlist.** Guards against DNS rebinding and cross-origin writes. It is not authentication.
- **Blast radius.** A compromised agent can damage its own workspace and the hosts it was granted, and open PRs on this repo (which you review). It cannot merge, deploy, or reach other agents' data.

Residual risks you accept:

- A LAN (or tailnet) user who has the password gets a shell on every agent. There is one shared login.
- There is no rate limit on password guesses, so use a long, random password.
- A compromised agent can spend your quota through the proxy while it runs, but cannot read the credentials. It can call the paths listed for each provider in `providers.conf`; for Anthropic that is all of `/v1/`, which with an API key includes account-wide resources such as uploaded files and message batches. It can reach any local model server you list there.
- Basic auth on WebSockets is **untested on iOS/Safari**, which may not send the password there.
- Anyone with Docker access on the VM can read the credentials (`docker inspect`). The gateway containers and the VM can reach the proxy.
- All agents share one GitHub App key.

**Verify on the VM** after install and after any firewall change: from an agent, `curl` to the gateway (`172.30.N.2:8504`), to another agent and to a LAN IP fails, and to the internet works; after `grant-lan`, `ssh` to the granted host works, and after `revoke-lan` it fails. `tests/net/netns-test.sh` covers the routed ruleset rootlessly, not the same-bridge path.

## Troubleshooting

- **Browser warns about the certificate.** Expected: the CA is private. Accept it or trust the CA (step 8).
- **401 in the browser, or the password prompt keeps coming back.** Wrong username or password, or a browser that remembers an old one (close it). To reset: `sudo scripts/set-gateway-password`, then `sudo docker compose up -d gateway-auth`. On iPhone, if the page loads but sessions never update, see the WebSocket risk above.
- **UI unreachable, `gateway-auth` restarting.** `sudo docker compose logs gateway-auth`; most often the password is not set.
- **Agents get no model answer.** Send a test request through the proxy: `sudo docker compose exec piweb-coder pi -p "Reply with PONG"`, then read `sudo docker compose logs llm-proxy`.
  - `502`: the proxy cannot resolve or reach the provider. After a host DNS change, `sudo docker compose restart llm-proxy`.
  - `401`: the credential is wrong or expired; rotate it.
  - `403`: that provider has no credential in `secrets/llm-proxy.env` (or `gen-compose` and `up -d` were not rerun). `404`: a path not listed for it in `providers.conf`.
  - The proxy keeps restarting: no credential, or two alternatives for one provider, in `secrets/llm-proxy.env`; its log says which.
  - No log line: check that `llm-proxy` is up and `sudo iptables -S PIWEB-FLEET` allows port 8080.
- **No DNS or internet from an agent.** `firewall-apply` allows DNS only to the VM's non-loopback resolvers from `/etc/resolv.conf` (else `8.8.8.8,8.8.4.4,1.1.1.1`). If your VM resolves differently: `sudo PIWEB_DNS=<DNS server IP> scripts/firewall-apply` (and put the same `Environment=PIWEB_DNS=...` in the systemd unit).
- **`firewall-apply` says it cannot enable `bridge-nf-call-iptables`.** `sudo modprobe br_netfilter && sudo sysctl -w net.bridge.bridge-nf-call-iptables=1`.
- **`DOCKER-USER chain missing`.** Docker is not running; start it, then re-run.
- **Agents unfiltered after a Docker restart.** `sudo systemctl restart piweb-firewall` (it should happen automatically; check `systemctl status piweb-firewall`).
- **Container `unhealthy`.** Check `sudo docker compose logs piweb-<name>`. Persistent failures usually mean bad JSON in `config/pi/` or an overlay (the container refuses to start on purpose) or wrong ownership of `/srv/agents/<name>` (must be uid 1000).
- **Gateway cannot reach an agent.** Is the machine URL `http://piweb-<name>:8504`, is the agent healthy, did `sudo docker compose up -d gateway gateway-auth` run after the agent was added?
- **`403 Host not allowed`.** The name you used is not in `gateway.hostnames` (see "Hostnames").
- **The UI says the hostname policy is read-only.** Expected: `PI_WEB_HOST_ACCESS` overrides saved settings. Change `agents.yaml` instead.
- **`yq` errors.** Wrong `yq`; install mikefarah v4.
- **Agent can't push PRs.** `secrets/github-app.pem`/`.env` were missing when compose was generated: add them, then `sudo scripts/gen-compose && sudo docker compose up -d`.

## Repo layout

| Path | Purpose |
|---|---|
| `agents.yaml` | Fleet definition (source of truth): gateway bind, agents, LAN grants |
| `compose.yaml` | Generated by `scripts/gen-compose`; do not edit |
| `images/base/` | Base image (node, pi, pi-web), `start.sh`, `pi-merge.sh`, global `AGENTS.md`, `bin/` helpers |
| `images/agent-<type>/` | Per-type images (toolchain, `AGENTS.type.md`, optional `pi/*.json`) |
| `images/llm-proxy/` | Credential proxy (nginx) |
| `config/llm-proxy/` | Provider table of the credential proxy |
| `images/gateway-auth/` | Login proxy (Caddy) |
| `images/README.md` | Image build, ARGs, overlay details |
| `agents/<name>/` | Optional per-agent overlay (`pi/`, `AGENTS.md`, `skills/`, `Dockerfile`) |
| `config/pi/` | Fleet-wide pi settings, baked into the base image |
| `scripts/` | `build`, `deploy`, `gen-compose`, `set-gateway-password`, `new-agent`, `list-agents`, `update-agent`, `remove-agent`, `grant-lan`, `revoke-lan`, `firewall-apply`, `check-pr-scope`, `lib.sh` |
| `systemd/piweb-firewall.service` | Re-applies the firewall at boot and after Docker restarts |
| `tests/` | Script and proxy tests; `net/netns-test.sh` for the firewall |
| `docs/design.md` | Design and decisions |
| `docs/github-setup.md` | GitHub App, ruleset and deploy key runbook |
| `secrets/` | Gitignored: `llm-proxy.env`, `gateway-auth.env`, `<name>.env`, `github-app.pem`, `github-app.env` |
| `/srv/agents/` (VM) | Data root: `<name>/{workspace,data}`, `_gateway/data` |
