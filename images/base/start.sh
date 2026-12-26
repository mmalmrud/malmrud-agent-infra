#!/usr/bin/env bash
set -euo pipefail

PIWEB_DIR=/usr/local/lib/node_modules/@jmfederico/pi-web
SOCK="${PI_WEB_SESSIOND_SOCKET:-$PI_WEB_DATA_DIR/sessiond.sock}"

mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$PI_WEB_DATA_DIR" "$PI_CODING_AGENT_DIR" \
         "$HOME/.ssh" /workspace/.agent
chmod 700 "$HOME/.ssh"

# SSH identity: generated once, persisted with the data volume.
if [ ! -f "$HOME/.ssh/id_ed25519" ]; then
  ssh-keygen -q -t ed25519 -N "" -C "agent-${AGENT_NAME:-unknown}" -f "$HOME/.ssh/id_ed25519"
fi
if [ ! -f "$HOME/.ssh/id_ed25519.pub" ]; then
  ssh-keygen -y -f "$HOME/.ssh/id_ed25519" > "$HOME/.ssh/id_ed25519.pub"
fi
cp "$HOME/.ssh/id_ed25519.pub" /workspace/.agent/ssh.pub

# Global instructions: copied on EVERY start (not only first boot) so that
# updating the image propagates new shared instructions to existing agents.
# A type-specific file (/opt/piweb/AGENTS.type.md), if the type image ships one,
# is appended after the shared base, then the per-agent one (/opt/piweb/AGENTS.agent.md).
cp /opt/piweb/AGENTS.md "$PI_CODING_AGENT_DIR/AGENTS.md"
if [ -f /opt/piweb/AGENTS.type.md ]; then
  { echo; cat /opt/piweb/AGENTS.type.md; } >> "$PI_CODING_AGENT_DIR/AGENTS.md"
fi
if [ -f /opt/piweb/AGENTS.agent.md ]; then
  { echo; cat /opt/piweb/AGENTS.agent.md; } >> "$PI_CODING_AGENT_DIR/AGENTS.md"
fi

# Pi model/provider config: runtime <- base (/opt/piweb/pi) <- type (/opt/piweb/pi.type) <- agent (/opt/piweb/pi.agent),
# repo keys win, runtime-only keys survive. auth.json is never touched.
# shellcheck source=pi-merge.sh disable=SC1091
source /usr/local/lib/piweb/pi-merge.sh
merge_pi_config /opt/piweb/pi /opt/piweb/pi.type "$PI_CODING_AGENT_DIR" /opt/piweb/pi.agent

# Skills: base, then type, then agent; later layers win (see images/README.md).
# shellcheck source=skills-sync.sh disable=SC1091
source /usr/local/lib/piweb/skills-sync.sh
sync_skills "$PI_CODING_AGENT_DIR/skills" /opt/piweb/skills /opt/piweb/skills.type /opt/piweb/skills.agent

# Default git identity, only where none is configured (agents only, not the gateway).
if [ -n "${AGENT_NAME:-}" ]; then
  git -C / config --get user.name >/dev/null \
    || git config --global user.name "$AGENT_NAME (piweb agent)"
  git -C / config --get user.email >/dev/null \
    || git config --global user.email "$AGENT_NAME@users.noreply.github.com"
fi

# Register /workspace as a pi-web project on first boot (sub-sessions only work inside a project).
# Only when projects.json does not exist, so a project the user removes stays removed.
PROJECTS="${PI_WEB_PROJECTS_FILE:-$PI_WEB_DATA_DIR/projects.json}"
if [ -n "${AGENT_NAME:-}" ] && [ ! -e "$PROJECTS" ]; then
  jq -n --arg id "$(cat /proc/sys/kernel/random/uuid)" --arg at "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" \
    '{projects: [{id: $id, name: "workspace", path: "/workspace", createdAt: $at}]}' > "$PROJECTS.tmp"
  mv "$PROJECTS.tmp" "$PROJECTS"
fi

STOPPING=0
SESSIOND_PID=""
SERVER_PID=""
term() {
  STOPPING=1
  # shellcheck disable=SC2086
  kill -TERM $SESSIOND_PID $SERVER_PID 2>/dev/null || true
}
trap term TERM INT

rm -f "$SOCK"
node "$PIWEB_DIR/dist/server/sessiond.js" &
SESSIOND_PID=$!

for _ in $(seq 1 60); do
  [ "$STOPPING" -eq 1 ] && { wait || true; exit 0; }
  [ -S "$SOCK" ] && break
  kill -0 "$SESSIOND_PID" 2>/dev/null || { echo "sessiond exited during startup" >&2; exit 1; }
  sleep 0.5
done
[ "$STOPPING" -eq 1 ] && { wait || true; exit 0; }
[ -S "$SOCK" ] || { echo "sessiond socket $SOCK did not appear" >&2; kill "$SESSIOND_PID" 2>/dev/null || true; exit 1; }

node "$PIWEB_DIR/dist/server/index.js" &
SERVER_PID=$!

# Exit non-zero as soon as either process dies (zero on a requested stop).
wait -n || true
if [ "$STOPPING" -eq 1 ]; then
  wait || true
  exit 0
fi
echo "a pi-web process exited; shutting down" >&2
term
wait || true
exit 1
