#!/bin/sh
# Build the Caddy site list from the environment, then run Caddy. Fails closed.
#   GATEWAY_AUTH_USER, GATEWAY_AUTH_HASH  login (bcrypt), from secrets/gateway-auth.env
#   GATEWAY_TLS       internal (default): TLS from Caddy's own CA; off: plain HTTP
#   GATEWAY_BIND      the published host ip:port; its IP goes into the certificate
#   GATEWAY_NAMES     more hostnames or IPs for the certificate, comma separated
#   GATEWAY_UPSTREAM  default gateway:8504
set -eu
set -f # no globbing: names may contain '*'

die() { echo "gateway-auth: $*" >&2; exit 1; }

user="${GATEWAY_AUTH_USER:-}"
hash="${GATEWAY_AUTH_HASH:-}"
[ -n "$user" ] && [ -n "$hash" ] \
  || die "GATEWAY_AUTH_USER / GATEWAY_AUTH_HASH not set; run scripts/set-gateway-password"
printf '%s\n' "$user" | grep -Eqx '[A-Za-z0-9._@-]{1,64}' || die "bad GATEWAY_AUTH_USER"
# shellcheck disable=SC2016 # the '$' are literal
printf '%s\n' "$hash" | grep -Eqx '\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}' \
  || die "GATEWAY_AUTH_HASH is not a bcrypt hash; run scripts/set-gateway-password"

export GATEWAY_UPSTREAM="${GATEWAY_UPSTREAM:-gateway:8504}"
tls="${GATEWAY_TLS:-internal}"
ip="${GATEWAY_BIND:-}"
ip="${ip%:*}"
[ "$ip" != 0.0.0.0 ] || ip=""

case "$tls" in
  internal)
    sites="https://localhost, https://127.0.0.1"
    # Clients opening an IP address send no SNI. With a wildcard bind, the first extra name is used.
    first_name="$(printf '%s' "${GATEWAY_NAMES:-}" | tr ',' ' ' | awk '{print $1}')"
    first_name="${first_name#.}"
    default_sni="${ip:-${first_name:-localhost}}"
    seen=" localhost 127.0.0.1 "
    for name in $(printf '%s %s' "$ip" "${GATEWAY_NAMES:-}" | tr ',' ' '); do
      printf '%s\n' "$name" | grep -Eqx '\.?[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*' || die "bad name '$name'"
      # A leading dot means the domain and its subdomains, as in gateway.hostnames.
      case "$name" in .*) name="${name#.} *$name" ;; esac
      for n in $name; do
        case "$seen" in *" $n "*) continue ;; esac
        seen="$seen$n "
        sites="$sites, https://$n"
      done
    done
    tls_line="tls internal"
    http_port=80 https_port=443
    ;;
  off)
    # Behind a TLS terminator: any Host, plain HTTP on the same port. pi-web checks the Host.
    sites="http://:443"
    default_sni=localhost
    tls_line=""
    http_port=443 https_port=8443
    ;;
  *) die "GATEWAY_TLS must be 'internal' or 'off', got '$tls'" ;;
esac

export GATEWAY_SITES="$sites" GATEWAY_DEFAULT_SNI="$default_sni" GATEWAY_TLS_LINE="$tls_line"
export GATEWAY_HTTP_PORT="$http_port" GATEWAY_HTTPS_PORT="$https_port"
echo "gateway-auth: tls=$tls sites=$sites"
exec caddy run --config /etc/caddy/Caddyfile --adapter caddyfile
