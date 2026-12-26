#!/usr/bin/env bash
# Credential proxy: generated compose/firewall, plus the proxy image against a stub upstream.
# Uses dummy credentials and test-llmproxy-* docker resources only; no root, no internet calls
# (the docker network is --internal). Docker parts are skipped without docker.
# shellcheck disable=SC2016,SC2329
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
p="test-llmproxy"
t="$(mktemp -d)"
have_docker=0
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then have_docker=1; fi
cleanup() {
  if [[ $have_docker -eq 1 ]]; then
    docker rm -f "$p-stub" "$p-proxy" "$p-client" >/dev/null 2>&1 || true
    docker network rm "$p-net" >/dev/null 2>&1 || true
    docker image rm "$p-img" >/dev/null 2>&1 || true
  fi
  rm -rf "$t"
}
trap cleanup EXIT
fail=0
ok_if() { # ok_if <label> <condition-command...>
  local label="$1"; shift
  if "$@"; then echo "ok   $label"; else echo "FAIL $label"; fail=1; fi
}
eq() { [[ "$1" == "$2" ]] || { echo "     got '$1', want '$2'"; return 1; }; }
has() { grep -qF -- "$2" <<<"$1"; }
hasnt() { ! grep -qF -- "$2" <<<"$1"; }

# --- generated compose and firewall rules
r="$t/repo"; mkdir -p "$r/secrets" "$t/data"
cp -r "$here/scripts" "$here/images" "$here/config" "$r/"
export AGENTS_ROOT="$t/data" PIWEB_TAG=test
unset AGENTS_YAML COMPOSE_FILE SECRETS_DIR
cd "$r"
cat > agents.yaml <<Y
gateway:
  bind: 127.0.0.1:8504
agents:
  - {name: one, type: agent-example, subnet: 172.30.1.0/24, ip: 172.30.1.10, mem_limit: 1g, cpus: 1, lan_grants: []}
  - {name: two, type: agent-example, subnet: 172.30.2.0/24, ip: 172.30.2.10, mem_limit: 1g, cpus: 1, lan_grants: []}
Y
# a credential still left in an agent env file must be masked
echo 'ANTHROPIC_API_KEY=sk-ant-api03-dummy-leftover' > secrets/one.env
echo 'ANTHROPIC_OAUTH_TOKEN=sk-ant-oat01-dummy-leftover' > secrets/two.env
echo 'ANTHROPIC_OAUTH_TOKEN=sk-ant-oat01-dummy-real' > secrets/llm-proxy.env
q() { yq -r "$1" compose.yaml; }
ok_if "oauth: generates" scripts/gen-compose
ok_if "agent: base url"        eq "$(q '.services."piweb-one".environment.ANTHROPIC_BASE_URL')" http://llm-proxy:8080
ok_if "agent: oauth placeholder" eq "$(q '.services."piweb-one".environment.ANTHROPIC_OAUTH_TOKEN')" sk-ant-oat01-piweb-placeholder
ok_if "agent: api key blanked" eq "$(q '.services."piweb-one".environment.ANTHROPIC_API_KEY')" ""
ok_if "agent: auth token blanked" eq "$(q '.services."piweb-one".environment.ANTHROPIC_AUTH_TOKEN')" ""
ok_if "agent: keeps own env file" eq "$(q '.services."piweb-one".env_file[0]')" secrets/one.env
ok_if "agent: models.json mounted" has "$(q '.services."piweb-one".volumes[]')" pi-models.json:/opt/piweb/pi/models.json:ro
ok_if "gateway: no credential env" eq "$(q '.services.gateway.environment.ANTHROPIC_OAUTH_TOKEN')" null
ok_if "proxy: env file"        eq "$(q '.services."llm-proxy".env_file[0].path')" secrets/llm-proxy.env
ok_if "proxy: no ports"        eq "$(q '.services."llm-proxy".ports')" null
ok_if "proxy: restart"         eq "$(q '.services."llm-proxy".restart')" unless-stopped
ok_if "proxy: .3 on net-gateway" eq "$(q '.services."llm-proxy".networks."net-gateway".ipv4_address')" 172.30.0.3
ok_if "proxy: .3 on net-one"   eq "$(q '.services."llm-proxy".networks."net-one".ipv4_address')" 172.30.1.3
ok_if "proxy: .3 on net-two"   eq "$(q '.services."llm-proxy".networks."net-two".ipv4_address')" 172.30.2.3
if [[ $have_docker -eq 1 ]]; then
  cfg="$(docker compose -f compose.yaml config --format json)"
  for a in one two; do
    env="$(jq -c ".services.\"piweb-$a\".environment" <<<"$cfg")"
    ok_if "compose config $a: no leftover credential in env" hasnt "$env" dummy-leftover
    ok_if "compose config $a: no real credential in env"     hasnt "$env" dummy-real
  done
