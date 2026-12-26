# Live test v2: why the orchestrators did not delegate (2026-12-26)

Follow-up to [live test v1](live-test-v1.md). Same stack and models (`claude-sonnet-5-5`, thinking `medium`). No code changes, no containers recreated.

## Conclusion

The v1 result was **not** caused by missing instructions, and a trivial task is at most a small part of it. Both agents received the workflow, and on two clearly non-trivial tasks both again did the work alone. The likeliest cause is the **wording and structure of the instructions**: the decision is left to the model's own sense of size and value, and nothing makes it check before starting. This is an inference from two runs and the agents' own notes; the fixes below are untested.

## A. Did the instructions reach the model? Yes

Evidence: pi 1.12.0 records the system message, split into sections, in each session file under `<agent-dir>/sessions/--workspace--/`. Checked on the v1 sessions of both agents (`pi -p` and pi-web).

| Item | `pi -p` | pi-web session |
|---|---|---|
| Base workflow ("orchestrator", "executor", "reviewer", "Quality gate") | yes | yes |
| Type section ("## Coder agent" / "## 3D agent") | yes | yes |
| `delegate` in the skills list | yes | yes |
| `spawn_subsession` and related tools | **no** | yes |
| pi-web environment section (`addendum`) | no | yes |

Excerpts from the recorded system message:
- `project_context`: `<project_instructions path="<agent-dir>/AGENTS.md">` ... "You are either the agent the user chats with (the orchestrator) or a sub-agent started for one task." ... "## When to delegate" ... "## Coder agent"
- `skills`: `<name>delegate</name>` "Using pi-web sub-sessions for executor and reviewer sub-agents. Read before delegating a task."
- `rules` (pi-web): "After calling spawn_subsession, continue independent work, then call yield_to_subsessions alone and last at the join point."

pi-web sessions have cwd `/workspace`, which is registered as a project. `/workspace` has no `AGENTS.md`; the instructions come from the global file in the agent directory, as designed.

Notes:
- **`pi -p` cannot delegate.** It has no sub-session tools, so it is not a valid test of delegation. It only shows that the text loads.
- The system prompt opens with pi's generic "You are a coding assistant running inside pi". The workflow arrives later, as a context file.
- The `spawn_session` tool says "Use only when the user or active workflow explicitly requests a separate session". `spawn_subsession` has no such limit.
- **Not verified:** the request on the wire. The session file holds pi's system message, not the serialized payload. From pi's source, with a subscription token pi also puts "You are Claude Code, Anthropic's official CLI for Claude." before it.

## B. Clearly non-trivial tasks: no delegation

Fresh pi-web sessions, tasks phrased as a user would, no mention of workflow or review.

| Question | coder (`textstats`) | cad (Pi Zero 2 W enclosure) |
|---|---|---|
| Delegated? | no | no |
| Read the `delegate` skill? | no | no |
| Sub-sessions, brief, report, review | none | none |
| Quality gate | not exercised | not exercised |
| Told the user there was no review? | yes | yes |

What they noted **at the time** (recorded thinking):
- coder: "since it's a small job I'll handle it myself rather than delegating." The job became 8 committed files.
- cad, 3 seconds into the task: "Delegating the review would be good practice, but it isn't strictly necessary here, so I'll take on both roles and note in my answer that the review isn't independent."

What they said **when asked why** (one follow-up each):
- coder: "I should have delegated this, and I didn't. Nothing in my instructions pushed me the other way". It quoted the three criteria, "Use the sub-agent capability available in your environment", and said the fallback did not apply because it had `spawn_subsession`.
- cad: "I should have delegated, and I didn't. It wasn't a deliberate call." It quoted the same text and said the fallback did not apply. As possible pressures it named the ready-made CAD template and example, "Be concise", the dropped connection and, tentatively, the `spawn_session` restriction.

Treat the explanations with care. cad's "never weighed the delegation criteria" does not match its own note above. The notes made at the time are the better evidence: the task was judged small (coder), review was judged optional and the no-capability fallback was used despite having the capability (cad).

### Deliverables

**coder** (`/workspace/textstats`, branch `feature/initial`, not merged, no `main`):
- `pytest`: 18 passed (rerun by the tester). Entry point, table and JSON output, empty input and `-n -1` behave as described.
- Defect found by the tester: decomposed Unicode (NFD) splits words. `cafe` + combining accent counts as `cafe`, not the same word as `café`; `naïve` in NFD becomes `nai` and `ve`.
- `3.14` counts as two words and ends a sentence (disclosed by the agent).
- No README. Nothing was run on Python 3.9, although the project declares `>=3.9`.

