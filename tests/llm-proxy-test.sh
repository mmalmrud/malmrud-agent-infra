#!/usr/bin/env bash
# Credential proxy: generated compose/models.json/firewall, plus the proxy image against stub upstreams.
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
printf '%s\n' ANTHROPIC_OAUTH_TOKEN=sk-ant-oat01-dummy-real OPENAI_API_KEY=dummy-real-openai > secrets/llm-proxy.env
q() { yq -r "$1" compose.yaml; }
m() { jq -r "$1" config/llm-proxy/pi-models.json; }
env_of() { q ".services.\"piweb-one\".environment.$1"; }
ok_if "oauth: generates" scripts/gen-compose
ok_if "anthropic: base url"          eq "$(env_of ANTHROPIC_BASE_URL)" http://llm-proxy:8080/anthropic
ok_if "anthropic: oauth placeholder" eq "$(env_of ANTHROPIC_OAUTH_TOKEN)" sk-ant-oat01-piweb-placeholder
ok_if "anthropic: api key blanked"   eq "$(env_of ANTHROPIC_API_KEY)" ""
ok_if "anthropic: auth token blanked" eq "$(env_of ANTHROPIC_AUTH_TOKEN)" ""
ok_if "openai: placeholder"          eq "$(env_of OPENAI_API_KEY)" piweb-placeholder
ok_if "unconfigured: no placeholder" eq "$(env_of OPENROUTER_API_KEY)" null
ok_if "models: anthropic route"      eq "$(m .providers.anthropic.baseUrl)" http://llm-proxy:8080/anthropic
ok_if "models: anthropic compat"     eq "$(m .providers.anthropic.compat.supportsMessageThreads)" true
ok_if "models: openai route"         eq "$(m .providers.openai.baseUrl)" http://llm-proxy:8080/openai
ok_if "models: only configured"      eq "$(jq -rc '.providers|keys' config/llm-proxy/pi-models.json)" '["anthropic","openai"]'
ok_if "models: no credential"        hasnt "$(cat config/llm-proxy/pi-models.json)" dummy
ok_if "agent: keeps own env file"    eq "$(q '.services."piweb-one".env_file[0]')" secrets/one.env
ok_if "agent: models.json mounted"   has "$(q '.services."piweb-one".volumes[]')" config/llm-proxy/pi-models.json:/opt/piweb/pi/models.json:ro
ok_if "gateway: no credential env"   eq "$(q '.services.gateway.environment.ANTHROPIC_OAUTH_TOKEN')" null
ok_if "proxy: env file"        eq "$(q '.services."llm-proxy".env_file[0].path')" secrets/llm-proxy.env
ok_if "proxy: table mounted"   has "$(q '.services."llm-proxy".volumes[]')" providers.conf:/etc/llm-proxy/providers.conf:ro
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
ok_if "api-key: placeholder"      eq "$(env_of ANTHROPIC_API_KEY)" sk-ant-api03-piweb-placeholder
ok_if "api-key: oauth blanked"    eq "$(env_of ANTHROPIC_OAUTH_TOKEN)" ""
ok_if "api-key: openai gone"      eq "$(env_of OPENAI_API_KEY)" null

# a provider other than anthropic only; an existing config/pi/models.json is merged
echo 'OPENROUTER_API_KEY=dummy-real' > secrets/llm-proxy.env
echo 'GROQ_API_KEY=dummy-leftover' > secrets/two.env
echo '{"providers":{"ollama":{"api":"openai-completions","models":[{"id":"m1"}]}}}' > config/pi/models.json
sed -i 's/^#ollama/ollama/' config/llm-proxy/providers.conf
warnings="$(scripts/gen-compose 2>&1)"
ok_if "other: no anthropic env"       eq "$(env_of ANTHROPIC_BASE_URL)" null
ok_if "other: warns default provider" has "$warnings" "provider 'anthropic' has no credential"
ok_if "other: warns agent-held key"   has "$warnings" "secrets/two.env sets GROQ_API_KEY"
ok_if "other: openrouter route"       eq "$(m .providers.openrouter.baseUrl)" http://llm-proxy:8080/openrouter
ok_if "local: route and dummy key"    eq "$(m '.providers.ollama | .baseUrl + " " + .apiKey')" "http://llm-proxy:8080/ollama piweb-none"
ok_if "local: repo models kept"       eq "$(m .providers.ollama.models[0].id)" m1
rm config/pi/models.json
cp "$here/config/llm-proxy/providers.conf" config/llm-proxy/providers.conf
echo 'ANTHROPIC_OAUTH_TOKEN=sk-ant-oat01-dummy-real' > secrets/llm-proxy.env
scripts/gen-compose >/dev/null 2>&1

