#!/usr/bin/env bash
# Sourced by start.sh. merge_pi_config BASE_DIR TYPE_DIR TARGET_DIR [AGENT_DIR]
# For each *.json in BASE_DIR, TYPE_DIR and AGENT_DIR: target = runtime * base * type * agent
# (jq deep merge, right side wins). TYPE_DIR and AGENT_DIR may be missing. auth.json is never touched.
# A runtime file that is not a JSON object is moved to <file>.bak and replaced.
# A broken base/type file (repo error) fails the merge, which aborts startup on purpose.

_pi_merge_one() {
  local name="$1" out="$2" base="$3" typedir="$4" agentdir="$5" inputs=()
  if [ -e "$out" ] && ! jq -e 'type=="object"' "$out" >/dev/null 2>&1; then
    echo "runtime $out is not a valid JSON object; backing up to $out.bak" >&2
    mv -f "$out" "$out.bak"
  fi
  [ -f "$out" ] && inputs+=("$out")
  [ -f "$base/$name" ] && inputs+=("$base/$name")
  [ -f "$typedir/$name" ] && inputs+=("$typedir/$name")
  [ -f "$agentdir/$name" ] && inputs+=("$agentdir/$name")
  jq -s 'reduce .[] as $x ({}; . * $x)' "${inputs[@]}" > "$out.tmp.$$" \
    || { rm -f "$out.tmp.$$"; echo "merge failed for $name" >&2; return 1; }
  mv -f "$out.tmp.$$" "$out"
}

merge_pi_config() {
  local base="$1" typedir="$2" target="$3" agentdir="${4:-}" f name
  [ -d "$base" ] || { echo "pi config dir $base missing" >&2; return 1; }
  mkdir -p "$target"
  for f in "$base"/*.json "$typedir"/*.json ${agentdir:+"$agentdir"/*.json}; do
    [ -e "$f" ] || continue
    name="$(basename "$f")"
    [ "$name" = auth.json ] && continue
    _pi_merge_one "$name" "$target/$name" "$base" "$typedir" "$agentdir" || return 1
  done
}
