#!/bin/sh
# Writes the credential headers for nginx from the environment (into tmpfs, mode 600),
# then execs the command. Never prints the credential.
set -eu

oauth="${ANTHROPIC_OAUTH_TOKEN:-}"
key="${ANTHROPIC_API_KEY:-}"
die() { echo "llm-proxy: $*" >&2; exit 1; }

if [ -n "$oauth" ] && [ -n "$key" ]; then
  die "set only one of ANTHROPIC_OAUTH_TOKEN and ANTHROPIC_API_KEY in secrets/llm-proxy.env"
elif [ -n "$oauth" ]; then
  cred="$oauth"; mode=oauth
elif [ -n "$key" ]; then
  cred="$key"; mode=api-key
else
  die "no credential: set ANTHROPIC_OAUTH_TOKEN or ANTHROPIC_API_KEY in secrets/llm-proxy.env"
fi
# Anything outside this set could break out of the quoted nginx string.
case "$cred" in
  *[!A-Za-z0-9._~+/=-]*) die "credential contains unexpected characters (quotes or spaces in the env file?)" ;;
esac

# An empty proxy_set_header value drops the header, so the client's copy is never forwarded.
auth=""; apikey=""
if [ "$mode" = oauth ]; then auth="Bearer $cred"; else apikey="$cred"; fi
umask 077
cat > /tmp/llm-proxy-auth.conf <<CONF
proxy_set_header Authorization "$auth";
proxy_set_header x-api-key "$apikey";
CONF
unset ANTHROPIC_OAUTH_TOKEN ANTHROPIC_API_KEY oauth key cred auth apikey
echo "llm-proxy: starting in $mode mode" >&2
exec "$@"
