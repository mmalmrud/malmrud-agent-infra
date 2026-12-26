#!/usr/bin/env bash
# Standalone test of images/base/pi-merge.sh (no docker needed).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../images/base/pi-merge.sh
# shellcheck disable=SC1091
source "$here/images/base/pi-merge.sh"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail=0
eq() {
  if [ "$(jq -cS . "$2")" = "$(jq -cS . <<<"$3")" ]; then echo "ok   $1"; else echo "FAIL $1: $(cat "$2")"; fail=1; fi
}
base="$t/base"; typ="$t/type"; mkdir -p "$base" "$typ"
cp "$here/config/pi/settings.json" "$base/"
cp "$here/images/agent-example/pi/settings.json" "$typ/"

d="$t/a"; merge_pi_config "$base" "$t/none" "$d"
eq "no runtime file" "$d/settings.json" "$(cat "$base/settings.json")"

d="$t/b"; mkdir "$d"; echo '{"defaultModel":"x","theme":"dark"}' > "$d/settings.json"
merge_pi_config "$base" "$t/none" "$d"
eq "runtime keys kept, repo wins" "$d/settings.json" \
  "$(jq -c '.theme="dark"' <<<'{"$schema":"https://pi.dev/schemas/settings.schema.json","defaultProvider":"anthropic","defaultModel":"claude-sonnet-5-5","defaultThinkingLevel":"medium"}')"

d="$t/c"; mkdir "$d"; echo '{"theme":"dark"}' > "$d/settings.json"; echo '{"k":1}' > "$d/auth.json"
echo '{"k":2}' > "$base/auth.json"
merge_pi_config "$base" "$typ" "$d"
eq "type override wins" "$d/settings.json" \
  "$(jq -c '.theme="dark"' <<<'{"$schema":"https://pi.dev/schemas/settings.schema.json","defaultProvider":"anthropic","defaultModel":"claude-opus-5-5","defaultThinkingLevel":"medium"}')"
eq "auth.json untouched" "$d/auth.json" '{"k":1}'
rm "$base/auth.json"

d="$t/d"; mkdir "$d"; echo '{broken' > "$d/settings.json"
merge_pi_config "$base" "$t/none" "$d" 2>/dev/null
eq "invalid runtime replaced" "$d/settings.json" "$(cat "$base/settings.json")"
if [ "$(cat "$d/settings.json.bak")" = '{broken' ]; then echo "ok   backup made"; else echo "FAIL backup"; fail=1; fi
d="$t/e"; mkdir "$d"; echo '[]' > "$d/settings.json"
merge_pi_config "$base" "$t/none" "$d" 2>/dev/null
eq "non-object runtime replaced" "$d/settings.json" "$(cat "$base/settings.json")"
merge_pi_config "$base" "$t/none" "$d"; eq "idempotent" "$d/settings.json" "$(cat "$base/settings.json")"
# agent layer: runtime <- base <- type <- agent
agt="$t/agent"; mkdir -p "$agt"
echo '{"defaultModel":"agent-model","extra":true}' > "$agt/settings.json"
echo '{"only":"agent"}' > "$agt/agent-only.json"
d="$t/f"; mkdir "$d"; echo '{"theme":"dark"}' > "$d/settings.json"
merge_pi_config "$base" "$typ" "$d" "$agt"
eq "agent wins over type" "$d/settings.json" \
  "$(jq -c '.theme="dark"|.defaultModel="agent-model"|.extra=true' <<<'{"$schema":"https://pi.dev/schemas/settings.schema.json","defaultProvider":"anthropic","defaultThinkingLevel":"medium"}')"
eq "agent-only file merged" "$d/agent-only.json" '{"only":"agent"}'
d="$t/g"; merge_pi_config "$base" "$typ" "$d" "$t/none-agent"
eq "missing agent dir ok" "$d/settings.json" \
  "$(jq -c '.defaultModel="claude-opus-5-5"' "$base/settings.json")"
d="$t/h"; merge_pi_config "$base" "$typ" "$d" "$agt"; merge_pi_config "$base" "$typ" "$d" "$agt"
eq "agent layer idempotent" "$d/settings.json" "$(jq -c . "$d/settings.json")"
exit "$fail"
