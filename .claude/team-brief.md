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
    ip: 172.30.0.2          # gateway's address on every agent network is .2 of that agent's subnet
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
- Networks: one bridge network per agent, `net-<name>`, with the subnet above. The gateway joins every one of them at `.2`. Agents get outbound internet through the bridge's NAT.
- Firewall chain: the net pair owns a custom iptables chain `PIWEB-FLEET`, jumped to from `DOCKER-USER`. Fleet scripts call `scripts/firewall-apply` after changing `agents.yaml`, and never edit iptables themselves.
- Data root on the VM: `/srv/agents/<name>/{workspace,config}`. Agent uid/gid is 1000.
- Secrets: `secrets/<name>.env` (gitignored). Never commit keys.

## Test commands
- `shellcheck scripts/*`
- `docker compose -f compose.yaml config`
- `docker build` for images (if docker is available locally)

## Verified pi-web / pi facts
(filled in by the research teammate: each fact with its source URL)
