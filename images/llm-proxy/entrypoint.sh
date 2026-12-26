#!/bin/sh
# Writes nginx's provider routes, with the credential headers, from the provider table and
# the environment (into tmpfs, mode 600), then execs the command. Never prints a credential.
set -eu
set -f   # the table is split into words; never glob them

table="${LLM_PROVIDERS:-/etc/llm-proxy/providers.conf}"
out=/tmp/llm-proxy-providers.conf
die() { echo "llm-proxy: $*" >&2; exit 1; }
[ -r "$table" ] || die "no provider table at $table"

umask 077
: > "$out"
locations=/tmp/llm-proxy-locations.conf
: > "$locations"
active=" "
n=0

while read -r name upstream auth var paths rest || [ -n "$name" ]; do
  case "$name" in ''|'#'*|env|compat|placeholder) continue ;; esac
  [ -n "$paths" ] && [ -z "$rest" ] || die "provider table: line for '$name' needs 5 fields"
  case "$name" in *[!a-z0-9._-]*|.*) die "provider table: bad name '$name'" ;; esac
  case "$auth" in bearer|key|x-api-key|x-goog-api-key|api-key|auto|none) ;; *) die "provider $name: unknown auth '$auth'" ;; esac
  printf '%s\n' "$upstream" | grep -Eqx 'https?://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9_./-]*)?' \
    || die "provider $name: bad upstream '$upstream'"
  scheme="${upstream%%://*}"
  hostport="${upstream#*://}"; base=""
  case "$hostport" in */*) base="/${hostport#*/}"; hostport="${hostport%%/*}" ;; esac
  base="${base%/}"
  [ "$scheme" = https ] || [ "$auth" = none ] || die "provider $name: http upstream only with auth none"

  cred=""
  if [ "$auth" != none ]; then
    case "$var" in *[!A-Z0-9_]*|[0-9]*|'') die "provider $name: bad variable name '$var'" ;; esac
    eval "cred=\${$var:-}"
    [ -n "$cred" ] || continue
    # Anything outside this set could break out of the quoted nginx string.
    case "$cred" in
      *[!A-Za-z0-9._~+/=:-]*) die "$var contains unexpected characters (quotes or spaces in the env file?)" ;;
    esac
  fi
  case "$active" in *" $name "*) die "$name: set only one of its credential variables" ;; esac
  active="$active$name "
  n=$((n + 1))

  # An empty proxy_set_header value drops the header: every credential header the client
  # may have sent is overwritten, with the real credential or with nothing.
  h_auth='""'; h_key='""'; h_goog='""'; h_apikey='""'
  case "$auth" in
    bearer)         h_auth="\"Bearer $cred\"" ;;
    key)            h_auth="\"Key $cred\"" ;;
    x-api-key)      h_key="\"$cred\"" ;;
    x-goog-api-key) h_goog="\"$cred\"" ;;
    api-key)        h_apikey="\"$cred\"" ;;
    auto)
      # Providers serving several APIs: answer in whichever header the client used.
      cat >> "$out" <<CONF
map \$http_authorization \$p${n}_auth { "" ""; default "Bearer $cred"; }
map \$http_x_api_key \$p${n}_key { "" ""; default "$cred"; }
map \$http_x_goog_api_key \$p${n}_goog { "" ""; default "$cred"; }
map \$http_api_key \$p${n}_apikey { "" ""; default "$cred"; }
CONF
      h_auth="\$p${n}_auth"; h_key="\$p${n}_key"; h_goog="\$p${n}_goog"; h_apikey="\$p${n}_apikey" ;;
  esac

  oldifs="$IFS"; IFS=,
  for p in $paths; do
    IFS="$oldifs"
    from="${p%%=*}"; to="${p#*=}"
    for q in "$from" "$to"; do
      case "$q" in *[!A-Za-z0-9_./-]*) die "provider $name: bad path '$q'" ;; /*) ;; *) die "provider $name: path '$q' must start with /" ;; esac
    done
    from_re="$(printf '%s' "$from" | sed 's/\./\\./g')"
    case "$from" in */) tail='.*' ;; *) tail='(/.*)?' ;; esac
    cat >> "$locations" <<CONF
    location ~ "^/$(printf '%s' "$name" | sed 's/\./\\./g')$from_re(?<tail>$tail)\$" {
      set \$upstream $hostport;
      proxy_pass $scheme://\$upstream$base$to\$tail\$is_args\$args;
      proxy_ssl_name ${hostport%%:*};
      proxy_set_header Host $hostport;
      proxy_set_header Authorization $h_auth;
      proxy_set_header x-api-key $h_key;
      proxy_set_header x-goog-api-key $h_goog;
      proxy_set_header api-key $h_apikey;
      include /etc/nginx/llm-proxy-common.conf;
    }
CONF
    IFS=,
  done
  IFS="$oldifs"
  # Configured provider, path not allowed.
  printf '    location /%s/ { return 404; }\n' "$name" >> "$locations"
  cred=""; h_auth=""; h_key=""; h_goog=""; h_apikey=""
done < "$table"

[ "$n" -gt 0 ] || die "no credential: set a provider's variable in secrets/llm-proxy.env (see $table)"

{
  cat <<'CONF'
server {
  listen 8080;
  server_name llm-proxy;
  include /etc/nginx/llm-proxy-server.conf;
  # Unknown or unconfigured provider.
    location / { return 403; }
CONF
  cat "$locations"
  echo '}'
} >> "$out"
rm -f "$locations"

# Drop the credentials from nginx's environment.
while read -r name _ auth var _ || [ -n "$name" ]; do
  case "$name" in ''|'#'*|env|compat|placeholder) continue ;; esac
  [ "$auth" = none ] || unset "$var"
done < "$table"
unset cred
echo "llm-proxy: serving:$active" >&2
exec "$@"
