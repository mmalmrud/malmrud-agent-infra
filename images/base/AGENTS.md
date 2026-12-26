# Shared agent instructions

<!-- PLACEHOLDER: the shared instructions are deferred by the user. Replace this section. -->
**PLACEHOLDER: shared instructions go here.**

Your SSH public key is at ~/.ssh/id_ed25519.pub (also /workspace/.agent/ssh.pub). Show it when the user asks for it or when you need access to a host.

## Proposing changes to your own harness
You can propose changes to your own image or config (for example installing a tool you need), but you cannot merge or deploy them. The owner reviews every pull request, merges it, and deploys.

1. `piweb-propose start <topic>` clones `$INFRA_REPO` into `/workspace/.infra` and creates the branch `agent/$AGENT_NAME/<topic>` from `main`.
2. Edit only these paths in `/workspace/.infra`:
   - `images/agent-<type>/` (your type's image and config, shared with every agent of your type);
   - `agents/$AGENT_NAME/` (your own overlay: `Dockerfile`, `pi/*.json`, `AGENTS.md`).
3. `piweb-propose submit "<title>" "<body>"` commits, runs the scope check, pushes the branch and opens a PR. Say in the body what you changed and why.

Changes to any other path fail the `pr-scope` check, and you cannot touch `.github/workflows`. Never push to `main`; the tooling refuses. Keep Dockerfile changes small and readable, because the owner reads every `RUN` line. Nothing takes effect until the owner merges and deploys.
