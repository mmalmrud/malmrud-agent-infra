# agent-3d

Code-CAD for 3D printing: image `piweb/agent-3d`, FROM `piweb/base`.

## What's in it
| Added | Why |
|---|---|
| build123d 0.14.0 (venv `/opt/cad`, first on `PATH`) | modelling; STEP, STL and 3MF export |
| OpenSCAD 2021.01, Xvfb | `.scad` models; Xvfb only for OpenSCAD's own PNG output (`xvfb-run`) |
| f3d 4.0.1 + `libosmesa6` | headless preview renders without a display |
| trimesh, manifold3d, embreex | mesh loading, integrity, sections, wall-thickness rays |
| `python3-venv`, `less`, `procps`, `file`, `unzip` | extra venvs and everyday tools |

CadQuery is left out: its OpenCascade binding conflicts with build123d's. build123d stays at 0.14.0 because 0.15
needs Python 3.12 and bookworm has 3.11. Versions: `requirements.txt` (direct) and `constraints.txt` (all).
`/opt/cad` is root-owned; an agent needing more packages makes its own venv with `--system-site-packages` in
`/workspace`, or proposes an image change.

## Helper commands
| Command | Purpose |
|---|---|
| `cad-new <name>` | new project folder from `lib/template/` |
| `cad-export <script.py\|.scad> [-o DIR]` | STEP, STL, 3MF into `out/` next to the script (`result`: a shape or a dict of named parts) |
| `cad-render <file> [out.png] [--section x\|y\|z[=pos]] [--separate]` | one sheet, 2x3: isometric, top, front, right, iso-back, iso-bottom |
| `cad-check <file> [--bed XxYxZ] [--min-wall 1.2] [--expect XxYxZ] [--json]` | exit 0 ok or warnings, 1 fail, 2 bad input; saves `<file>.check.json` |

Limits of `cad-check`: wall thickness is estimated by sampling rays (small thin spots can be missed), overhangs are
judged per triangle (bridges are reported too), and bed fit only tries a 90 degree turn around Z.

## Instructions and skills
`AGENTS.type.md` is appended to the shared global instructions on every start. `skills/` is baked into
`/opt/piweb/skills.type/`; the base `start.sh` syncs it into `$PI_CODING_AGENT_DIR/skills/`.
Both say what to do and what to check, not how.

`examples/snap-lid-box/` (in the image: `/opt/cad-examples/`) is the example part and smoke test.

## Build and test
`scripts/build` builds it after the base. Test record and renders: `TESTING.md`, `TESTING/`.
