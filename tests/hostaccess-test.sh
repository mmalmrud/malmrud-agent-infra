#!/usr/bin/env bash
# PI_WEB_HOST_ACCESS in the generated compose.yaml (gateway and agents), against a temp copy of
# the repo. No root needed; the `docker compose config` checks are skipped without docker.
# shellcheck disable=SC2016
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail=0
ok_if() { # ok_if <label> <condition-command...>
  local label="$1"; shift
  if "$@"; then echo "ok   $label"; else echo "FAIL $label"; fail=1; fi
}

r="$t/repo"; mkdir -p "$r" "$t/data"
cp -r "$here/scripts" "$here/images" "$here/config" "$r/"
export AGENTS_ROOT="$t/data" PIWEB_TAG=test
unset AGENTS_YAML COMPOSE_FILE SECRETS_DIR
cd "$r"

# base_yaml [gateway-hostnames-yaml-line]
base_yaml() {
  cat > agents.yaml <<Y
gateway:
  bind: 127.0.0.1:8504
${1:-}
agents:
  - {name: one, type: agent-example, subnet: 172.30.1.0/24, ip: 172.30.1.10, mem_limit: 1g, cpus: 1, lan_grants: []}
  - {name: two-b, type: agent-example, subnet: 172.30.2.0/24, ip: 172.30.2.10, mem_limit: 1g, cpus: 1, lan_grants: []}
Y
}
policy() { yq -r ".services.\"$1\".environment.PI_WEB_HOST_ACCESS" compose.yaml; }
gen() { scripts/gen-compose >/dev/null 2>&1; }
restricted() { echo "{\"mode\":\"restricted\",\"hosts\":[$1]}"; }

base_yaml; ok_if "default: generates" gen
ok_if "default: gateway list empty" test "$(policy gateway)" = "$(restricted '')"
ok_if "agent one: own name"         test "$(policy piweb-one)" = "$(restricted '"piweb-one"')"
ok_if "agent two-b: own name"       test "$(policy piweb-two-b)" = "$(restricted '"piweb-two-b"')"
ok_if "agent: name env kept"        test "$(yq -r '.services."piweb-one".environment.AGENT_NAME' compose.yaml)" = one
ok_if "gateway: no AGENT_NAME"      test "$(yq -r '.services.gateway.environment.AGENT_NAME' compose.yaml)" = null

base_yaml '  hostnames: []'; ok_if "empty list: generates" gen
ok_if "empty list: gateway"         test "$(policy gateway)" = "$(restricted '')"

base_yaml '  hostnames: [pi.lan, vm.tail-1.ts.net, .example.com, pihost]'
ok_if "names: generates" gen
want="$(restricted '"pi.lan","vm.tail-1.ts.net",".example.com","pihost"')"
ok_if "names: gateway"              test "$(policy gateway)" = "$want"
ok_if "names: agents unaffected"    test "$(policy piweb-one)" = "$(restricted '"piweb-one"')"
ok_if "names: valid JSON"           bash -c 'jq -e ".mode == \"restricted\" and (.hosts | length) == 4" <<<"$1" >/dev/null' _ "$(policy gateway)"

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  mkdir -p secrets; : > secrets/one.env; : > secrets/two-b.env
  cfg="$(docker compose -f compose.yaml config --format json)"
  ok_if "compose config: gateway JSON" test "$(jq -c '.services.gateway.environment.PI_WEB_HOST_ACCESS | fromjson' <<<"$cfg")" = "$want"
  ok_if "compose config: agent JSON"   test "$(jq -c '.services."piweb-one".environment.PI_WEB_HOST_ACCESS | fromjson' <<<"$cfg")" = "$(restricted '"piweb-one"')"
else
  echo "skip compose config (no docker)"
fi

base_yaml; gen; cp compose.yaml "$t/good.yaml"
# bad <label> <gateway.hostnames value>
bad() {
  base_yaml "  hostnames: $2"
  ok_if "reject: $1" bash -c '! scripts/gen-compose >/dev/null 2>&1'
}
bad "URL"              '["http://pi.lan"]'
bad "host:port"        '["pi.lan:8504"]'
bad "path"             '["pi.lan/x"]'
bad "wildcard"         '["*.lan"]'
bad "space"            '["pi lan"]'
bad "empty string"     '[""]'
bad "only a dot"       '["."]'
bad "bad label"        '["-pi.lan"]'
bad "quote injection"  "['a\",\"evil.example']"
bad "single quote"     "[\"a'b\"]"
bad "dollar"           '["$HOME"]'
bad "newline"          '["pi.lan\nevil"]'
bad "number"           '[123]'
bad "null entry"       '[null]'
bad "scalar"           'pi.lan'
bad "map"              '{a: pi.lan}'
ok_if "reject: compose.yaml left untouched" cmp -s compose.yaml "$t/good.yaml"

# gateway.hostnames survives the fleet scripts that rewrite agents.yaml
base_yaml '  hostnames: [pi.lan]'
scripts/new-agent three agent-example --no-up >/dev/null 2>&1
ok_if "new-agent: keeps hostnames"  test "$(policy gateway)" = "$(restricted '"pi.lan"')"
ok_if "new-agent: agent policy"     test "$(policy piweb-three)" = "$(restricted '"piweb-three"')"

exit "$fail"
