#!/usr/bin/env bash
# Sourced by start.sh. merge_pi_config BASE_DIR TYPE_DIR TARGET_DIR
# For each *.json in BASE_DIR (and type-only files in TYPE_DIR): target = runtime * base * type
# (jq deep merge, right side wins). TYPE_DIR may be missing. auth.json is never touched.
# A runtime file that is not a JSON object is moved to <file>.bak and replaced.
# A broken base/type file (repo error) fails the merge, which aborts startup on purpose.

_pi_merge_one() {
  local name="$1" out="$2" base="$3" typedir="$4" inputs=()
  if [ -e "$out" ] && ! jq -e 'type=="object"' "$out" >/dev/null 2>&1; then
    echo "runtime $out is not a valid JSON object; backing up to $out.bak" >&2
    mv -f "$out" "$out.bak"
  fi
  [ -f "$out" ] && inputs+=("$out")
  [ -f "$base/$name" ] && inputs+=("$base/$name")
  [ -f "$typedir/$name" ] && inputs+=("$typedir/$name")
  jq -s 'reduce .[] as $x ({}; . * $x)' "${inputs[@]}" > "$out.tmp.$$" \
    || { rm -f "$out.tmp.$$"; echo "merge failed for $name" >&2; return 1; }
  mv -f "$out.tmp.$$" "$out"
}

merge_pi_config() {
  local base="$1" typedir="$2" target="$3" f name
  [ -d "$base" ] || { echo "pi config dir $base missing" >&2; return 1; }
  mkdir -p "$target"
  for f in "$base"/*.json "$typedir"/*.json; do
    [ -e "$f" ] || continue
    name="$(basename "$f")"
    [ "$name" = auth.json ] && continue
    _pi_merge_one "$name" "$target/$name" "$base" "$typedir" || return 1
  done
}
