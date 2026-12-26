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
  `defaultThinkingLevel`. Current Claude ids: `claude-opus-5-5`,
  `claude-sonnet-5-5`, `claude-haiku-5-5`.

Any `*.json` file placed here is merged into each agent's pi dir, except that
`models.json` must not be added: `scripts/gen-compose` mounts
`images/llm-proxy/pi-models.json` (which points Anthropic at the credential
proxy) over it and refuses to run if this directory has one. To add a provider,
merge it into that file.

## Override rules
On every container start, start.sh deep-merges (jq `*`) into
`$PI_CODING_AGENT_DIR/<file>.json`, lowest to highest priority:
1. existing runtime file (keys set from inside pi survive if not defined below),
2. this directory (base image),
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
These files are committed. The real model credential
(`ANTHROPIC_OAUTH_TOKEN` or `ANTHROPIC_API_KEY`) lives only in
`secrets/llm-proxy.env` and is held by the `llm-proxy` service. Agents get a
non-secret placeholder, which the proxy swaps for the real credential. Never put
the model credential in `secrets/<name>.env`, and never run `/login` in an
agent. Keys for other providers may go in `secrets/<name>.env` (readable by that
agent) and are referenced by env var name only. See
[images/llm-proxy/README.md](../../images/llm-proxy/README.md).

## Failure behaviour
A runtime file that is not a JSON object is moved to `<file>.json.bak` and rebuilt from the repo
files. A broken file in the repo (base or type) makes the merge fail and the container refuse to
start, on purpose: fix the repo file.

**Note:** a project's own `<project>/.pi/settings.json` (e.g. in a repo cloned into `/workspace`) overrides these agent-dir settings for that project only, per pi's settings precedence.
