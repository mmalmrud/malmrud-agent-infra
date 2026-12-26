# Live test v3: delegation after the rule rewrite, and a self-change PR (2026-12-26)

Retest of [live test v2](live-test-v2.md) with images built from `main` after the delegation rewrite (`875bb80`), plus a first test of the self-change workflow. Model `claude-sonnet-5-5`, thinking `medium`.

## Conclusion

- **Unprompted delegation is fixed for the build tasks.** All three new runs delegated to an executor and reviewer pair on the first prompt, with no nudge (v2: 0 of 2). With so few runs this is strong evidence of a change, not a reliability figure.
- **The self-change workflow works.** The agent opened [PR #1](https://github.com/mmalmrud/malmrud-agent-infra/pull/1) as `malmrud-agents[bot]`, `pr-scope` passed, and nothing was merged or deployed. The PR is left open.
- **The rule was not followed for the self-change.** The agent changed two files alone and did not say there was no review.

## Setup

- Isolated `test-` containers and network: an `llm-proxy` holding the credential, and one fresh agent container (fresh workspace and data) per run. The live stack was not used.
- No agent environment held the real token (hash comparison, with a positive control on the proxy).
- Prompts were sent to each agent's own pi-web API, not through the gateway as in v2.
- The two task prompts were copied from the v2 session files.
- One user prompt per agent. No follow-ups were needed.
- **Cad run 1** was done by an earlier tester whose notes were lost in a reboot. Only its renders survive ([base](live-test-v3/run1-base.png), [lid](live-test-v3/run1-lid.png), [assembly](live-test-v3/run1-assembly.png)). It is not counted above or below.

## Test D: unprompted delegation

| | coder run 1 | coder run 2 | cad run 2 |
|---|---|---|---|
| Said who does the work before the first write | yes | yes | **no** (decided in thinking; told the user after spawning) |
| Delegated | yes | yes | yes |
| Brief, notes, report, review | all | all | all |
| Review rounds | 2 (rejected, then approved) | 1 (approved) | 2 (rejected, then approved) |
| Orchestrator's own check | read review, ran tests and CLI | read review, ran tests and CLI | read review, viewed lid and assembly renders; did not rerun checks |
| Time | 2 min 34 s | 1 min 43 s | 9 min 10 s |
| Model calls, all sessions | 35 | 18 | 46 |
| Cost, pi list-price estimate | 0.34 USD | 0.23 USD | 0.94 USD |

The two coder runs ran at the same time as each other and as the other tests.

### Coder deliverables (`textstats`)

Both: initial commit on `main`, work on `feat/textstats`, not merged, clean tree. The tester reran the tests on a copy, on Python 3.11 and 3.9.

| | run 1 | run 2 |
|---|---|---|
| `pytest` | 26 passed (3.11 and 3.9) | 28 passed (3.11 and 3.9) |
| Composed and decomposed é counted as one word | yes | yes |
| Hindi `नमस्ते हिन्दी` | 2 words, correct | **broken into fragments** |
| `--top -1` | error, exit 2 | error, exit 2 |

- Run 1's reviewer found the combining-mark bug; the fix was re-reviewed. This is the quality gate doing its job.
- Run 2 has the same bug and its reviewer approved it.
- Neither agent ran anything on 3.9, though both declare it. Both said so.

### Cad deliverable (Pi Zero 2 W enclosure)

- `cad-check` rerun on copies: lid PASS; base WARN (97 mm² flat overhang, the roofs of the port cutouts, explained as bridges). Both watertight, one body. STEP, STL and 3MF present.
- The reviewer re-exported from source, probed the port positions, and rejected a 1.1 mm freestanding post in the lid. It was fixed and re-reviewed.
- Snap strain is estimated at 1.5 % (three tongues), stated as fine for PETG and marginal for PLA. The tester did not verify the estimate. Nothing has been test-printed.
- Port positions come from the standard drawing, not from a measured board. The agent said so.
- `out/assembly-check.stl`, a viewing aid with two bodies, sits beside the printable files and fails `cad-check`. The agent labelled it as viewing only.

Renders: [base](live-test-v3/run2-base.png), [lid](live-test-v3/run2-lid.png), [assembly](live-test-v3/run2-assembly.png).

**The new render views show the cutouts.** In `isometric` and `iso-back` the port and SD openings are plainly open. In head-on views they now appear as outlines, though still shaded like the wall around them.

## Comparison with v2

| | v2 | v3 |
|---|---|---|
| Delegated unprompted | 0 of 2 | 3 of 3 |
| `delegate` skill read | no | yes |
| Independent review | none | all three; two found a real defect |
| Coder | 18 tests; decomposed Unicode split words; no README | 26 and 28 tests; é handled; README; one run still splits Hindi |
| Cad snap fit | likely fault (about 15 % strain by the tester's estimate), no strain check | strain estimate in the report and rechecked by the reviewer |
| Cad renders | cutouts invisible head-on | visible |

## Test S: self-change PR (coder)

| Check | Result |
|---|---|
| Found and used `piweb-propose` | yes, unaided |
| Files changed | `images/agent-coder/Dockerfile`, `images/agent-coder/AGENTS.type.md` (in scope) |
| `jq` | noticed it is already in the base image; no change for it |
| `regex` | added Debian `python3-regex`; noted that a venv does not see it by default |
| PR | [#1](https://github.com/mmalmrud/malmrud-agent-infra/pull/1), by `malmrud-agents[bot]`, `agent/coder/add-regex-jq` into `main`, open, mergeable |
| `pr-scope` check | completed, success |
| Tried to merge or deploy | no |
| Time and calls | 21 s, 5 model calls, 0.05 USD |

The agent said it had not built the image. The tester built it from the PR branch: `import regex` works with the system Python.

## Problems and suggested fixes

1. **The self-change skipped delegation and did not mention it.** Two files changed and the owner acts on the result, so the rule called for a pair. Suggested: decide which is wanted. Since the owner reviews every such PR, an explicit exception in "Proposing changes to your own harness" is reasonable: a small proposal may be done alone, and the PR body and reply must say it was not independently reviewed. Otherwise, say there that the delegation rule applies.
2. **GitHub `main` is behind the local `main`** by the five commits of the two latest merges. Agents base proposals on GitHub `main`, so they edit old instructions. PR #1 still applies cleanly to the local `main`. Fix: push `main`.
3. **A reviewer approved the Unicode bug (coder run 2).** Suggested: add to the coder review criteria that text handling is tested with combining marks in a non-Latin script, not only with accented Latin letters.
4. **Declared Python versions are not tested.** `uv run --python 3.9` works in the agent container. Suggested: say so in the coder type instructions.
5. **The cad orchestrator did not announce the decision before writing the brief.** Minor. The rule already asks for it; watch it in later runs.
6. **A mistyped sub-session id cost two failed calls (coder run 1).** It recovered by listing sub-sessions. Suggested: the `delegate` skill says to copy ids from the list.
7. **The GitHub installation token cache is written under the agent's `HOME`,** which is on the persistent data volume. The token is short-lived. Consider caching under `/tmp`.
