# Live test v1 (2026-12-26)

Running stack: `piweb-gateway` (<LAN IP>:8504), `piweb-coder` (agent-coder) and `piweb-cad` (agent-3d), pi-web 1.202612.6, pi 1.12.0, model `anthropic/claude-sonnet-5-5`, thinking `medium`. No containers were recreated and no repo code was changed.

## Summary

| Test | coder | cad |
|---|---|---|
| 1. Gateway registration and proxy | PASS | PASS |
| 2. Role, workflow and skills loaded | PASS | PASS |
| 3a. Delegates on its own | **FAIL** (borderline task) | **FAIL** |
| 3b. Pair works when asked to delegate | PASS | PASS |
| 3c. Deliverables | PASS | PASS |

Use: about 6 prompts in total (3 per agent), about 55 model calls including sub-sessions (session naming not counted), about 0.6 USD at pi's list-price estimate.

## 1. Gateway registration: PASS

- `POST http://<LAN IP>:8504/api/machines` with `{"name":"coder","baseUrl":"http://piweb-coder:8504"}`, and the same for `cad`. They are left registered.
- `GET /api/machines/{id}/health` returned `"status":"online"` for both, with web and sessiond available.
- `GET /api/machines/{id}/projects` through the gateway showed `/workspace` already registered on each agent.
- Sessions were created and prompted through the proxy: `POST /api/machines/{id}/sessions` with `{"cwd":"/workspace"}`, then `.../sessions/{sid}/prompt` with `{"cwd":...,"text":...}`.
- Not checked: the UI in a browser, and whether the registration survives a gateway restart.

## 2. Simple prompt (`pi -p`): PASS

Both named their type, the orchestrator, executor and reviewer roles, the delegation criteria, the reviewer verdict, the 4-round limit and "approval is input, not the decision". Neither used tools.

- coder skills: `delegate, relay, relay-runner`.
- cad skills: the type skills (`build123d-patterns`, `cad-review-checklist`, `common-parts`, `export-and-render`, `fits-and-tolerances`, `openscad-patterns`, `print-orientation`, `printability-checks`) plus `delegate, relay, relay-runner`.
- `relay` and `relay-runner` are not in the skills directory. They come from the pi-web packages listed in `settings.json`.

## 3a. Unprompted delegation: FAIL

The prompts were the two tasks exactly as given, each ending "follow your workflow". Neither agent wrote a brief or task folder, or spawned a sub-session.

- **coder** created `demo/` (package, 8 tests, branch `add-slugify`, commit `45bc9fb`). Final answer: "I skipped the executor/reviewer pair because the change is small and easy to undo. That means no independent review happened". The task is tiny, so this is defensible, although it did create several new files.
- **cad** designed, exported, checked and rendered the clip itself. Final answer: "I did this one myself without a reviewer". This is a clear miss: a new part that the user will print and rely on.
- Both said honestly that there was no review. Neither took the second role itself; that fallback only applies without a sub-agent capability.

## 3b. Delegation when asked: PASS

Follow-ups: coder, "Add a max_length option ... delegate it to an executor and reviewer pair"; cad, "Now have the clip independently reviewed, and fixed if needed, by an executor and reviewer pair."

Both did the following:
- read the `delegate` skill and wrote `brief.md` with acceptance criteria and a round limit;
- spawned an executor, yielded, then spawned a reviewer and gave it the executor's session id;
- got `notes.md`, `report.md` and `review.md` (APPROVED) in `/workspace/.agent/tasks/{max-length,cable_clip_review}/`;
- inspected the result themselves, then archived both sub-sessions.

Children ran on the parent's model and thinking level, stayed in role, and have `parentSession` set in their session files.

Gate quality:
- **coder:** the reviewer approved in one round and missed a real bug: `int | None` in the signature fails on Python 3.9, while `pyproject.toml` declares `>=3.9`. The orchestrator caught it when reading the code and fixed it in `56a28d7`. That fix was not reviewed again, and nothing was run on 3.9 (the container has 3.11.2).
- **cad:** the executor found a real weakness that `cad-check` had passed (snap arms too stiff for PLA) and changed `SLOT_W` 4.8 to 5.2 and `RING_WALL` 1.5 to 1.8. The reviewer exported into `/tmp/review`, checked and rendered on its own, and approved. The arm strain figures are estimates.

Not exercised: a rejection, executor and reviewer messaging each other, parallel pairs, and the sub-session nesting in the UI.

## 3c. Deliverables: PASS

- `/workspace/demo`, branch `max-length`: `pytest` 20 passed (rerun by the tester); working tree clean.
- `/workspace/cable_clip`: `cad-check` on copies of the STL and 3MF passed (watertight, 1 body, 40.00 x 20.00 x 10.00 mm, thinnest wall 1.32 mm, overhang 0 mm2). STEP is present and the PNG is a valid 4-view render.
- Renders for the user: [before review](live-test-v1/cable_clip-first.png), [after review](live-test-v1/cable_clip-reviewed.png).
- The clip has not been test-printed. The screw mounting (2 x M3) is the agent's assumption.

## Problems and suggested fixes

1. **[infra] The UI is reachable from the LAN without a login.** The gateway is published on <LAN IP>:8504 instead of the default 127.0.0.1, and pi-web has no inbound auth. This test registered machines and drove agents from that address with no credentials. Anyone on the LAN can do the same, including running shell commands in agents whose environment holds the subscription token. The README (Gateway access) documents this. Fix, if the LAN is not fully trusted: go back to localhost with a tunnel or Tailscale, or put an authenticating proxy in front. This is the owner's decision.
2. **[base] Orchestrators keep non-trivial work to themselves.** "Handle questions and small, obvious changes yourself" wins over the criteria below it. Fix: state that if any criterion applies, the task is delegated even when it looks easy, and that a new deliverable the user will rely on is never "small".
3. **[type: 3d] No explicit review requirement for new parts.** Fix: add to the work loop that every new or functionally changed part gets an independent review before delivery.
4. **[type: coder] The reviewer missed a declared-version incompatibility.** Fix: add to the review criteria that the change must hold on every runtime version the project declares, and say which were not run.
5. **[base] Dependent tool calls were issued in parallel.** Both orchestrators called `yield_to_subsessions` in the same step as the reviewer spawn and got "no tracked subsessions are working" before retrying. The first cad run also read a render before it had been regenerated, and noticed. Fix: add to the `delegate` skill's pitfalls that yield comes only after the spawn has returned, and to the 3d practices that export, render and viewing run in sequence.
6. **[type: coder] A new repository had no `main` commit.** The agent ran `git init` and committed only on feature branches, so there is no base to diff or merge into. Fix: say that a new project starts with an initial commit on `main`, then branches.
7. **[infra] Extra delegation-like skills.** `relay`, `relay-runner` and the pi-web `workflows` package sit beside `delegate`. No confusion was seen. Consider removing them from `packages` unless wanted.
8. **[infra] Machine registration is manual.** Consider having deploy register each agent in the gateway.
