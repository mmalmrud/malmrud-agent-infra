#!/usr/bin/env bash
# Sourced by start.sh. sync_skills TARGET_DIR LAYER_DIR...
# Copies every LAYER_DIR/<name>/ that has a SKILL.md to TARGET_DIR/<name>/, replacing it whole;
# later layers win. Missing layers are skipped. Skills that no layer ever provided are left alone;
# skills synced earlier but no longer in any layer are removed.

sync_skills() {
  local target="$1" layer dir name manifest
  shift
  mkdir -p "$target"
  manifest="$target/.piweb-synced"
  if [ -f "$manifest" ]; then
    while IFS= read -r name; do
      case "$name" in ''|.*|*/*) continue ;; esac
      rm -rf "${target:?}/$name"
    done < "$manifest"
  fi
  : > "$manifest"
  for layer in "$@"; do
    for dir in "$layer"/*/; do
      [ -f "$dir/SKILL.md" ] || continue
      name="$(basename "$dir")"
      rm -rf "${target:?}/$name"
      cp -R "${dir%/}" "$target/$name"
      printf '%s\n' "$name" >> "$manifest"
    done
  done
  sort -u -o "$manifest" "$manifest"
}
