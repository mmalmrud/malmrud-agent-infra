#!/usr/bin/env bash
# ok_if evals single-quoted conditions; "out" is read inside them.
# shellcheck disable=SC2016,SC2034
# Tests for scripts/check-pr-scope and the JWT signing in piweb-gh-token (no network, no docker).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail=0
check() { # check <label> <expected-exit> <cmd...>
  local label="$1" want="$2"; shift 2
  local got=0; "$@" >"$t/out" 2>&1 || got=$?
  if [[ "$got" == "$want" ]]; then echo "ok   $label"; else echo "FAIL $label (exit $got, want $want)"; cat "$t/out"; fail=1; fi
}

r="$t/repo"; git init -q -b main "$r"; cd "$r"
git config user.email t@t; git config user.name t
cat > agents.yaml <<'Y'
gateway:
  bind: 127.0.0.1:8504
agents:
  - name: example
    type: agent-example
  - name: bob
    type: coder   # no prefix
Y
mkdir -p images/agent-example agents/example; echo a > images/agent-example/f
git add -A; git commit -qm base
cs="$here/scripts/check-pr-scope"
BOT="malmrud-agents[bot]"

ok_if() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
mk() { # mk <branch> <file>...
  local b="$1"; shift; git checkout -q main; git checkout -q -b "$b"
  for f in "$@"; do mkdir -p "$(dirname "$f")"; echo x >> "$f"; done
  git add -A; git commit -qm c; git checkout -q main
}
mk agent/example/ok images/agent-example/f agents/example/AGENTS.md
mk agent/example/bad images/agent-example/g Dockerfile .github/workflows/x.yml
mk agent/example/other-agent agents/bob/AGENTS.md
mk agent/ghost/t agents/ghost/a
mk agent/bob/t images/agent-coder/Dockerfile
mk feature/x scripts/anything
git checkout -q -b agent/example/rename main
git mv images/agent-example/f Dockerfile; git commit -qm mv; git checkout -q main

check "allowed paths pass"           0 "$cs" main agent/example/ok "" "$BOT"
check "out-of-scope fails"           1 "$cs" main agent/example/bad "" "$BOT"
ok_if "lists only offending files" "grep -q Dockerfile $t/out && grep -q workflows/x.yml $t/out && ! grep -q agent-example/g $t/out"
check "other agent's overlay fails"  1 "$cs" main agent/example/other-agent "" "$BOT"
check "unknown agent fails"          1 "$cs" main agent/ghost/t "" "$BOT"
check "missing topic fails"          1 "$cs" main agent/example "" "$BOT"
check "type without agent- prefix"   0 "$cs" main agent/bob/t "" "$BOT"
check "bot on non-agent branch fails" 1 "$cs" main feature/x "" "$BOT"
check "human on non-agent branch"    0 "$cs" main feature/x "" mikael
check "human out-of-scope agent br." 0 "$cs" main agent/example/bad "" mikael
check "empty author fails closed"    1 "$cs" main agent/example/ok "" ""
check "missing author fails closed"  1 "$cs" main agent/example/ok
check "rename out of scope fails"    1 "$cs" main agent/example/rename "" "$BOT"
check "head-ref arg"                 0 "$cs" main agent/example/zzz "$(git rev-parse agent/example/ok)" "$BOT"
check "APP_SLUG override"            0 env APP_SLUG=other "$cs" main agent/example/ok "" "other[bot]"

# --- JWT: build with a throwaway key and verify the signature with openssl ---
openssl genrsa -out "$t/k.pem" 2048 2>/dev/null
openssl rsa -in "$t/k.pem" -pubout -out "$t/k.pub" 2>/dev/null
# shellcheck source=../images/base/bin/piweb-gh-token
# shellcheck disable=SC1091
source "$here/images/base/bin/piweb-gh-token"
jwt="$(make_jwt 12345 "$t/k.pem" 1700000000)"
IFS=. read -r h p s <<<"$jwt"
unb64() { local x="$1"; x="${x//-/+}"; x="${x//_//}"; while (( ${#x} % 4 )); do x+="="; done; printf '%s' "$x" | openssl base64 -d -A; }
unb64 "$s" > "$t/sig"
if printf '%s.%s' "$h" "$p" | openssl dgst -sha256 -verify "$t/k.pub" -signature "$t/sig" >/dev/null; then echo "ok   jwt signature verifies"; else echo "FAIL jwt signature"; fail=1; fi
ok_if "jwt header" '[[ "$(unb64 "$h")" == "{\"alg\":\"RS256\",\"typ\":\"JWT\"}" ]]'
ok_if "jwt claims" '[[ "$(unb64 "$p" | jq -c .)" == "{\"iat\":1699999940,\"exp\":1700000540,\"iss\":\"12345\"}" ]]'
ok_if "jwt is base64url" '[[ "$jwt" != *[+/=]* ]]'

# --- token script: errors and caching ---
tok="$here/images/base/bin/piweb-gh-token"
check "missing pem errors"  1 env GH_APP_PEM="$t/none.pem" GH_APP_ID=1 GH_APP_INSTALLATION_ID=2 "$tok"
check "missing env errors"  1 env -u GH_APP_ID GH_APP_PEM="$t/k.pem" "$tok"
exp=$(( $(date +%s) + 3600 ))
printf '%s\ncachedtoken\n' "$exp" > "$t/cache"
out="$(env GH_APP_PEM="$t/k.pem" GH_APP_ID=1 GH_APP_INSTALLATION_ID=2 PIWEB_TOKEN_CACHE="$t/cache" "$tok")"
ok_if "cached token used" '[[ "$out" == cachedtoken ]]'
printf '%s\ncachedtoken\n' "$(( $(date +%s) + 100 ))" > "$t/cache"
check "near-expiry cache not used (network refused)" 1 env GH_API_URL=http://127.0.0.1:9 GH_APP_PEM="$t/k.pem" GH_APP_ID=1 GH_APP_INSTALLATION_ID=2 PIWEB_TOKEN_CACHE="$t/cache" "$tok"

exit "$fail"
