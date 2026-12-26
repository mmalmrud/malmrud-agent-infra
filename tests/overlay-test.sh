#!/usr/bin/env bash
# Test of check_overlay_from in scripts/lib.sh (no docker needed).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source-path=SCRIPTDIR source=../scripts/lib.sh
source "$here/scripts/lib.sh"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail=0
chk() { # name expect(0|1) content
  printf '%s\n' "$3" > "$t/Dockerfile"
  if ( check_overlay_from "$t/Dockerfile" agent-example ) >/dev/null 2>&1; then rc=0; else rc=1; fi
  if [ "$rc" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi
}
# shellcheck disable=SC2016
{
chk "valid" 0 $'ARG PIWEB_TAG=latest\nFROM piweb/agent-example:${PIWEB_TAG}\nRUN true'
chk "valid with AS" 0 'FROM piweb/agent-example:${PIWEB_TAG} AS x'
chk "wrong type" 1 'FROM piweb/other:${PIWEB_TAG}'
chk "pinned tag" 1 'FROM piweb/agent-example:2026-12'
chk "foreign image" 1 'FROM debian:12'
chk "no FROM" 1 'RUN true'
}
exit "$fail"
