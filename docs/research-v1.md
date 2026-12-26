# Research v1: sub-agents, global instructions, CAD toolchain, base dependencies

Date: 2026-12-26. Sources are the published npm tarballs `@earendil-works/pi-coding-agent@1.12.0` (below: `pi:`) and
`@jmfederico/pi-web@1.202612.6` (below: `web:`), PyPI and Debian bookworm metadata, and throwaway containers on
`node:22.22.2-bookworm-slim`. Anything not confirmed is marked UNVERIFIED. No model calls were made, so the
sub-agent tools are confirmed from source and docs only, not run end to end.

## Summary

Contradictions and traps for the plan:
1. **pi itself has no sub-agents** (`pi:README.md:19`). Community plugins add them, and **pi-web has its own**
   (`spawn_subsession` and related tools, on by default).
2. **build123d 0.15.0 needs Python >= 3.12**; bookworm has 3.11. Pin `build123d==0.14.0`.
3. **build123d and CadQuery can't share one environment** (0.14.0 needs OCP 8.0, CadQuery 2.8.0 needs OCP < 8).
   Ship build123d only, or put CadQuery in a second venv (not tested, roughly +0.7 GB).
4. **apt OpenSCAD 2021.01 can't render PNG without an X server.** It needs `xvfb-run`.
5. Sub-agents get the same global `AGENTS.md` as the orchestrator, so the workflow text must say what a sub-agent
   does differently, or children will try to orchestrate.
6. The `yq` in bookworm (3.1.0, Python) is not the mikefarah `yq` v4 that `.claude/team-brief.md` assumes for host scripts.

