#!/usr/bin/env bash
# Test of the overlay Dockerfile that scripts/build generates (docker is stubbed; needs yq v4).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
mkdir -p "$t/bin" "$t/repo/scripts" "$t/repo/agents/full/pi" "$t/repo/agents/full/skills/s" \
  "$t/repo/agents/bare" "$t/out"
cp "$here/scripts/build" "$here/scripts/lib.sh" "$t/repo/scripts/"
touch "$t/repo/agents/full/AGENTS.md"
cat > "$t/repo/agents.yaml" <<YAML
agents:
  - {name: full, type: agent-x}
  - {name: bare, type: agent-x}
YAML
# Stub docker: keep the Dockerfile of each `build -f FILE -t IMAGE`.
cat > "$t/bin/docker" <<'STUB'
#!/usr/bin/env bash
[[ $1 == build && $2 == -f ]] || exit 0
cp "$3" "$OUT/$(basename "${5%:*}")"
STUB
chmod +x "$t/bin/docker"
OUT="$t/out" PATH="$t/bin:$PATH" AGENTS_YAML="$t/repo/agents.yaml" "$t/repo/scripts/build" >/dev/null

fail=0
eq() { # name file expected
  if [[ "$(cat "$2")" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1:"; cat "$2"; fail=1; fi
}
head=$'# syntax=docker/dockerfile:1\nARG PIWEB_TAG=latest\nFROM piweb/agent-x:${PIWEB_TAG}'
eq "pi, AGENTS.md and skills copied" "$t/out/overlay-full" \
  "$head"$'\nCOPY pi/ /opt/piweb/pi.agent/\nCOPY AGENTS.md /opt/piweb/AGENTS.agent.md\nCOPY skills/ /opt/piweb/skills.agent/'
eq "absent dirs not copied" "$t/out/overlay-bare" "$head"
exit "$fail"
