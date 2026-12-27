#!/usr/bin/env bash
# CRUD test for new-agent / list-agents / update-agent / remove-agent against a temp copy of the
# repo, with --no-up and a temp data root. No docker, no root needed.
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
cp -r "$here/scripts" "$here/images" "$here/agents.yaml" "$here/agents" "$here/config" "$r/" 2>/dev/null || true
export AGENTS_ROOT="$t/data" PIWEB_TAG=test
# Fake docker, so the test never reaches a real daemon (compose.yaml names the live "piweb" project).
# It logs every call; net-crud-a "exists" with the gateway and proxy attached.
mkdir -p "$t/bin"
cat > "$t/bin/docker" <<'EOF'
#!/bin/sh
echo "$*" >> "$DOCKER_LOG"
case "$*" in
  "compose ps -q --status running gateway") echo g1 ;;
  "compose ps -aq llm-proxy") echo p1 ;;
  "network inspect -f "*net-crud-a) echo "piweb-gateway piweb-llm-proxy " ;;
esac
EOF
chmod +x "$t/bin/docker"
export PATH="$t/bin:$PATH" DOCKER_LOG="$t/docker.log"
unset PIWEB_GATEWAY_BIND PIWEB_GATEWAY_TLS
unset AGENTS_YAML COMPOSE_FILE SECRETS_DIR
cd "$r"
mkdir -p images/agent-other; cp images/agent-example/Dockerfile images/agent-other/Dockerfile
s() { local c="$1"; shift; scripts/"$c" "$@"; }
yget() { yq -r "$1" agents.yaml; }

s new-agent crud-a agent-example --mem 2g --cpus 1 --no-up >/dev/null 2>&1
ok_if "create: in agents.yaml"   test "$(yget '.agents[] | select(.name=="crud-a") | .mem_limit')" = 2g
ok_if "create: secrets file"     test -f secrets/crud-a.env
ok_if "create: data dirs"        test -d "$t/data/crud-a/workspace"
ok_if "create: compose service"  grep -q 'piweb-crud-a:' compose.yaml
ok_if "create: duplicate fails"  bash -c '! scripts/new-agent crud-a agent-example --no-up >/dev/null 2>&1'

out="$(s list-agents)"
ok_if "list: table has agent"    grep -Eq '^crud-a +agent-example +agent-example +172\.30\.[0-9]+\.10 +2g +1 +0 +' <<<"$out"
ok_if "list: header"             grep -q '^NAME' <<<"$out"
ok_if "list: json valid"         bash -c 'scripts/list-agents --json | jq -e ".[] | select(.name==\"crud-a\") | .lan_grants == 0" >/dev/null'
ok_if "list: bad flag"           bash -c '! scripts/list-agents --bogus >/dev/null 2>&1'

ip_before="$(yget '.agents[] | select(.name=="crud-a") | .ip')"
sub_before="$(yget '.agents[] | select(.name=="crud-a") | .subnet')"
s update-agent crud-a --mem 3g --cpus 1.5 --type agent-other --no-up >/dev/null 2>&1
ok_if "update: mem"              test "$(yget '.agents[] | select(.name=="crud-a") | .mem_limit')" = 3g
ok_if "update: cpus"             test "$(yget '.agents[] | select(.name=="crud-a") | .cpus')" = 1.5
ok_if "update: type"             test "$(yget '.agents[] | select(.name=="crud-a") | .type')" = agent-other
ok_if "update: ip unchanged"     test "$(yget '.agents[] | select(.name=="crud-a") | .ip')" = "$ip_before"
ok_if "update: subnet unchanged" test "$(yget '.agents[] | select(.name=="crud-a") | .subnet')" = "$sub_before"
ok_if "update: compose mem"      grep -q 'mem_limit: 3g' compose.yaml

