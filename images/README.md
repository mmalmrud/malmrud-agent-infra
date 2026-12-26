# Images

## Build order
1. `images/base` -> `piweb/base:<tag>` (also used as-is by the gateway)
2. `images/agent-<type>` -> `piweb/<type>:<tag>` (FROM `piweb/base:${PIWEB_TAG}`)

Build context for each image is its own directory; base also needs the named context `piconfig`:
`docker build -t piweb/base:2026-12-26 --build-context piconfig=config/pi images/base`
`docker build --build-arg PIWEB_TAG=2026-12-26 -t piweb/example:2026-12-26 images/agent-example`

## Build ARGs (base)
- `NODE_VERSION` (default 22.22.2; packages need >= 22.19)
- `PI_VERSION` (`@earendil-works/pi-coding-agent`, default 1.12.0)
- `PIWEB_VERSION` (`@jmfederico/pi-web`, default 1.202612.6)
- `UV_VERSION` (default 0.14.0)

Roll the gateway and all agents from the same pin; mixed pi-web versions are unsupported.

## Adding a type
Copy `agent-example/`, install the toolchain as root (then `USER node`), and edit `AGENTS.type.md`.
`start.sh` appends it to the shared global AGENTS.md on every start.

## Pi model/provider config
Edit `config/pi/` (see its README) to change models fleet-wide; base bakes it into `/opt/piweb/pi/`.
A type overrides by shipping `images/agent-<type>/pi/*.json` COPYed to `/opt/piweb/pi.type/`
(see `agent-example/`). `start.sh` deep-merges runtime <- base <- type on every start (repo keys win,
`auth.json` untouched). Logic: `images/base/pi-merge.sh`, test: `tests/pi-merge-test.sh`.

## Skills
A skill is a directory `<name>/SKILL.md` (pi's skill format). Images ship them in three layers:

| Layer | Path in the image | Shipped by |
|---|---|---|
| base | `/opt/piweb/skills/` | `images/base/skills/` |
| type | `/opt/piweb/skills.type/` | `images/agent-<type>/Dockerfile`: `COPY skills/ /opt/piweb/skills.type/` |
| agent | `/opt/piweb/skills.agent/` | `agents/<name>/Dockerfile`: `COPY skills/ /opt/piweb/skills.agent/` |

On every start, `start.sh` copies them into `$PI_CODING_AGENT_DIR/skills/` in that order. A later layer
replaces a same-named skill as a whole. A skill removed from the images is removed on the next start
(tracked in `skills/.piweb-synced`). Skills created at runtime that no layer provides are left alone;
a runtime skill with the same name as an image skill is overwritten. The overlay Dockerfile that
`scripts/build` generates does not copy `skills/` yet, so an overlay needs its own Dockerfile for that.

## Start-up defaults for agents (`AGENT_NAME` set)
- Git identity `$AGENT_NAME (piweb agent)` / `$AGENT_NAME@users.noreply.github.com` in `/data/home/.gitconfig`,
  each only if not already set.
- `/workspace` is registered as a pi-web project when `projects.json` does not exist yet, which pi-web
  sub-sessions require.

## Per-agent overlay (`agents/<name>/`)
An agent in `agents.yaml` may have `agents/<name>/`; everything in it is optional:
- `pi/*.json` -> `/opt/piweb/pi.agent/` (deep-merged last: runtime <- base <- type <- agent)
- `AGENTS.md` -> `/opt/piweb/AGENTS.agent.md` (appended after base, then type, instructions)
- `Dockerfile` (must start with `FROM piweb/<type>:${PIWEB_TAG}`, and must COPY the above itself)

If there is `pi/` or `AGENTS.md` but no Dockerfile, `scripts/build` generates a standard one.
`scripts/build` builds `piweb/overlay-<name>:<tag>` for each such agent and `scripts/gen-compose`
then uses that image instead of `piweb/<type>`. Example: `agents/example/`.
`scripts/build` rejects a custom Dockerfile whose first `FROM` is not `piweb/<type>:${PIWEB_TAG}`.
If `secrets/github-app.env` exists (non-secret `GH_APP_ID`, `GH_APP_INSTALLATION_ID`), gen-compose adds it as an
`env_file` to every agent, alongside the mounted `secrets/github-app.pem`.
Overlays are proposed by agents through PRs (see docs/design.md); changes only go live when the
owner runs `scripts/deploy` on the VM.

## Runtime
Runs as `node` (uid 1000). Needs `/data` (config volume) and `/workspace` (bind mount) writable by uid 1000.
Set `AGENT_NAME` for the SSH key comment. Live tests of the base image: `base/TESTING.md`.

## Notes
- `PI_CODING_AGENT_DIR=/data/home/.pi/agent` (not upstream's `/data/pi-agent`): keeps pi's state under `$HOME` so one `/data` volume holds everything.
- python3 is kept in the runtime stage deliberately: agents commonly need it for scripting; build tools (make, g++) are not.