fw="$(PIWEB_DNS=192.168.1.1 scripts/firewall-apply --dry-run)"
allow="-A PIWEB-FLEET -s 172.30.1.10 -d 172.30.1.3 -p tcp --dport 8080 -j ACCEPT"
ok_if "firewall: proxy allowed" has "$fw" "$allow"
ok_if "firewall: allow precedes drops" test \
  "$(grep -nF -- "$allow" <<<"$fw" | cut -d: -f1)" -lt \
  "$(grep -nE -m1 -- '-s 172.30.1.10 .*-j DROP' <<<"$fw" | cut -d: -f1)"

[[ $have_docker -eq 1 ]] || { echo "skip image tests (no docker)"; exit $fail; }

# --- the image, against a stub that answers as the upstreams (TLS) and as a local server
cd "$t"
flock /tmp/piweb-docker.lock docker build -q -t "$p-img" "$here/images/llm-proxy" >/dev/null
hosts=(api.anthropic.com api.openai.com openrouter.ai fal.run)
san="$(printf 'DNS:%s,' "${hosts[@]}")"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=stub" \
  -addext "subjectAltName=${san%,}" -keyout key.pem -out cert.pem 2>/dev/null
cp "$here/config/llm-proxy/providers.conf" providers.conf
echo 'local http://local-llm:11434/v1 none - /chat/' >> providers.conf
cat > stub.js <<'J'
const fs = require('fs');
const answer = (req, res) => {
  if (req.url.startsWith('/v1/sse')) {
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    res.write('data: first\n\n');
    setTimeout(() => res.end('data: last\n\n'), 4000);
    return;
  }
  res.writeHead(200, { 'content-type': 'application/json', 'set-cookie': 'x=1' });
  res.end(JSON.stringify({ url: req.url, sni: req.socket.servername || null, headers: req.headers }));
};
require('https').createServer({ key: fs.readFileSync('/s/key.pem'), cert: fs.readFileSync('/s/cert.pem') }, answer).listen(443);
require('http').createServer(answer).listen(11434);
J
chmod 755 "$t"; chmod 644 key.pem cert.pem stub.js providers.conf
docker network create --internal "$p-net" >/dev/null
aliases=(--network-alias local-llm)
for h in "${hosts[@]}"; do aliases+=(--network-alias "$h"); done
docker run -d --name $p-stub --user 0 --network "$p-net" "${aliases[@]}" \
  -v "$t:/s:ro" --entrypoint node piweb/base:"${BASE_TAG:-$(docker images piweb/base --format '{{.Tag}}' | head -1)}" /s/stub.js >/dev/null
client_img="$(docker inspect "$p-stub" --format '{{.Config.Image}}')"
docker run -d --name $p-client --network "$p-net" --entrypoint sleep "$client_img" 600 >/dev/null

table=(-v "$t/providers.conf:/etc/llm-proxy/providers.conf:ro")
start_proxy() { # start_proxy <ca: trust|system> <docker run args...>
  local ca="$1"; shift
  local vol=()
  [[ "$ca" != trust ]] || vol=(-v "$t/cert.pem:/etc/ssl/certs/ca-certificates.crt:ro")
  docker rm -f "$p-proxy" >/dev/null 2>&1 || true
  docker run -d --name $p-proxy --network "$p-net" --network-alias llm-proxy --read-only --tmpfs /tmp \
    --cap-drop ALL --security-opt no-new-privileges:true "${table[@]}" "${vol[@]}" "$@" $p-img >/dev/null
  for _ in $(seq 1 30); do
    if docker exec "$p-client" curl -s -o /dev/null http://llm-proxy:8080/ 2>/dev/null; then return 0; fi
    sleep 0.3
  done
}
c() { docker exec "$p-client" curl -s -m 20 "$@"; }
code() { c -o /dev/null -w '%{http_code}' "$@"; }
client_headers=(-H 'Authorization: Bearer client-bearer' -H 'x-api-key: client-key'
  -H 'x-goog-api-key: client-goog' -H 'api-key: client-azure' -H 'Cookie: a=b'
  -H 'anthropic-beta: oauth-2025-04-20' -H 'content-type: application/json')