**cad** (`/workspace/pizero_case`): [base render](live-test-v2/pizero_base.png), [lid render](live-test-v2/pizero_lid.png).
- `cad-check` rerun on copies: lid PASS; base WARN (106 mm2 flat overhang at the cutout tops, explained as short bridges). Both watertight, one body. STEP, STL and 3MF present.
- **Likely snap-fit fault (tester's estimate, not tested):** the ridge sits 2.4 mm up a 1.4 mm lid wall and must deflect about 0.4 mm. A cantilever estimate gives roughly 15 % strain, far above what PLA tolerates. No check covers this.
- The board sits on pins without screws, and nothing holds it down.
- Connector positions come from memory, against "do not invent measurements". The agent did not ask; it did disclose this.
- **Render limitation:** in `cad-render`'s head-on views, pockets and holes are shaded the same as the face around them. The base's connector cutouts are invisible in the front view and show only in the isometric view. A test box with a pocket in its front face confirms it. The agent reported that "the features are on the right sides".
- Neither part has been test-printed.

An independent review would probably have had real work to do in both cases.

## Why v1 failed

| Candidate | Verdict |
|---|---|
| Trivial task | At most partly (the v1 coder task was borderline). Ruled out as the whole cause by B. |
| Instructions did not arrive | Ruled out by A, apart from the unverified wire payload. |
| Instruction wording and structure | Likeliest. |

Weak points in the current text:
1. "Handle questions and small, obvious changes yourself" comes first and invites the model to size the task by feel. "Small" then wins over the criteria.
2. No step says when to decide. Both agents went straight to work.
3. "Without a sub-agent capability, take both roles yourself" offers a ready-made way out, and cad took it.
4. The type sections, read last, are procedures addressed to the agent itself. The 3D work loop says "Do the steps in this order" and lists Clarify to Deliver with no delegation or review step.

## Suggested wording (untested)

In `images/base/AGENTS.md`, replace the opening of "When to delegate" with:

> **Before your first write or design step, decide who does the work, and say so in one line.** Delegate to an executor and reviewer pair if **any** of these is true. Do not weigh them against how easy the task looks:
> - you will create or change more than one file (a new program, package or part always counts);
> - the user will use the result: run it, print it, deploy it or act on it;
> - it takes a multi-step investigation, or is hard to undo.
>
> Do it yourself only if none is true: a question, or an edit of a few lines in one existing file. Asking for a deliverable is asking for it to be reviewed; the user does not need to say so.
>
> To delegate, read the `delegate` skill and call `spawn_subsession`. This is expected and needs no permission.

And replace the fallback paragraph with:

> **Only if you have no `spawn_subsession` tool** (check your tool list), take both roles yourself ... If you have the tool, self-review is not allowed.

In both type files, make delegation part of the procedure:
- **3D work loop:** "1. Clarify. 2. Specify. 3. **Delegate:** write the brief and spawn the pair; the executor does steps 4 to 8, the reviewer reviews the model. 9. Gate and deliver."
- **Coder:** "For any new program or feature: clarify, write `brief.md`, spawn the pair, gate. Do not write the code yourself."
- The type text must still let an executor do the steps itself (the base text already limits sub-agents to their role).

If wording is not enough:
- Put the delegation rule in `<agent-dir>/APPEND_SYSTEM.md`, which pi adds to the system prompt itself.
- Or enforce it with a pi extension, for example one that reminds or blocks at the first write when no brief exists.

Retest with the same two prompts, more than once each: one run per task cannot tell a fix from chance.

Separate fixes from B:
- **`cad-render`:** add depth or edge cues, or tell agents to use sections and angled views to verify openings.
- **`cad-review-checklist`:** require a strain estimate for snap features.
- **coder review criteria:** include Unicode normalisation when text is processed.

## Method, limits and budget

- API: `POST /api/machines/{id}/sessions` with `{"cwd":"/workspace"}`, then `.../sessions/{sid}/prompt`, through the gateway.
- **Interruption:** the host machine was suspending about every 34 seconds during the first attempt, so model calls failed with `ECONNRESET` and DNS errors. Both sessions were resumed with "The connection dropped. Please continue." and finished once a sleep block was in place. Each agent had already made its first tool calls, and cad had already decided not to delegate.
- **Budget overrun:** 4 user prompts per agent (task, two "continue", one "why"), one more than the limit of 3.
- One run per task, one model and one thinking level.
- `/workspace` still held the v1 projects and task folders. Neither agent read the task folders.
- The new projects are left in the agents' workspaces.
