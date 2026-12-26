#!/usr/bin/env bash
# Gateway login: the generated compose (only gateway-auth publishes) and the proxy itself,
# run as test-gw + test-auth containers. Docker is needed for the live part; no root.
# Never touches the piweb-* containers.
# SC2329: the functions are called through ok_if
# shellcheck disable=SC2016,SC2329
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"
id="test-gwauth-$$"
gw="$id-gw" auth="$id-auth" net="$id-net" vol="$id-data" img="$id-image"
cleanup() {
  if command -v docker >/dev/null 2>&1; then
    docker rm -f "$auth" "$gw" >/dev/null 2>&1 || true
    docker network rm "$net" >/dev/null 2>&1 || true
    docker volume rm "$vol" >/dev/null 2>&1 || true
    docker image rm "$img" >/dev/null 2>&1 || true
  fi
  rm -rf "$t"
}
trap cleanup EXIT
fail=0
ok_if() { # ok_if <label> <condition-command...>
  local label="$1"; shift
  if "$@"; then echo "ok   $label"; else echo "FAIL $label"; fail=1; fi
}

# --- generated compose ---
r="$t/repo"; mkdir -p "$r" "$t/data"
cp -r "$here/scripts" "$here/images" "$here/config" "$r/"
export AGENTS_ROOT="$t/data" PIWEB_TAG=test
unset AGENTS_YAML COMPOSE_FILE SECRETS_DIR PIWEB_GATEWAY_BIND PIWEB_GATEWAY_TLS PIWEB_GATEWAY_NAMES
cat > "$r/agents.yaml" <<Y
gateway:
  bind: 192.0.2.7:443
  hostnames: [pi.lan]
agents:
  - {name: one, type: agent-example, subnet: 172.30.1.0/24, ip: 172.30.1.10, mem_limit: 1g, cpus: 1, lan_grants: []}
Y
"$r/scripts/gen-compose" >/dev/null
c="$r/compose.yaml"
ok_if "gateway publishes no port"   test "$(yq -r '.services.gateway.ports' "$c")" = null
ok_if "gateway-auth publishes"      test "$(yq -r '.services."gateway-auth".ports | length' "$c")" = 1
ok_if "gateway policy unchanged"    test "$(yq -r '.services.gateway.environment.PI_WEB_HOST_ACCESS' "$c")" = '{"mode":"restricted","hosts":["pi.lan"]}'
ok_if "names passed to the proxy"   test "$(yq -r '.services."gateway-auth".environment.GATEWAY_NAMES' "$c")" = 'pi.lan,${PIWEB_GATEWAY_NAMES:-}'

# --- set-gateway-password without a terminal ---
ok_if "set-gateway-password needs a tty" bash -c \
  'out="$("$1" </dev/null 2>&1)" && exit 1; grep -q terminal <<<"$out"' _ "$r/scripts/set-gateway-password"

if ! command -v docker >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1; then
  echo "skip docker checks (no docker)"; exit "$fail"
fi
: > "$t/data/.keep"; mkdir -p "$r/secrets"; : > "$r/secrets/one.env"
# Without the login file the config must still load (other services stay usable).
ok_if "compose config, no password yet" docker compose -f "$c" config -q
# compose must not expand the '$' of the bcrypt hash
dummy='$2a$14$abcdefghijklmnopqrstuuabcdefghijklmnopqrstuvwxyz01234'
printf "GATEWAY_AUTH_USER='u'\nGATEWAY_AUTH_HASH='%s'\n" "$dummy" > "$r/secrets/gateway-auth.env"
cfg="$(PIWEB_GATEWAY_BIND=192.0.2.9:8443 docker compose -f "$c" config --format json)"
q() { jq -r "$1" <<<"$cfg"; }
ok_if "hash survives compose"       test "$(q '.services."gateway-auth".environment.GATEWAY_AUTH_HASH' | sed 's/\$\$/$/g')" = "$dummy"
ok_if "bind override: host ip"      test "$(q '.services."gateway-auth".ports[0].host_ip')" = 192.0.2.9
ok_if "bind override: port to 443"  test "$(q '.services."gateway-auth".ports[0] | "\(.published):\(.target)"')" = 8443:443
ok_if "gateway has no ports"        test "$(q '.services.gateway.ports')" = null