URL=http://llm-proxy:8080
h() { jq -r ".headers[\"$1\"] // \"none\"" <<<"$body"; }
field() { jq -r ".$1" <<<"$body"; }
post() { body="$(c "${client_headers[@]}" -d '{}' "$URL$1")"; }
cred_headers() { echo "$(h authorization)|$(h x-api-key)|$(h x-goog-api-key)|$(h api-key)"; }

for mode in oauth api-key; do
  if [[ $mode == oauth ]]; then
    start_proxy trust -e ANTHROPIC_OAUTH_TOKEN=sk-ant-oat01-dummy-real
    want="Bearer sk-ant-oat01-dummy-real|none|none|none"
  else
    start_proxy trust -e ANTHROPIC_API_KEY=sk-ant-api03-dummy-real
    want="none|sk-ant-api03-dummy-real|none|none"
  fi
  post "/anthropic/v1/messages?beta=true"
  ok_if "anthropic $mode: only the real credential" eq "$(cred_headers)" "$want"
  ok_if "anthropic $mode: cookie dropped"  eq "$(h cookie)" none
  ok_if "anthropic $mode: beta header kept" eq "$(h anthropic-beta)" oauth-2025-04-20
  ok_if "anthropic $mode: Host and SNI"    eq "$(h host) $(field sni)" "api.anthropic.com api.anthropic.com"
  ok_if "anthropic $mode: path and query"  eq "$(field url)" "/v1/messages?beta=true"
  resp="$(c -i "$URL/anthropic/v1/models")"
  ok_if "anthropic $mode: no credential in response headers" hasnt "$(sed '/^\r$/q' <<<"$resp")" dummy-real
  ok_if "anthropic $mode: Set-Cookie hidden" hasnt "${resp,,}" "set-cookie:"
done

start_proxy trust -e ANTHROPIC_OAUTH_TOKEN=sk-ant-oat01-dummy-real -e OPENAI_API_KEY=dummy-real-openai \
  -e OPENROUTER_API_KEY=dummy-real-or -e FAL_KEY=dummy-id:dummy-real-fal
post /openai/responses
ok_if "openai: bearer replaced, rest dropped" eq "$(cred_headers)" "Bearer dummy-real-openai|none|none|none"
ok_if "openai: upstream"       eq "$(field sni) $(field url)" "api.openai.com /v1/responses"
post /fal/fal-ai/flux/dev
ok_if "key auth: Key scheme, client credentials dropped" eq "$(cred_headers)" "Key dummy-id:dummy-real-fal|none|none|none"
ok_if "key auth: upstream" eq "$(field sni) $(field url)" "fal.run /fal-ai/flux/dev"
post /openrouter/chat/completions
ok_if "openrouter: chat path"  eq "$(field sni) $(field url)" "openrouter.ai /api/v1/chat/completions"
body="$(c -H 'Authorization: Bearer piweb-placeholder' "$URL/openrouter/models/user")"
ok_if "openrouter auto: bearer" eq "$(cred_headers)" "Bearer dummy-real-or|none|none|none"
body="$(c -H 'x-api-key: piweb-placeholder' -d '{}' "$URL/openrouter/v1/messages")"
ok_if "openrouter auto: x-api-key, mapped path" eq "$(cred_headers) $(field url)" "none|dummy-real-or|none|none /api/v1/messages"
body="$(c -d '{}' "$URL/openrouter/chat/completions")"
ok_if "openrouter auto: no header, no credential" eq "$(cred_headers)" "none|none|none|none"
post /local/chat/completions
ok_if "local: forwarded without any credential" eq "$(cred_headers) $(field url)" "none|none|none|none /v1/chat/completions"

