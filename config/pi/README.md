# Pi model/provider config (single source)

Edit the files in this directory to change which model every agent uses.
`scripts/build` passes this directory to the base image as the named build
context `piconfig`; the image bakes it into `/opt/piweb/pi/`.

<!-- Formats verified against the pi docs (packages/coding-agent/docs in
https://github.com/earendil-works/pi): settings.md (defaultProvider,
defaultModel, defaultThinkingLevel), models.md and models-configuration.md
(models.json: providers.<name>.{baseUrl,api,apiKey,models[]}; apiKey and header
values accept $NAME / ${NAME} env interpolation or a literal), configuration.md
(agent dir files, PI_CODING_AGENT_DIR). -->

## Files
- `settings.json`: pi settings. Keys used: `defaultProvider`, `defaultModel`,
  `defaultThinkingLevel`. Any provider pi supports works; shipped is `anthropic`
  with a Claude model (`claude-opus-5-5`, `claude-sonnet-5-5`, `claude-haiku-5-5`).
  Another example: `"defaultProvider": "openrouter"` with an OpenRouter model id.
- `models.json` (optional): custom providers and models, such as a local server.
  `scripts/gen-compose` merges it with the credential proxy's routes (the proxy's
  `baseUrl` wins) and mounts the result into each agent.

A provider must also have its credential in `secrets/llm-proxy.env` and an entry
in [config/llm-proxy/providers.conf](../llm-proxy/providers.conf); see
[images/llm-proxy/README.md](../../images/llm-proxy/README.md). `gen-compose` warns
when a default provider (here or in a type or agent override) has none.

Any other `*.json` file placed here is merged into each agent's pi dir.

## Override rules
On every container start, start.sh deep-merges (jq `*`) into
`$PI_CODING_AGENT_DIR/<file>.json`, lowest to highest priority:
1. existing runtime file (keys set from inside pi survive if not defined below),
2. this directory (base image; `models.json` comes from the mount described above),
3. the agent type's `images/agent-<type>/pi/<file>.json` (optional, baked into
   `/opt/piweb/pi.type/`).

Repo keys always win over the runtime file. Objects merge recursively; arrays
and scalars are replaced whole. A type override only needs the keys it changes.
An invalid runtime file is saved as `<file>.json.bak` and replaced.
`auth.json` is never touched.

## Rolling out
Edit, then `scripts/build` and recreate the agents (restart alone does not pick
up a new image).

## Credentials: none here
These files are committed. The real model credentials live only in
`secrets/llm-proxy.env` and are held by the `llm-proxy` service. Agents get
non-secret placeholders, which the proxy swaps for the real ones. Never put a
model credential in `secrets/<name>.env`, and never run `/login` in an agent.
Providers that cannot be proxied, and the risk of giving one agent its own
credential: [images/llm-proxy/README.md](../../images/llm-proxy/README.md).

## Failure behaviour
A runtime file that is not a JSON object is moved to `<file>.json.bak` and rebuilt from the repo
files. A broken file in the repo (base or type) makes the merge fail and the container refuse to
start, on purpose: fix the repo file.

**Note:** a project's own `<project>/.pi/settings.json` (e.g. in a repo cloned into `/workspace`) overrides these agent-dir settings for that project only, per pi's settings precedence.
