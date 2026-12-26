# llm-proxy: the credential proxy

The only container that holds the real model provider credentials. Agents send a placeholder to
`http://llm-proxy:8080/<provider>/…`; the proxy swaps in the real credential of that provider
and forwards to the provider's API over verified TLS. It works for any provider pi supports that
authenticates with a static header. Design: `docs/design.md`, "Credential proxy and gateway login (v2)".

| File | Purpose |
|---|---|
| `../../config/llm-proxy/providers.conf` | the provider table: the one place to add a provider |
| `Dockerfile` | `nginxinc/nginx-unprivileged` (alpine), pinned by digest; uid 101 |
| `entrypoint.sh` | writes the routes and credential headers from the table and env to `/tmp` (tmpfs, mode 600) |
| `nginx.conf`, `server.conf`, `common.conf` | the fixed proxy policy: request limits, TLS, streaming, logging |

## Setting up a provider

1. Put its credential in `secrets/llm-proxy.env`, under the variable name in the table, without quotes.
2. Make pi use it: `defaultProvider` and `defaultModel` in `config/pi/settings.json`, or an override
   per type or agent (`config/pi/README.md`).
3. `scripts/build` (only if you changed pi settings), `scripts/gen-compose`, `docker compose up -d`.

`gen-compose` gives every agent, for each provider whose variable is set: a `models.json` entry
pointing pi's provider at its route, a placeholder in the credential variable (the alternatives are
blanked, which also masks a leftover in `secrets/<name>.env`), and any `env` lines of the table.
It writes `config/llm-proxy/pi-models.json` (gitignored; your `config/pi/models.json`, if present,
with the routes on top) and mounts it into each agent. It warns if a default provider has no
credential, or if an agent's own env file holds a key the proxy could hold.

## Adding a provider to the table

One line: `<pi provider id> <pi's base URL for it> <auth> <variable> <allowed paths>` (format and
extra lines: the header of `providers.conf`). pi's base URL and API are in the image, under
`/usr/local/lib/node_modules/@earendil-works/pi-coding-agent/node_modules/@earendil-works/pi-ai/dist/providers/`
(`<id>.js` and `data/<id>.json`). The paths are what the API appends to the base URL:

| pi API | appends | header (`auth`) |
|---|---|---|
| `openai-completions` | `/chat/completions` | `Authorization: Bearer` (`bearer`) |
| `openai-responses` | `/responses` | `bearer` |
| `anthropic-messages` | `/v1/messages` | `x-api-key` (`x-api-key`) |
| `mistral-conversations` | `/v1/chat/completions` | `bearer` |
| `google-generative-ai` | `/models/<model>:streamGenerateContent` | `x-goog-api-key` |
| not a pi API (fal.ai, used by agent-image) | the model path | `Authorization: Key` (`key`) |

A provider that serves several APIs uses `auth` `auto`, which puts the real credential in whichever
header the client used; where the APIs need different upstream paths, write `client=upstream` pairs
(see `openrouter` and `opencode`). A provider pi does not include also needs its `api` and
`models` in `config/pi/models.json`.

### Local or LAN model servers (Ollama, llama.cpp, vLLM, LM Studio)

Only if you list them. In `providers.conf`, with `auth` `none` (plain `http` is allowed only then):

```
ollama http://192.168.1.20:11434/v1 none - /chat/,/models
```

and in `config/pi/models.json`:

```json
{ "providers": { "ollama": { "api": "openai-completions", "models": [ { "id": "qwen2.5-coder:7b" } ] } } }
```

The proxy makes the connection, so **every agent can reach those paths of that server without a LAN
grant**. Use an address the VM can reach (a LAN IP, not `localhost`). A server that needs a key is
`bearer` with its own variable, over `https`.

## Behaviour
- A provider is served only if its variable is set (or `auth` `none`); other providers get 403.
  It refuses to start with no provider at all, with two alternative credentials for one provider,
  or with unexpected characters in a credential.
