#!/usr/bin/env bash
# Sourced by start.sh. merge_pi_config BASE_DIR TYPE_DIR TARGET_DIR
# For each *.json in BASE_DIR: target = runtime * base * type (jq deep merge,
# right side wins). TYPE_DIR may be missing. auth.json is never touched.

merge_pi_config() {
  local base="$1" typedir="$2" target="$3" f name out
  [ -d "$base" ] || { echo "pi config dir $base missing" >&2; return 1; }
  mkdir -p "$target"
  for f in "$base"/*.json; do
    [ -e "$f" ] || continue
    name="$(basename "$f")"
    [ "$name" = auth.json ] && continue
    out="$target/$name"
    if [ -e "$out" ] && ! jq -e . "$out" >/dev/null 2>&1; then
      echo "invalid JSON in $out; backing up to $out.bak" >&2
      mv -f "$out" "$out.bak"
    fi
    local inputs=("$f")
    [ -f "$typedir/$name" ] && inputs+=("$typedir/$name")
    [ -f "$out" ] && inputs=("$out" "${inputs[@]}")
    jq -s 'reduce .[] as $x ({}; . * $x)' "${inputs[@]}" > "$out.tmp.$$" \
      || { rm -f "$out.tmp.$$"; echo "merge failed for $name" >&2; return 1; }
    mv -f "$out.tmp.$$" "$out"
  done
  # Type-only files (not in base) are applied too.
  if [ -d "$typedir" ]; then
    for f in "$typedir"/*.json; do
      [ -e "$f" ] || continue
      name="$(basename "$f")"
      [ "$name" = auth.json ] && continue
      [ -e "$base/$name" ] && continue
      out="$target/$name"
      if [ -e "$out" ] && ! jq -e . "$out" >/dev/null 2>&1; then
        mv -f "$out" "$out.bak"
      fi
      local in2=("$f")
      [ -f "$out" ] && in2=("$out" "$f")
      jq -s 'reduce .[] as $x ({}; . * $x)' "${in2[@]}" > "$out.tmp.$$" \
        && mv -f "$out.tmp.$$" "$out"
    done
  fi
}
