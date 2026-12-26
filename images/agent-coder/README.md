# agent-coder

General-purpose software engineering agent: image `piweb/agent-coder`, FROM `piweb/base`.

## What's in it
On top of the base (Node 22 with npm, pi, pi-web, git, gh, curl, jq, ripgrep, python3, ssh):

| Added | Why |
|---|---|
| `build-essential`, `pkg-config`, `python3-dev` | C/C++ projects, native Python and Node extensions |
| `python3-venv`, `python3-pip` | venvs and pip |
| `uv` 0.14.0 (`UV_VERSION`) | fast Python environments, tools and interpreters |
| `pnpm` 10.34.10 (`PNPM_VERSION`) | installed with npm; corepack would fetch it at runtime |
| `sqlite3`, `shellcheck`, `fd`, `tree` | inspection and linting |
| `less`, `procps`, `file`, `unzip` | pager, `ps`/`pkill`, file types, archives |

`AGENTS.type.md` holds the coder instructions, appended to the shared ones on every start.
There is no `pi/` override: coding is what the fleet default in `config/pi` is chosen for, so a
second model setting here would only drift. Add `pi/settings.json` and `COPY pi/ /opt/piweb/pi.type/`
(see `agent-example`) if that changes.

## Size
`docker images` reports 1.55 GB on disk (350 MB compressed), against 971 MB (205 MB) for the base. The added layers
are about 440 MB uncompressed: 368 MB apt packages, 44 MB uv, 26 MB pnpm.

## Extending
Not in v1, each a small addition:
- Go: `COPY --from=golang:<version>-bookworm /usr/local/go /usr/local/go` and add `/usr/local/go/bin` to `PATH`.
- Rust: `rustup` with `RUSTUP_HOME`/`CARGO_HOME` under `/opt` (or per user under `/data`).
- `cmake`, `gdb`, database clients: add to the `apt-get install` line.

Change the image through a pull request: an agent runs `piweb-propose start <topic>`, edits
`images/agent-coder/` (affects every coder) or `agents/<name>/` (that agent only), then
`piweb-propose submit`. Nothing takes effect until the owner merges and runs `scripts/deploy`.

## Build and test
`scripts/build` builds it after the base. Test record: `TESTING.md`.
