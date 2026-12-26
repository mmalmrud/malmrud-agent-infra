# Login in front of the pi-web gateway: Caddy with basic auth (see Caddyfile).
# scripts/set-gateway-password reads the FROM line to hash with the same Caddy.
FROM caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0

COPY Caddyfile /etc/caddy/Caddyfile
COPY entrypoint.sh /usr/local/bin/gateway-auth
# /data holds the internal CA; a new named volume inherits this ownership.
RUN chmod 755 /usr/local/bin/gateway-auth \
 && mkdir -p /data/caddy /config/caddy && chown -R 1000:1000 /data /config

USER 1000:1000
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:2021/"]
ENTRYPOINT ["/usr/local/bin/gateway-auth"]