fi

echo 'ANTHROPIC_API_KEY=sk-ant-api03-dummy-real' > secrets/llm-proxy.env
ok_if "api-key: generates" scripts/gen-compose
ok_if "api-key: placeholder"      eq "$(q '.services."piweb-one".environment.ANTHROPIC_API_KEY')" sk-ant-api03-piweb-placeholder
ok_if "api-key: oauth blanked"    eq "$(q '.services."piweb-one".environment.ANTHROPIC_OAUTH_TOKEN')" ""

fw="$(PIWEB_DNS=192.168.1.1 scripts/firewall-apply --dry-run)"
allow="-A PIWEB-FLEET -s 172.30.1.10 -d 172.30.1.3 -p tcp --dport 8080 -j ACCEPT"
ok_if "firewall: proxy allowed" has "$fw" "$allow"
ok_if "firewall: allow precedes drops" test \
  "$(grep -nF -- "$allow" <<<"$fw" | cut -d: -f1)" -lt \
  "$(grep -nE -m1 -- '-s 172.30.1.10 .*-j DROP' <<<"$fw" | cut -d: -f1)"

[[ $have_docker -eq 1 ]] || { echo "skip image tests (no docker)"; exit $fail; }

# --- the image, against a stub that answers as api.anthropic.com
cd "$t"
flock /tmp/piweb-docker.lock docker build -q -t "$p-img" "$here/images/llm-proxy" >/dev/null
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=api.anthropic.com" \
  -addext "subjectAltName=DNS:api.anthropic.com" -keyout key.pem -out cert.pem 2>/dev/null
cat > stub.js <<'J'
require('https').createServer({ key: require('fs').readFileSync('/s/key.pem'), cert: require('fs').readFileSync('/s/cert.pem') },
  (req, res) => {
    if (req.url.startsWith('/v1/sse')) {
      res.writeHead(200, { 'content-type': 'text/event-stream' });
      res.write('data: first\n\n');
      setTimeout(() => res.end('data: last\n\n'), 4000);
      return;
    }
    res.writeHead(200, { 'content-type': 'application/json', 'set-cookie': 'x=1' });
    res.end(JSON.stringify({ url: req.url, sni: req.socket.servername, headers: req.headers }));
  }).listen(443);
J
chmod 755 "$t"; chmod 644 key.pem cert.pem stub.js
docker network create --internal "$p-net" >/dev/null
docker run -d --name $p-stub --user 0 --network "$p-net" --network-alias api.anthropic.com \
  -v "$t:/s:ro" --entrypoint node piweb/base:"${BASE_TAG:-$(docker images piweb/base --format '{{.Tag}}' | head -1)}" /s/stub.js >/dev/null
client_img="$(docker inspect "$p-stub" --format '{{.Config.Image}}')"
docker run -d --name $p-client --network "$p-net" --entrypoint sleep "$client_img" 600 >/dev/null

start_proxy() { # start_proxy <ca: trust|system> <docker run args...>
  local ca="$1"; shift
  local vol=()
  [[ "$ca" != trust ]] || vol=(-v "$t/cert.pem:/etc/ssl/certs/ca-certificates.crt:ro")
  docker rm -f "$p-proxy" >/dev/null 2>&1 || true
  docker run -d --name $p-proxy --network "$p-net" --network-alias llm-proxy --read-only --tmpfs /tmp \
    --cap-drop ALL --security-opt no-new-privileges:true "${vol[@]}" "$@" $p-img >/dev/null
  for _ in $(seq 1 30); do
    if docker exec "$p-client" curl -s -o /dev/null http://llm-proxy:8080/ 2>/dev/null; then return 0; fi
    sleep 0.3
  done
}
c() { docker exec "$p-client" curl -s -m 20 "$@"; }
code() { c -o /dev/null -w '%{http_code}' "$@"; }
client_headers=(-H 'Authorization: Bearer sk-ant-oat01-piweb-placeholder' -H 'x-api-key: client-key'
  -H 'Cookie: a=b' -H 'anthropic-beta: oauth-2025-04-20' -H 'content-type: application/json')
URL=http://llm-proxy:8080