Recommendations: if a plugin is installed, `pi-subagents` (pi-web's subsessions are the zero-install alternative); put the workflow in `images/base/AGENTS.md`; 3d image =
build123d 0.14.0 + f3d (pip, OSMesa) + trimesh + apt OpenSCAD with xvfb; no slicer in v1.

## A. Sub-agents in pi

### Options

| Option | What it is | Parent/child messaging | Visible in pi-web | Install |
|---|---|---|---|---|
| pi-web tracked subsessions | `spawn_subsession` etc., built into sessiond | yes, `send_session_message` | yes, nested under the parent | none |
| pi-web `spawn_session` | independent session, results not returned | messaging only | yes | none |
| Official `subagent` example extension | `subagent` tool; runs `pi --mode json -p --no-session` child processes; single, parallel (max 8, 4 at once), chain | no; only final output (`{previous}` in chains) | only as a tool card | copy two files |
| `pi -p` from bash | print mode, final text on stdout | files only | no | none |
| SDK `createAgentSession()` | write your own tool or program | whatever you code | no | custom code |
| RPC mode (`pi --mode rpc`) | JSONL protocol for programs | yes, by the driver program | no | custom code |
| Community plugins (see below) | `subagent` / `Agent` tools | parent and child | tool cards, widgets (UNVERIFIED) | npm package |

Sources: `web:docs/config.md:616-638`, `web:dist/server/sessions/spawnSubsessionTool.js`, `sendSessionMessageTool.js`;
`pi:examples/extensions/subagent/{README.md,index.ts,agents.ts}`; `pi:docs/cli.md:27-50`, `cli-integration.md:20-32`,
`sdk.md`; `pi:docs/packages.md`.

### Sub-agent plugins

pi's repo has only the example extension above; an npm search (2026-12-26) found no official `@earendil-works`
sub-agent package. There are many community ones. The two most downloaded (npm, last month):

| | `pi-subagents` 0.91.0 (nicobailon) | `@tintinweb/pi-subagents` 0.27.0 |
|---|---|---|
| Downloads/month | about 820,000 | about 190,000 |
| Needs pi | 1.2.0 or newer | 1.1.0 or newer |
| Licence, runtime deps | MIT; 5 | MIT (LICENSE shipped); 3 |
| Model-facing tools | `subagent`, `subagent_agents`, `_status`, `_steer`, `_resume`, `_stop`, `_wait`, `_reply`, `_workflow`; children get `contact_supervisor` | `Agent`, `get_subagent_result`, `steer_subagent`, `SubagentWorkflow` |
| Built-in roles | `worker`, `reviewer`, `scout`, `oracle`, others | `general-purpose`, `Explore`, `Plan` |
| Messaging | child asks parent, parent replies or steers | parent steers child only |
| Role files | `<agent-dir>/agents/*.md`, `.pi/agents/` | same, also `.agents/agents/` |
| Config | `<agent-dir>/extensions/subagent/config.json`; `subagents` key in `settings.json` | `<agent-dir>/subagents.json` |
| Model per child | per launch, `subagents.agentOverrides.<name>.model`, frontmatter, `subagents.defaultModel`; else parent's | per launch or frontmatter; else parent's |

Sources: each package's `README.md`, `package.json`, and for `pi-subagents` `docs/{models,agents,configuration}.md`.
Neither was run or code-audited. Both claim what is in the table; treat behaviour as UNVERIFIED, including how their
children and widgets appear in pi-web.

### Recommendation: what the image could install

**`pi-subagents`, pinned**, because it is the most used, ships implementer and reviewer roles (`worker`, `reviewer`),
inherits the parent's model by default (no provider assumed), lets a child ask the parent questions, and also works in a
bare `pi` terminal, not only in pi-web. Pin it: 0.91 replaced its tool set.

Install (UNVERIFIED end to end). `pi install npm:pi-subagents` writes into the agent dir, which is our data volume, so
it can't be baked into the image that way. Instead:

```dockerfile
RUN npm install -g --omit=dev --legacy-peer-deps --no-audit --no-fund pi-subagents@0.91.0
```
```json
// config/pi/settings.json (local-path package source, pi:docs/packages.md)
{ "packages": ["/usr/local/lib/node_modules/pi-subagents"] }
```

- `--legacy-peer-deps` avoids a second copy of pi; that the extension and its background runner then resolve the host's
  pi packages is what to test first (`/subagents-doctor`).
- `pi-merge.sh` replaces arrays whole, so packages a user adds with `pi install` are dropped from the list at the next
  container start.
- Children don't get the global `AGENTS.md` by default (`inheritGlobalContext: false`), which avoids trap 5. Project
  `AGENTS.md` is inherited by the built-in roles.
- Implementer and reviewer can't message each other; they exchange files and the orchestrator relays (or resumes a child).
- With the plugin installed, set `PI_WEB_SPAWN_SESSIONS=false` so the model doesn't see two delegation toolsets.

**Zero-install alternative: pi-web tracked subsessions.** Built in, on by default, children are real sessions in the UI,
and implementer and reviewer can message each other directly. It works only in pi-web, and children load the global
`AGENTS.md`. Choose it if UI visibility matters more than a plugin. Details follow.

Why it is attractive: no third-party code, no model or provider assumed, and children run inside sessiond (no extra
Node process each, which matters with `mem_limit: 4g`).

Tools the orchestrator sees (ordinary tool calls, added by pi-web as custom tools):

| Tool | Parameters |
|---|---|
| `spawn_subsession` | `prompt` (required), `model?` (`"provider/model-id"`), `thinkingLevel?` |
| `yield_to_subsessions` | none; call alone and last; ends the run until a child goes idle or errors |
| `check_subsession` | `sessionId`; returns status and latest final output |
| `read_subsession` | `sessionId` plus filters; transcript |
| `list_subsessions` | none |
| `manage_subsession` | `sessionId`, `action` = `stop`, `resume` (with optional `prompt`), `archive` |
| `send_session_message` | `sessionId`, `message`; wakes an idle session or steers a busy one |

Behaviour that the workflow text must respect:
- There is no per-child system prompt. **Role instructions go in the spawn `prompt`** (it may point at a file).
- Children run in the **parent's working directory** and see the same files. Parallel pairs need separate files.
- A lifecycle notice means "idle or errored", not "done". Read the output to judge it. Do not poll.
- **Tracked children get no spawn tools** (`piSessionService.js`: `delegationToolsEnabled` is false for them,
  `sessionAllowsDelegationTools`), so there is no nesting. They do get `send_session_message`.
- Messages carry the sender's session id. Children are told their parent's id. Delivery is queued, not durable.
- Spawning only works from a cwd inside a **registered pi-web project** (`spawnTargetResolver.js`, reason
  `not-registered`). Add `/workspace` as a project once per agent. Pre-seeding it is UNVERIFIED.
- Sessiond restart kills running children.
- Only in pi-web sessions. A bare `pi` in a terminal has none of these tools.

Config: defaults are already on. To pin them, `ENV PI_WEB_SPAWN_SESSIONS=true PI_WEB_SUBSESSIONS=true`
(or `spawnSessions`, `subsessions`, `sessionMessages` in pi-web's `config.json`).

Model per sub-agent: omit `model` to inherit the parent's model and thinking level; pass `model` to override. The base
instructions should say "inherit unless the user asks", which keeps them model-neutral.

### Flow for the pair with tracked subsessions

1. Orchestrator writes `/workspace/.agent/tasks/<task>/brief.md` (goal, paths, acceptance criteria).
2. `spawn_subsession`: "You are the implementer. Read brief.md. When done, write report.md and stop."
3. `yield_to_subsessions`; on the notice, `check_subsession`.
4. `spawn_subsession`: "You are the reviewer. Implementer session id: X. Do not edit the work. Check it against
   brief.md, write review.md (APPROVED or issues), and send issues to X with `send_session_message`."
5. The implementer replies to the sender id from that message. They loop, with a round limit (for example 4).
6. Orchestrator reads `review.md` and the diff or artefact, decides to keep or send back (`manage_subsession resume`),
   then archives the children. It is the quality gate.

The parent is notified each time a child goes idle, including in the middle of the loop. The text should say: if the
review is not final yet, yield again.

### Fallbacks outside pi-web

`pi -p --session-id <task>-impl --append-system-prompt <role.md> "<task>" > report.md`. `--session-id` keeps the
session so a revision can continue it (`pi:docs/cli.md:94-111`); add `--model` to override. The bash tool has no
default timeout (`pi:dist/core/tools/bash.js:30`). UNVERIFIED end to end.

If the subagent extension is wanted later: copy `index.ts` and `agents.ts` from
`/usr/local/lib/node_modules/@earendil-works/pi-coding-agent/examples/extensions/subagent/` to
`$PI_CODING_AGENT_DIR/extensions/subagent/`, and role files to `$PI_CODING_AGENT_DIR/agents/*.md` (frontmatter `name`,
`description`, optional `tools`, `model`; body = system prompt). Omit `model` to inherit; the sample agents hardcode
Claude ids, so don't copy them unchanged.

### Carrying the workflow: AGENTS.md, skills, prompt templates

- **Skills**: `<agent-dir>/skills/<name>/SKILL.md`; only name and description sit in the system prompt, the body is read
  on demand, `/skill:name` forces it (`pi:docs/skills.md`). Also `~/.agents/skills`, `.agents/skills`.
- **Prompt templates**: `<agent-dir>/prompts/x.md` becomes `/x`, with `$1`, `$@` arguments
  (`pi:docs/prompt-templates.md`). User-invoked only.
- **Slash commands**: also from extensions.

Keep the short rules (roles, gate, when to delegate) in `AGENTS.md`. A longer `delegate` skill is optional.

## B. Global AGENTS.md semantics

Confirmed:
- Pi loads one context file from `$PI_CODING_AGENT_DIR` (first of `AGENTS.override.md`, `AGENTS.md`, `AGENTS.MD`,
  `CLAUDE.md`, `CLAUDE.MD`), then one from each directory from `/` down to the cwd
  (`pi:dist/core/resource-loader.js`, `loadContextFileFromDir`, `loadProjectContextFiles`; `pi:docs/configuration.md:41-49`).
- They are **concatenated, not merged or overridden**: global first, then outermost to innermost, each wrapped in
  `<project_instructions path="...">` under "Project-specific instructions and guidelines"
  (`pi:dist/core/system-prompt.js`, `renderProjectContext`). A project `AGENTS.md` can contradict the global one; no
  code gives either precedence, so the base text should state its own (for example "project rules win on code style,
  never on the review gate").
- Loaded regardless of project trust (`pi:docs/security.md:57`); disabled only with `-nc` / `--no-context-files`.
- Built when a session starts; `/reload` picks up edits.
- pi-web subsessions and `pi -p` children load the same files.
- `<agent-dir>/SYSTEM.md` replaces and `APPEND_SYSTEM.md` extends the system prompt; a trusted project's copy takes
  precedence over the agent-dir one. Don't rely on these for fleet rules.

## C. Code-CAD toolchain (bookworm, x86_64, headless)

Test method: wheels were installed on the host with `uv pip install --target --python-version 3.11` and mounted into the
container (in-container `pip` kept timing out). So the Dockerfile's `pip install` step and `/opt/cad` venv are untested.

### Python packages
| Package | Version | Note |
|---|---|---|
| build123d | 0.14.0 | `requires_python >=3.11`; 0.15.0 is `>=3.12` (PyPI) |
| cadquery-ocp-novtk | 8.0.1.1.0 (dependency) | 67 MB wheel, about 375 MB installed (`OCP/` + `.libs`) |
| cadquery | 2.8.0, **leave out** | needs `cadquery-ocp<8` (with VTK); `uv pip compile` with build123d 0.14.0 is unsatisfiable |

CadQuery 2.8.0 with build123d 0.12.0 resolves, but installs `cadquery-ocp` and `cadquery-ocp-novtk` side by side, both
providing the `OCP` module. Don't do that.

build123d with trimesh, manifold3d, matplotlib, networkx and lxml is 820 MB installed; f3d adds 250 MB. No compiler is
needed (all wheels). System libraries: `libgl1 libx11-6 libexpat1`.

A venv is required (Debian's Python is externally managed). `python3-venv` from apt is enough; `uv` is optional.
PyPI downloads from a container timed out here more than once, so use `--default-timeout=120 --retries 10`.

### OpenSCAD
- apt `openscad` 2021.01-6 works. Verified: `openscad -o out.stl` needs no display;
  `openscad -o out.png` without X writes an **empty file**;
  `xvfb-run -a openscad -o out.png --render --viewall --autocenter --imgsize=800,600 in.scad` renders, also as uid 1000.
- There is no newer stable release than 2021.01. Snapshots (`files.openscad.org/snapshots`, AppImage about 85 MB) have
  the much faster Manifold backend, but running one on bookworm is UNVERIFIED and it is an unpinned nightly. Start
  with apt; revisit if CGAL renders are too slow.

### Headless PNG previews (STL and STEP)
| Option | STEP | Result | Verdict |
|---|---|---|---|
| **f3d 4.0.1 (pip)** | yes | verified: STL and STEP, offscreen, no X, also uid 1000 | **use** |
| f3d 1.3.1 (apt) | UNVERIFIED | about +540 MB of dependencies | no |
| openscad `import()` + xvfb | no | verified for STL | keep for `.scad` sources |
| trimesh + pyrender + OSMesa/EGL | no (needs tessellation first) | not tested; pyrender 0.1.45 pins PyOpenGL 3.1.0 | no |
| matplotlib | via STL | needs `list(mesh.extents)` in `set_box_aspect`; flat, poor depth | fallback only |

f3d notes (verified):
- Python module only; no `f3d` command appeared in the venv, so ship a small script, e.g. `cad-preview`.
- Use `f3d.Engine.create_osmesa()` with apt `libosmesa6` alone. `create_egl()` also works with `libegl1`, not without.
- Set `engine.options["scene.up_direction"] = "+Z"` before `scene.add`, or CAD models look tipped over (default up is +Y).
  Then `camera.reset_to_bounds()`, `azimuth()`, `elevation()` give several views.

```python
import sys, f3d
e = f3d.Engine.create_osmesa()
f3d.Engine.autoload_plugins()
e.options["scene.up_direction"] = "+Z"
e.scene.add(sys.argv[1])
e.window.size = 800, 600
c = e.window.camera
c.reset_to_bounds(); c.azimuth(30); c.elevation(30); c.reset_to_bounds()
e.window.render_to_image().save(sys.argv[2])
```

### Mesh checks and 3MF
- `trimesh.load(path, force="mesh")`, then `is_watertight`, `is_volume`, `volume`, `extents`, `body_count`. Verified on
  STL and 3MF (3MF needs `lxml` and `networkx`). `admesh` (apt, under 1 MB) is optional and not needed.
- These don't check wall thickness, overhangs or bed fit; bed fit can be checked from `extents`.
- 3MF: build123d `Mesher` (`m = Mesher(); m.add_shape(part); m.write("p.3mf")`), verified, with `export_step` and
  `export_stl`. trimesh is the fallback.

### Slicer (optional, not for v1)
- `prusa-slicer` 2.5.0 from apt has a CLI (`--export-gcode`), about 700 MB with dependencies. Headless run UNVERIFIED.
- OrcaSlicer 2.5.4 ships an Ubuntu 24.04 AppImage (200 MB) or flatpak. Bookworm compatibility UNVERIFIED and unlikely
  (newer glibc base).

### Install list for `images/agent-3d`
```dockerfile
USER root
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      python3-venv libgl1 libx11-6 libexpat1 libosmesa6 openscad xvfb xauth fonts-dejavu-core \
 && rm -rf /var/lib/apt/lists/*
RUN python3 -m venv /opt/cad \
 && /opt/cad/bin/pip install --no-cache-dir --default-timeout=120 --retries 10 \
      build123d==0.14.0 trimesh==5.2.6 manifold3d==4.0.0 matplotlib==3.11.2 \
      networkx==3.6.1 lxml==6.2.1 f3d==4.0.1
ENV PATH=/opt/cad/bin:$PATH
USER node
```
Transitive versions resolved today include `numpy 2.4.6`, `scipy 1.17.1`, `cadquery-ocp-novtk 8.0.1.1.0`; a
constraints file would make rebuilds reproducible. `/opt/cad` is root-owned, so an agent that needs extra packages makes its own venv in `/workspace` or proposes an
image change.

**Size estimate:** apt layer 325 MB (measured) + Python about 1.1 to 1.3 GB (1.07 GB measured without `.pyc`) =
about 1.5 GB over base; with the current `piweb/base` at 971 MB, **about 2.5 GB** total. Image not built as a whole.

## D. Base dependencies

pi itself needs only `bash`; its search tools use `rg` and `fd`/`fdfind` from the system, else download them
(`pi:dist/utils/tools-manager.js:38,73`). Installing them avoids a runtime download.

**Base (all agents).** Already there: `git bash ca-certificates curl jq ripgrep python3 openssh-client tini gh openssl`.

| Add | Why | Size |
|---|---|---|
| `fd-find` (plus `ln -s /usr/bin/fdfind /usr/local/bin/fd`) | pi file search, avoids download | ~3 MB |
| `python3-venv` | agents of any type write small Python tools; pip refuses system installs | ~15 MB with pip wheels |
| `file less procps unzip zip patch` | everyday inspection, process control, archives | ~5 MB |

**Leave out of base:** `tmux` (pi-web provides terminals and sessions), `locales` (16 MB; `ENV LANG=C.UTF-8` is
enough), `wget`, `sudo` (agents are non-root by design), `yq` (bookworm's is not v4 and `jq` covers JSON), `uv`
(pip is enough; add to coder if wanted), `build-essential`.

**Coder only:** `build-essential make pkg-config python3-dev` (~260 MB), `uv`, `sqlite3`, and language toolchains as
needed (Node 22 and npm are already in the image).

**3d only:** the list in section C.