cp agents.yaml "$t/before.yaml"
ok_if "update: bad type fails"   bash -c '! scripts/update-agent crud-a --type nope --no-up >/dev/null 2>&1'
ok_if "update: bad mem fails"    bash -c '! scripts/update-agent crud-a --mem lots --no-up >/dev/null 2>&1'
ok_if "update: unknown agent"    bash -c '! scripts/update-agent ghost --mem 1g --no-up >/dev/null 2>&1'
ok_if "update: nothing to do"    bash -c '! scripts/update-agent crud-a --no-up >/dev/null 2>&1'
ok_if "update: yaml untouched"   cmp -s agents.yaml "$t/before.yaml"

# rollback: overlay Dockerfile whose FROM does not match the new type
mkdir -p agents/crud-a
printf '%s\n' 'FROM piweb/agent-other:${PIWEB_TAG}' > agents/crud-a/Dockerfile
ok_if "update: overlay mismatch fails" bash -c '! scripts/update-agent crud-a --type agent-example --mem 9g --no-up >/dev/null 2>&1'
ok_if "update: rolled back"      cmp -s agents.yaml "$t/before.yaml"
rm -rf agents/crud-a

: > "$DOCKER_LOG"
s remove-agent crud-a >/dev/null 2>&1
# shellcheck disable=SC2329 # invoked through ok_if
logged() { grep -qxF -- "$1" "$DOCKER_LOG"; }
ok_if "remove: container"           logged "compose rm -sf piweb-crud-a"
ok_if "remove: gateway recreated"   logged "compose up -d --no-deps gateway"
ok_if "remove: stopped proxy stays stopped" logged "compose up --no-start --no-deps llm-proxy"
ok_if "remove: gateway disconnected" logged "network disconnect -f net-crud-a piweb-gateway"
ok_if "remove: proxy disconnected"  logged "network disconnect -f net-crud-a piweb-llm-proxy"
ok_if "remove: network removed"     logged "network rm net-crud-a"
ok_if "remove: gone from yaml"   test "$(yget '[.agents[] | select(.name=="crud-a")] | length')" = 0
ok_if "remove: compose updated"  bash -c '! grep -q piweb-crud-a compose.yaml'
ok_if "remove: data kept"        test -d "$t/data/crud-a/workspace"
ok_if "remove: secrets kept"     test -f secrets/crud-a.env
ok_if "remove: twice fails"      bash -c '! scripts/remove-agent crud-a >/dev/null 2>&1'
s new-agent crud-b agent-example --no-up >/dev/null 2>&1
echo crud-b | s remove-agent crud-b --purge-data >/dev/null 2>&1
ok_if "purge: data removed"      test ! -e "$t/data/crud-b"
ok_if "purge: secrets removed"   test ! -e secrets/crud-b.env

# gateway URL printed by new-agent
url() { s new-agent "$1" agent-example --no-up 2>/dev/null | sed -n 's/^  Gateway UI: //p'; }
yq -i '.gateway.bind = "127.0.0.1:8504"' agents.yaml
rm -f .env
ok_if "url: https by default"    test "$(url url-a)" = https://127.0.0.1:8504
printf '%s\n' 'PIWEB_GATEWAY_BIND="192.0.2.5:8443"' 'PIWEB_GATEWAY_TLS=off # terminator' > .env
ok_if "url: .env bind, tls off"  test "$(url url-b)" = http://192.0.2.5:8443
ok_if "url: shell env wins"      test "$(PIWEB_GATEWAY_BIND=192.0.2.6:1 PIWEB_GATEWAY_TLS=internal url url-c)" = https://192.0.2.6:1
echo 'PIWEB_GATEWAY_BIND=0.0.0.0:8504' > .env
ok_if "url: all interfaces"      test "$(url url-d)" = "https://<this host's address>:8504"

# AGENTS_ROOT from .env alone: the data dirs are made there
printf '%s\n' "AGENTS_ROOT=$t/envroot" > .env
env -u AGENTS_ROOT scripts/new-agent env-a agent-example --no-up >/dev/null 2>&1
ok_if "create: AGENTS_ROOT from .env" test -d "$t/envroot/env-a/workspace"
echo env-a | env -u AGENTS_ROOT scripts/remove-agent env-a --purge-data >/dev/null 2>&1
ok_if "purge: AGENTS_ROOT from .env" test ! -e "$t/envroot/env-a"

exit "$fail"
