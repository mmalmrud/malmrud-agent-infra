# shellcheck shell=bash
# Shared helpers for fleet scripts (sourced, not executed). Owned by pair fleet.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGENTS_YAML="${AGENTS_YAML:-$ROOT/agents.yaml}"
COMPOSE_FILE="${COMPOSE_FILE:-$ROOT/compose.yaml}"
SECRETS_DIR="${SECRETS_DIR:-$ROOT/secrets}"
# Host data root; each agent gets $AGENTS_ROOT/<name>/{workspace,data}.
AGENTS_ROOT="${AGENTS_ROOT:-/srv/agents}"
PIWEB_TAG="${PIWEB_TAG:-$(date +%Y-%m)}"
export AGENTS_ROOT PIWEB_TAG

# Env var name inside secrets/<name>.env (may be renamed later).
export API_KEY_VAR="ANTHROPIC_API_KEY"

# Pin PIWEB_TAG for plain `docker compose` use: write .env (compose reads it) unless
# $1 = force or it has no PIWEB_TAG yet. An exported PIWEB_TAG still overrides at runtime.
pin_tag() {
  local envf="$ROOT/.env"
  if [[ "${1:-}" == force ]] || ! grep -qs '^PIWEB_TAG=' "$envf"; then
    { grep -vs '^PIWEB_TAG=' "$envf" || true; echo "PIWEB_TAG=$PIWEB_TAG"; } > "$envf.tmp"
    mv "$envf.tmp" "$envf"
  fi
}

die()  { echo "error: $*" >&2; exit 1; }
warn() { echo "warning: $*" >&2; }
info() { echo "$*"; }

require_yq() {
  command -v yq >/dev/null 2>&1 || die "yq (mikefarah, v4) is required"
  yq --version 2>&1 | grep -q 'version v\?4' || die "yq v4 (mikefarah) is required"
}

have_docker() { command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; }

validate_name() {
  [[ "$1" =~ ^[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?$ ]] \
    || die "invalid name '$1' (use [a-z0-9-], 1-40 chars, no leading/trailing dash)"
}

agent_exists() {
  [[ "$(NAME="$1" yq '[.agents[] | select(.name == strenv(NAME))] | length' "$AGENTS_YAML")" != "0" ]]
}

run_firewall_apply() {
  if [[ -x "$ROOT/scripts/firewall-apply" ]]; then
    "$ROOT/scripts/firewall-apply" || warn "firewall-apply failed; re-run it manually"
  else
    warn "scripts/firewall-apply not found; skipping firewall update"
  fi
}

# check_overlay_from DOCKERFILE TYPE: the first FROM must be `FROM piweb/<type>:${PIWEB_TAG}`.
check_overlay_from() {
  local first
  first="$(grep -iE -m1 '^[[:space:]]*FROM[[:space:]]' "$1" || true)"
  # shellcheck disable=SC2016
  [[ "$first" =~ ^[Ff][Rr][Oo][Mm][[:space:]]+piweb/$2:\$\{PIWEB_TAG\}([[:space:]]+[Aa][Ss][[:space:]]+[A-Za-z0-9_.-]+)?[[:space:]]*$ ]] \
    || die "$1: first FROM must be 'FROM piweb/$2:\${PIWEB_TAG}' (got: ${first:-none})"
}