# --- the running proxy ---
base="$(docker images piweb/base --format '{{.Repository}}:{{.Tag}}' | head -1)"
if [[ -z "$base" ]]; then echo "skip live checks (no piweb/base image)"; exit "$fail"; fi

docker build -q -t "$img" "$here/images/gateway-auth" >/dev/null

# The real password script, driven through a pseudo-terminal.
user=tester pass="dummy-test-password"
python3 - "$r/scripts/set-gateway-password" "$user" "$pass" > "$t/pty.log" <<'PY'
import os, pty, sys, time
script, user, pw = sys.argv[1:]
pid, fd = pty.fork()
if pid == 0:
    os.execv(script, [script])
log, sent, seen = b"", 0, 0
answers = [(b"Username: ", user), (b"Password: ", pw), (b"again: ", pw)]
while True:
    try:
        chunk = os.read(fd, 1024)
    except OSError:
        break
    if not chunk:
        break
    log += chunk
    if sent < len(answers) and answers[sent][0] in log[seen:]:
        seen = len(log)
        time.sleep(0.3)
        os.write(fd, (answers[sent][1] + "\n").encode())
        sent += 1
status = os.waitpid(pid, 0)[1]
sys.stdout.write(log.decode(errors="replace"))
sys.exit(os.waitstatus_to_exitcode(status))
PY
envf="$r/secrets/gateway-auth.env"
ok_if "password file mode 600"   test "$(stat -c %a "$envf")" = 600
ok_if "password never printed"   bash -c '! grep -qF "$1" "$2" "$3"' _ "$pass" "$t/pty.log" "$envf"
hash="$(sed -n "s/^GATEWAY_AUTH_HASH='\(.*\)'\$/\1/p" "$envf")"

docker network create "$net" >/dev/null
docker run -d --name "$gw" --network "$net" --network-alias gateway --user 1000:1000 --tmpfs /data:mode=1777 \
  -e PI_WEB_HOST=0.0.0.0 -e PI_WEB_PORT=8504 -e 'PI_WEB_HOST_ACCESS={"mode":"restricted","hosts":["pi.lan"]}' \
  -e PI_WEB_DATA_DIR=/data/pi-web -e HOME=/data/home -e XDG_CONFIG_HOME=/data/config \
  -e PI_CODING_AGENT_DIR=/data/home/.pi/agent "$base" >/dev/null

start_auth() { # start_auth [docker run args...]
  docker rm -f "$auth" >/dev/null 2>&1 || true
  docker run -d --name "$auth" --network "$net" --user 1000:1000 --cap-drop ALL \
    --security-opt no-new-privileges:true --read-only --tmpfs /config --tmpfs /tmp \
    -v "$vol:/data" -p 127.0.0.1:0:443 -e "GATEWAY_AUTH_USER=$user" -e "GATEWAY_AUTH_HASH=$hash" \
    -e GATEWAY_BIND=127.0.0.1:0 -e GATEWAY_NAMES=,pi.lan "$@" "$img" >/dev/null
  port="$(docker port "$auth" 443 | head -1)"; port="${port##*:}"
}
code() { curl -sk -o /dev/null -m 10 -w '%{http_code}' "$@" || true; }
url() { echo "$scheme://127.0.0.1:$port$1"; }
wait_up() {
  for _ in $(seq 60); do
    [[ "$(code -u "$user:$pass" "$(url /api/pi-web/runtime)")" == 200 ]] && return 0
    sleep 1
  done
  return 1
}
ws() { # ws <path> [curl args...]: status of a WebSocket upgrade
  local p="$1"; shift
  curl -sk --http1.1 -o /dev/null -m 3 -w '%{http_code}' -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
    -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
    "$@" "$(url "$p")" 2>/dev/null || true
}

start_auth
scheme=https
ok_if "comes up" wait_up
origin="https://127.0.0.1:$port"

