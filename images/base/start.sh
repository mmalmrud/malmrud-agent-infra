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
cp "$HOME/.ssh/id_ed25519.pub" /workspace/.agent/ssh.pub

# Global instructions: copied on EVERY start (not only first boot) so that
# updating the image propagates new shared instructions to existing agents.
# A type-specific file (/opt/piweb/AGENTS.type.md), if the type image ships one,
# is appended after the shared base.
cp /opt/piweb/AGENTS.md "$PI_CODING_AGENT_DIR/AGENTS.md"
if [ -f /opt/piweb/AGENTS.type.md ]; then
  { echo; cat /opt/piweb/AGENTS.type.md; } >> "$PI_CODING_AGENT_DIR/AGENTS.md"
fi

rm -f "$SOCK"
node "$PIWEB_DIR/dist/server/sessiond.js" &
SESSIOND_PID=$!

for _ in $(seq 1 60); do
  [ -S "$SOCK" ] && break
  kill -0 "$SESSIOND_PID" 2>/dev/null || { echo "sessiond exited during startup" >&2; exit 1; }
  sleep 0.5
done
[ -S "$SOCK" ] || { echo "sessiond socket $SOCK did not appear" >&2; kill "$SESSIOND_PID" 2>/dev/null || true; exit 1; }

node "$PIWEB_DIR/dist/server/index.js" &
SERVER_PID=$!

term() { kill -TERM "$SESSIOND_PID" "$SERVER_PID" 2>/dev/null || true; }
trap term TERM INT

# Exit non-zero as soon as either process dies.
wait -n || true
echo "a pi-web process exited; shutting down" >&2
term
wait || true
exit 1
