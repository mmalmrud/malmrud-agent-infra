# GitHub setup (owner runbook)

One-time setup so agents can propose changes by pull request, and nothing else. Replace `mmalmrud/malmrud-agent-infra` if the repo moves.

## 1. Create the GitHub App
GitHub, Settings, Developer settings, GitHub Apps, New GitHub App.
- Name: `malmrud-agents`. The name (slug) must stay `malmrud-agents`: `pr-scope` identifies the App's PRs by the login `malmrud-agents[bot]`. If the slug differs (taken name, rename), set a repository variable `APP_SLUG` (Settings, Secrets and variables, Actions, Variables) to the real slug, or the App's PRs will pass unchecked. Homepage URL: the repo URL.
- Webhook: **untick Active** (no webhook).
- Repository permissions, and nothing else:
  - Contents: Read and write
  - Pull requests: Read and write
  - Metadata: Read-only (set automatically)
- Do **not** grant Workflows, Administration, Actions or Secrets. Without Workflows the App cannot change `.github/workflows/**`.
- Where can this App be installed: Only on this account.
- Create the App and note the **App ID** (top of the App's settings page).

## 2. Install it on this repo only
App settings, Install App, choose your account, **Only select repositories**, pick `malmrud-agent-infra`.
The installation ID is the number at the end of the installation URL (`.../settings/installations/<ID>`). Or:
```sh
gh api /user/installations --jq '.installations[] | {id, app_slug}'
```

## 3. Private key
App settings, Private keys, Generate a private key. Save the download as `secrets/github-app.pem`:
```sh
install -m 600 ~/Downloads/malmrud-agents.*.private-key.pem secrets/github-app.pem
```
`secrets/` is gitignored. Agents get it read-only at `/run/secrets/github-app.pem`.

## 4. Env file
```sh
cat > secrets/github-app.env <<'ENV'
GH_APP_ID=<app id>
GH_APP_INSTALLATION_ID=<installation id>
ENV
chmod 600 secrets/github-app.env
```
Agents also need `INFRA_REPO=mmalmrud/malmrud-agent-infra` in their environment (set by the compose generator).

Check it works (on the VM, or anywhere with the pem):
```sh
set -a; . secrets/github-app.env; set +a
GH_APP_PEM=secrets/github-app.pem images/base/bin/piweb-gh-token | wc -c   # prints a length, not the token
```

## 5. Ruleset on `main`
Settings, Rules, Rulesets, New branch ruleset, target `main`, enforcement Active:
- Require a pull request before merging, **1 approval**.
- Require status checks: `pr-scope` (run the workflow once on any PR first so the check name is known).
- Block force pushes. Restrict deletions.
- Bypass list: **only you** (repository admin role or your user). The `malmrud-agents` App must **not** be in it.

Via the API (run once the `pr-scope` workflow has been merged):
```sh
gh api -X POST repos/mmalmrud/malmrud-agent-infra/rulesets --input - <<'JSON'
{
  "name": "protect-main",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["refs/heads/main"], "exclude": [] } },
  "bypass_actors": [ { "actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always" } ],
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "pull_request",
      "parameters": { "required_approving_review_count": 1,
                      "dismiss_stale_reviews_on_push": true,
                      "require_code_owner_review": false,
                      "require_last_push_approval": false,
                      "required_review_thread_resolution": false } },
    { "type": "required_status_checks",
      "parameters": { "strict_required_status_checks_policy": false,
                      "required_status_checks": [ { "context": "pr-scope" } ] } }
  ]
}
JSON
```
`actor_id: 5` with `RepositoryRole` is the Admin role (you). Verify:
```sh
gh api repos/mmalmrud/malmrud-agent-infra/rulesets --jq '.[] | {id,name,enforcement}'
gh api repos/mmalmrud/malmrud-agent-infra/rulesets/<id> --jq '.bypass_actors'
```
The bypass list must contain only the Admin role, never an App. Note: as the only admin, you cannot approve your own PR without bypass, but PRs are opened by the App, so your approval counts.

`pr-scope` fails any PR opened by the App bot that is not on an `agent/<name>/<topic>` branch within scope (the App can push any branch name). PRs you open yourself pass the check (and still need your approval or the bypass).

Optional hardening: also add a CODEOWNERS entry for `.github/` and `scripts/` owned by you.

## 6. Read-only deploy key for the VM
The VM pulls `main` for `scripts/deploy`; it must not be able to push.
```sh
ssh-keygen -t ed25519 -N '' -C piweb-vm-deploy -f ~/.ssh/piweb_deploy   # on the VM
gh repo deploy-key add ~/.ssh/piweb_deploy.pub --repo mmalmrud/malmrud-agent-infra --title piweb-vm   # read-only unless --allow-write
```
Then on the VM use it for the clone, for example `GIT_SSH_COMMAND='ssh -i ~/.ssh/piweb_deploy -o IdentitiesOnly=yes' git pull --ff-only`, or a `Host github-deploy` block in `~/.ssh/config`.

## 7. Reviewing agent PRs
Read the full diff, especially Dockerfile `RUN` lines and anything that changes network or secrets. `pr-scope` only checks the paths. Merge, then deploy by hand on the VM. Agents cannot do either.
