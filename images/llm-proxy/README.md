# llm-proxy: the credential proxy

The only container that holds the real Anthropic credential. Agents send a placeholder to
`http://llm-proxy:8080`; the proxy swaps in the real one and forwards to
`https://api.anthropic.com`. Design: `docs/design.md`, "Credential proxy and gateway login (v2)".

| File | Purpose |
|---|---|
| `Dockerfile` | `nginxinc/nginx-unprivileged` (alpine), pinned by digest; uid 101 |
| `entrypoint.sh` | picks the mode from the env, writes the credential headers to `/tmp` (tmpfs, mode 600) |
| `nginx.conf` | the whole proxy policy |
| `pi-models.json` | points pi's `anthropic` provider at the proxy; `gen-compose` mounts it into each agent |

## Behaviour
- Credential: exactly one of `ANTHROPIC_OAUTH_TOKEN` (sent as `Authorization: Bearer`) or
  `ANTHROPIC_API_KEY` (sent as `x-api-key`). It refuses to start with neither or both.
  The client's `Authorization`, `x-api-key`, `Cookie` and `Proxy-Authorization` are always dropped.
- Upstream is fixed: `api.anthropic.com`, certificate verified, SNI set, resolved via Docker DNS.
- Only `Host: llm-proxy` and plain `/v1/...` paths. Other hosts get 403; other paths, percent-encoding
  and dot segments get 404.
- No buffering (SSE), 1 hour idle timeouts.
- Log line: source IP, method, path (no query), status, seconds. Never headers or bodies.
  The source IP identifies the agent (`agents.yaml`, `.10` of its subnet).

## How pi talks to it (research, pi 1.12.0)
Sources are inside the images, under `/usr/local/lib/node_modules/@earendil-works/pi-coding-agent`.

**Base URL.** pi has no base-URL env var for Anthropic. It passes `model.baseUrl` to the SDK, so
`ANTHROPIC_BASE_URL` is ignored (no occurrence in pi or `pi-ai`; `dist/api/anthropic-messages.js`,
`createClient`). The way is `models.json`: `{"providers":{"anthropic":{"baseUrl":...}}}`, which keeps the
built-in models and auth (`docs/models.md`, "To route a built-in provider through a proxy"). The URL has
**no** `/v1` suffix (the SDK appends `/v1/messages`; confirmed by a real call), although the doc's
example shows one. `gen-compose` also sets `ANTHROPIC_BASE_URL` for other Anthropic tools in the agent.
`supportsMessageThreads` defaults on only when the base URL contains `api.anthropic.com`, so
`pi-models.json` sets it explicitly (same file, `getAnthropicCompat`).

**Credential env vars** (`node_modules/@earendil-works/pi-ai/dist/providers/anthropic.js`, `docs/providers.md`):
a stored credential in `auth.json`, then `ANTHROPIC_AUTH_TOKEN` (bearer), then `ANTHROPIC_OAUTH_TOKEN`,
then `ANTHROPIC_API_KEY`. Empty values count as unset.

**Headers** (`dist/api/anthropic-messages.js`, `createClient` and `getBetaFeatures`):
- OAuth mode, chosen when the value contains `sk-ant-oat` (`isOAuthToken`): `Authorization: Bearer <token>`,
  no `x-api-key`, `user-agent: claude-cli/<version>`, `x-app: cli`, and `anthropic-beta` with
  `claude-code-20250219,oauth-2025-04-20`. pi also adds the Claude Code system prompt and tool names.
- API-key mode: `x-api-key: <key>`, no `Authorization`.

**Placeholder.** `sk-ant-oat01-piweb-placeholder` keeps pi in OAuth mode. For an API key the placeholder
is `sk-ant-api03-piweb-placeholder`, so that pi does not send OAuth-only features with a key;
`gen-compose` chooses by which variable name is set in `secrets/llm-proxy.env`.

`docs/containerization.md` describes the same placeholder pattern for Docker Sandboxes.

## Test
`tests/llm-proxy-test.sh` runs the image against a stub that answers as `api.anthropic.com`.