- Every credential header from the client (`Authorization`, `x-api-key`, `x-goog-api-key`,
  `api-key`, `cf-aig-authorization`, `Proxy-Authorization`) and `Cookie` is dropped; only the
  provider's real one is added. A `key=`, `api_key=` or `access_token=` query gets 400.
- Upstream host per provider is fixed by the table, certificate verified, SNI set.
- Only `Host: llm-proxy` and the listed path prefixes. Other paths, percent-encoding and dot
  segments get 404.
- No buffering (SSE), 1 hour idle timeouts.
- Log line: source IP, method, path (no query), status, seconds. Never headers or bodies.
  The source IP identifies the agent (`agents.yaml`, `.10` of its subnet).

## Providers that cannot be proxied

The proxy only swaps a static header. These do not work that way:

| Credential | Why |
|---|---|
| Subscription sign-ins (`/login`): ChatGPT (`openai`, `openai-codex`), GitHub Copilot, Google AI Ultra, and the sign-in variants of Kimi, Meta, xAI, OpenRouter, Radius | OAuth tokens in `auth.json` that pi itself refreshes; some endpoints come from the login |
| Anthropic workload identity federation | pi exchanges and refreshes tokens itself |
| Amazon Bedrock with IAM keys or a profile | each request is signed (SigV4) with the secret |
| Google Vertex AI with ADC or a service account | pi mints tokens from the key file |

The Anthropic subscription **setup-token** does work: it is a long-lived bearer token.

Also not shipped, because they need more than a line and have **not been tried**: Azure OpenAI
(resource-specific URL; pi prefers `AZURE_OPENAI_BASE_URL` over `models.json`, and sends `api-key`),
Cloudflare (account id in the URL, gateway header `cf-aig-authorization`), GitHub Copilot with
`COPILOT_GITHUB_TOKEN`, Bedrock bearer token, Vertex API key, TypeSafe and Radius.

**If you need one of these anyway**, the only way is to give the credential to the agent: in
`secrets/<name>.env`, or by `/login` in that agent (stored in its `auth.json`). Then that agent, and
anything that compromises it, can read the credential and use it from anywhere until you revoke it.
Use a dedicated, limited, revocable credential, for that one agent only. Otherwise treat the provider
as unsupported.

## Research (pi 1.12.0)
Sources are in the images, under `/usr/local/lib/node_modules/@earendil-works/pi-coding-agent`
(`docs/` and `node_modules/@earendil-works/pi-ai/dist/`).

- **Providers and variables:** `docs/providers.md` (variable table and provider-specific setup),
  `docs/subscriptions.md` (sign-ins), `dist/providers/<id>.js` (`baseUrl`, variable names).
- **Base URL override:** `docs/models.md`, "To route a built-in provider through a proxy", and
  `dist/core/provider-composer.js`: a provider-level `baseUrl` in `models.json` replaces the base URL
  of **all** its models, which is why the proxy maps paths for providers with several APIs. There is
  no general base-URL env var (`docs/environment-variables.md`).
- **Headers:** `dist/api/*.js`; the SDKs send the headers in the table above. For Anthropic, a value
  containing `sk-ant-oat` selects OAuth mode (`Authorization: Bearer`, Claude Code headers and system
  prompt), anything else `x-api-key`; hence the two shaped placeholders. `supportsMessageThreads`
  defaults on only for an `api.anthropic.com` URL, so the table sets it.
- **Containers:** `docs/containerization.md` describes the same placeholder-and-proxy pattern.

**Verified:** request paths and headers of every provider in the table were checked by running pi
1.12.0 through the proxy against a stub that answers as each upstream. Only Anthropic has been
called for real (subscription token). The other providers are unverified against their live APIs.

## Test
`tests/llm-proxy-test.sh` runs the image against stubs for Anthropic, OpenAI, OpenRouter and a local
server, and checks the generated `compose.yaml` and `models.json`.
