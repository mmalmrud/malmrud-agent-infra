#!/usr/bin/env bash
# Test how lib.sh resolves PIWEB_TAG: environment, then .env, then the month (build/deploy skip .env),
# and AGENTS_ROOT: environment, then .env, then /srv/agents (in every script).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
mkdir -p "$t/scripts"
cp "$here/scripts/lib.sh" "$t/scripts/"
for s in update-agent build deploy; do
  # shellcheck disable=SC2016
  printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' 'source "$(dirname "$0")/lib.sh"' \
    'bash -c '\''echo "${!SHOW}"'\''' > "$t/scripts/$s"
  chmod +x "$t/scripts/$s"
done

month="$(date +%Y-%m)"
fail=0
eq() { # name expected script [env assignment...]
  local name="$1" want="$2" script="$3" got
  shift 3
  got="$(env -u PIWEB_TAG -u AGENTS_ROOT SHOW="${SHOW:-PIWEB_TAG}" "$@" "$t/scripts/$script")" || got="(exit $?)"
  if [[ "$got" == "$want" ]]; then echo "ok   $name"; else echo "FAIL $name: got '$got', want '$want'"; fail=1; fi
}

eq "no .env: month" "$month" update-agent
printf 'OTHER=1\n' > "$t/.env"
eq ".env without the key: month" "$month" update-agent
# shellcheck disable=SC2016
printf '%s\n' 'OTHER=$(touch '"$t"'/sourced)' 'PIWEB_TAG=2020-01' > "$t/.env"
eq ".env tag used" 2020-01 update-agent
eq "environment beats .env" env-tag update-agent PIWEB_TAG=env-tag
eq "build ignores .env" "$month" build
eq "deploy ignores .env" "$month" deploy
eq "build honours environment" env-tag build PIWEB_TAG=env-tag
printf 'PIWEB_TAG="2020-02"\r\n' > "$t/.env"
eq "quotes and CR stripped" 2020-02 update-agent
printf 'export PIWEB_TAG = 2020-03 # pinned\n' > "$t/.env"
eq "export, spaces and comment" 2020-03 update-agent

SHOW=AGENTS_ROOT
rm "$t/.env"
eq "root: default without .env" /srv/agents update-agent
printf 'PIWEB_TAG=2020-01\n' > "$t/.env"
eq "root: default without the key" /srv/agents update-agent
# shellcheck disable=SC2016
printf '%s\n' 'OTHER=$(touch '"$t"'/sourced)' 'AGENTS_ROOT="/data/agents" # disk' > "$t/.env"
eq "root: .env used" /data/agents update-agent
eq "root: build reads .env" /data/agents build
eq "root: deploy reads .env" /data/agents deploy
eq "root: environment beats .env" /env/agents update-agent AGENTS_ROOT=/env/agents
eq "root: empty environment falls back to .env" /data/agents update-agent AGENTS_ROOT=
[[ ! -e "$t/sourced" ]] || { echo "FAIL .env was sourced"; fail=1; }
exit "$fail"
