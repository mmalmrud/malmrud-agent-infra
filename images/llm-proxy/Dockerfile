# Credential proxy: nginx (unprivileged, uid 101). Holds the real model provider credentials
# so that agent containers never do. See README.md.
FROM nginxinc/nginx-unprivileged:1.29-alpine@sha256:0c79d56aee561a1d81c63f00eee5fb5fe29279560cdc55e91425133104c7fbe6
COPY --chmod=644 nginx.conf /etc/nginx/nginx.conf
COPY --chmod=644 server.conf /etc/nginx/llm-proxy-server.conf
COPY --chmod=644 common.conf /etc/nginx/llm-proxy-common.conf
COPY --chmod=755 entrypoint.sh /usr/local/bin/llm-proxy-entrypoint
ENTRYPOINT ["/usr/local/bin/llm-proxy-entrypoint"]
CMD ["nginx", "-g", "daemon off;"]
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --retries=3 --start-period=5s \
  CMD wget -q -O /dev/null http://127.0.0.1:8081/healthz || exit 1