for mode in oauth api-key; do
  if [[ $mode == oauth ]]; then
    start_proxy trust -e ANTHROPIC_OAUTH_TOKEN=sk-ant-oat01-dummy-real
  else
    start_proxy trust -e ANTHROPIC_API_KEY=sk-ant-api03-dummy-real
  fi
  body="$(c "${client_headers[@]}" -d '{}' "$URL/v1/messages?beta=true")"
  h() { jq -r ".headers[\"$1\"] // \"none\"" <<<"$body"; }
  if [[ $mode == oauth ]]; then
    ok_if "$mode: real bearer injected" eq "$(h authorization)" "Bearer sk-ant-oat01-dummy-real"
    ok_if "$mode: x-api-key dropped"    eq "$(h x-api-key)" none
  else
    ok_if "$mode: real key injected"    eq "$(h x-api-key)" sk-ant-api03-dummy-real
    ok_if "$mode: authorization dropped" eq "$(h authorization)" none
  fi
  ok_if "$mode: placeholder not forwarded" hasnt "$body" piweb-placeholder
  ok_if "$mode: client key not forwarded"  hasnt "$body" client-key
  ok_if "$mode: cookie dropped"       eq "$(h cookie)" none
  ok_if "$mode: beta header kept"     eq "$(h anthropic-beta)" oauth-2025-04-20
  ok_if "$mode: Host"                 eq "$(h host)" api.anthropic.com
  ok_if "$mode: SNI"                  eq "$(jq -r .sni <<<"$body")" api.anthropic.com
  ok_if "$mode: path and query kept"  eq "$(jq -r .url <<<"$body")" "/v1/messages?beta=true"
  resp="$(c -i "$URL/v1/models")"
  ok_if "$mode: no credential in response headers" hasnt "$(sed '/^\r$/q' <<<"$resp")" dummy-real
  ok_if "$mode: Set-Cookie hidden"    hasnt "${resp,,}" "set-cookie:"
done

ok_if "reject: other Host"        eq "$(code -H 'Host: evil.example' $URL/v1/models)" 403
ok_if "reject: absolute URI"      eq "$(code -x $URL http://evil.example/v1/models)" 403
ok_if "reject: path outside /v1/" eq "$(code $URL/api/oauth/claude_cli/create_api_key)" 404
ok_if "reject: dot segments"      eq "$(code --path-as-is $URL/v1/../api/x)" 404
ok_if "reject: encoded dots"      eq "$(code --path-as-is $URL/v1/%2e%2e/api/x)" 404
ok_if "reject: traversal into v1" eq "$(code --path-as-is $URL/api/x/../../v1/models)" 404
ok_if "reject: double slash"      eq "$(code --path-as-is $URL//v1/models)" 404
ok_if "healthz not for clients"   eq "$(code -H 'Host: x' $URL/healthz) $(code $URL/healthz)" "403 404"

sse="$(docker exec "$p-client" sh -c "curl -sN -m 2 $URL/v1/sse; true")"
ok_if "sse: first event arrives before the stream ends" eq "$sse" "data: first"
ok_if "sse: whole stream" has "$(c -N $URL/v1/sse)" "data: last"

logs="$(docker logs "$p-proxy" 2>&1)"
ok_if "log: request line"          grep -qE '^[0-9.]+ POST /v1/messages 200 [0-9.]+$' <<<"$logs"
ok_if "log: no query"              hasnt "$logs" beta=true
ok_if "log: no real credential"    hasnt "$logs" dummy-real
ok_if "log: no client credential"  hasnt "$logs" piweb-placeholder
ok_if "runs as non-root"           eq "$(docker exec "$p-proxy" id -u)" 101
ok_if "healthcheck command passes" docker exec "$p-proxy" wget -q -O /dev/null http://127.0.0.1:8081/healthz

start_proxy system -e ANTHROPIC_OAUTH_TOKEN=sk-ant-oat01-dummy-real
ok_if "tls: untrusted upstream certificate refused" eq "$(code $URL/v1/models)" 502

exits_with() { # exits_with <message> <docker run args...>
  local msg="$1" out; shift
  if out="$(docker run --rm --name "$p-proxy" --network none "$@" "$p-img" 2>&1)"; then return 1; fi
  has "$out" "$msg" && hasnt "$out" dummy-real
}
docker rm -f "$p-proxy" >/dev/null
ok_if "refuses: no credential" exits_with "no credential"
ok_if "refuses: both set" exits_with "only one" -e ANTHROPIC_OAUTH_TOKEN=dummy-real -e ANTHROPIC_API_KEY=dummy-real
ok_if "refuses: odd characters" exits_with "unexpected characters" -e 'ANTHROPIC_API_KEY=dummy-real"; x'
exit $fail