ok_if "no credentials: 401"        test "$(code "$(url /api/pi-web/runtime)")" = 401
ok_if "no credentials on /: 401"   test "$(code "$(url /)")" = 401
ok_if "wrong password: 401"        test "$(code -u "$user:wrong-password" "$(url /api/pi-web/runtime)")" = 401
ok_if "wrong user: 401"            test "$(code -u "nobody:$pass" "$(url /api/pi-web/runtime)")" = 401
ok_if "correct: runtime 200"       test "$(code -u "$user:$pass" "$(url /api/pi-web/runtime)")" = 200
ok_if "correct: UI 200"            test "$(code -u "$user:$pass" "$(url /)")" = 200

ok_if "websocket without login: 401" test "$(ws /api/events -H "Origin: $origin")" = 401
ok_if "websocket with login: 101"    test "$(ws /api/events -H "Origin: $origin" -u "$user:$pass")" = 101
ok_if "websocket, bad origin: 403"   test "$(ws /api/events -H 'Origin: https://evil.example' -u "$user:$pass")" = 403

# an empty machine is invalid (400 from the route), so a 400 means the guard let it through
post() { code -u "$user:$pass" -H 'Content-Type: application/json' -d '{}' "$@" "$(url /api/machines)"; }
good="$(post -H "Origin: $origin")"
ok_if "POST, matching origin passes the guard ($good)" test "$good" = 400
ok_if "POST, other origin: 403"        test "$(post -H 'Origin: https://evil.example')" = 403
ok_if "POST, origin without port: 403" test "$(post -H 'Origin: https://127.0.0.1')" = 403
ok_if "POST without login: 401"        test "$(code -d '{}' "$(url /api/machines)")" = 401

docker cp "$auth:/data/caddy/pki/authorities/local/root.crt" "$t/root.crt" >/dev/null
# certificate checked against the CA: by IP (no SNI) and by a configured name
ok_if "CA verifies the IP"   test "$(curl -s -o /dev/null -w '%{http_code}' --cacert "$t/root.crt" "$(url /)")" = 401
ok_if "CA verifies the name" test "$(curl -s -o /dev/null -w '%{http_code}' --cacert "$t/root.crt" \
  --resolve "pi.lan:$port:127.0.0.1" "https://pi.lan:$port/")" = 401

healthy() {
  for _ in $(seq 40); do
    [[ "$(docker inspect -f '{{.State.Health.Status}}' "$auth")" == healthy ]] && return 0
    sleep 1
  done
  return 1
}
ok_if "healthcheck" healthy
ok_if "runs as uid 1000" test "$(docker exec "$auth" id -u)" = 1000

# the CA must survive recreating the container, or every device has to trust it again
start_auth
ok_if "recreated: comes up" wait_up
ok_if "recreated: same CA" test "$(curl -s -o /dev/null -w '%{http_code}' --cacert "$t/root.crt" "$(url /)")" = 401

# --- plain HTTP mode (behind a TLS terminator) ---
start_auth -e GATEWAY_TLS=off
scheme=http
ok_if "http: comes up" wait_up
ok_if "http: no credentials 401" test "$(code "$(url /)")" = 401
ok_if "http: correct 200"        test "$(code -u "$user:$pass" "$(url /api/pi-web/runtime)")" = 200
ok_if "http: websocket 101"      test "$(ws /api/events -H "Origin: http://127.0.0.1:$port" -u "$user:$pass")" = 101
ok_if "http: listed name"        test "$(code -u "$user:$pass" -H 'Host: pi.lan' "$(url /api/pi-web/runtime)")" = 200
ok_if "http: unlisted Host 403"  test "$(code -u "$user:$pass" -H 'Host: evil.example' "$(url /api/pi-web/runtime)")" = 403

# --- fails closed ---
ok_if "no password: refuses to start" bash -c '! docker run --rm --network none "$1" >/dev/null 2>&1' _ "$img"
ok_if "bad hash: refuses to start" bash -c \
  '! docker run --rm --network none -e GATEWAY_AUTH_USER=u -e GATEWAY_AUTH_HASH=plain "$1" >/dev/null 2>&1' _ "$img"

[[ "$fail" == 0 ]] || docker logs "$auth" 2>&1 | tail -30
exit "$fail"