ok_if "reject: unconfigured provider" eq "$(code "$URL/groq/chat/completions")" 403
ok_if "reject: unknown provider"      eq "$(code "$URL/nope/v1/models")" 403
ok_if "reject: no provider"           eq "$(code "$URL/v1/messages")" 403
ok_if "reject: path not allowed"      eq "$(code "$URL/openai/files")" 404
ok_if "reject: path prefix boundary"  eq "$(code "$URL/openai/responsesX")" 404
ok_if "reject: anthropic other path"  eq "$(code "$URL/anthropic/api/oauth/claude_cli/create_api_key")" 404
ok_if "reject: query credential"      eq "$(code "$URL/openai/models?key=x")" 400
ok_if "reject: other Host"        eq "$(code -H 'Host: evil.example' "$URL/openai/models")" 403
ok_if "reject: absolute URI"      eq "$(code -x $URL http://evil.example/openai/models)" 403
ok_if "reject: dot segments"      eq "$(code --path-as-is "$URL/anthropic/v1/../api/x")" 404
ok_if "reject: encoded dots"      eq "$(code --path-as-is "$URL/anthropic/v1/%2e%2e/api/x")" 404
ok_if "reject: traversal into a provider" eq "$(code --path-as-is "$URL/x/../openai/models")" 404
ok_if "reject: double slash"      eq "$(code --path-as-is "$URL//openai/models")" 404
ok_if "healthz not for clients"   eq "$(code -H 'Host: x' $URL/healthz) $(code $URL/healthz)" "403 403"

sse="$(docker exec "$p-client" sh -c "curl -sN -m 2 $URL/anthropic/v1/sse; true")"
ok_if "sse: first event arrives before the stream ends" eq "$sse" "data: first"
ok_if "sse: whole stream" has "$(c -N $URL/anthropic/v1/sse)" "data: last"

logs="$(docker logs "$p-proxy" 2>&1)"
ok_if "log: request line"          grep -qE '^[0-9.]+ POST /openai/responses 200 [0-9.]+$' <<<"$logs"
ok_if "log: no query"              hasnt "$logs" key=x
ok_if "log: no real credential"    hasnt "$logs" dummy-real
ok_if "log: no client credential"  hasnt "$logs" client-bearer
ok_if "credential file is private" eq "$(docker exec "$p-proxy" stat -c %a /tmp/llm-proxy-providers.conf)" 600
ok_if "runs as non-root"           eq "$(docker exec "$p-proxy" id -u)" 101
ok_if "healthcheck command passes" docker exec "$p-proxy" wget -q -O /dev/null http://127.0.0.1:8081/healthz

start_proxy system -e ANTHROPIC_OAUTH_TOKEN=sk-ant-oat01-dummy-real
ok_if "tls: untrusted upstream certificate refused" eq "$(code $URL/anthropic/v1/models)" 502

exits_with() { # exits_with <message> <docker run args...>
  local msg="$1" out; shift
  if out="$(docker run --rm --name "$p-proxy" --network none "$@" "$p-img" 2>&1)"; then return 1; fi
  has "$out" "$msg" && hasnt "$out" dummy-real
}
docker rm -f "$p-proxy" >/dev/null
real=(-v "$here/config/llm-proxy/providers.conf:/etc/llm-proxy/providers.conf:ro")
ok_if "refuses: no credential" exits_with "no credential" "${real[@]}"
ok_if "refuses: both set" exits_with "only one" "${real[@]}" -e ANTHROPIC_OAUTH_TOKEN=dummy-real -e ANTHROPIC_API_KEY=dummy-real
ok_if "refuses: odd characters" exits_with "unexpected characters" "${real[@]}" -e 'OPENAI_API_KEY=dummy-real"; x'
ok_if "refuses: no table" exits_with "no provider table" -e ANTHROPIC_API_KEY=dummy-real
echo 'bad http://example.com bearer BAD_KEY /' > bad.conf; chmod 644 bad.conf
ok_if "refuses: credential over http" exits_with "http upstream only" -v "$t/bad.conf:/etc/llm-proxy/providers.conf:ro" -e BAD_KEY=dummy-real
exit $fail
