# Next task (in progress): base image v1 plus the first two agents

The user asked for this on 2026-12-26. On resume, the lead continues from here.

## Request
1. **Base agent image.** Identify the common dependencies for all agents and put them in `images/base`.
2. **General workflow in the base instructions** (`images/base/AGENTS.md`), inherited by every agent. It must not assume any implementation, model or purpose:
   - An **orchestrator** chats with the user and delegates non-trivial tasks to sub-agents.
   - Sub-agents work in **pairs**: an implementer (doer or executor) and a reviewer.
   - The orchestrator is the **quality gate**. It reads the reviewer's report and decides whether the result is good enough to merge or keep.
3. **Coder agent**: type `images/agent-coder`.
4. **3D modelling agent**: type `images/agent-3d`, code-CAD for 3D printing. Toolchain: build123d/CadQuery and OpenSCAD, exporting STL/STEP/3MF, with headless renders for review.
5. **Try them out** by building and running both on this PC.
6. **Usage limit.** If a usage limit gets close (around 90%), set a timer to continue the work 2 minutes after the limit resets.

## User's answers
- 3D: code-CAD for printing, not Blender.
- Docker: the user re-logged in, but this Claude process still has the old groups. Restart Claude Code from a new terminal.
- Live test: health checks only, no model calls and no API key. Check the build, start, healthcheck, gateway reachability and that the tools are present.

## Constraints
- This PC has 4 CPUs and about 7 GB RAM. Run at most 1–2 pairs, and never run docker builds in parallel.
- Research first: does pi support sub-agents? Check its extensions, a subagent example, or the SDK. The workflow text must be achievable in pi.
- Per the global CLAUDE.md, use implementer/reviewer pairs. The ownership map goes in `.claude/team-brief.md`.

## Extra requirements for the 3d agent (user, 2026-12-26)
- `images/agent-3d/AGENTS.type.md` gets its own **general 3D workflow**, written for weaker models: explicit and step by step. It covers:
  - best practices;
  - a main work loop: clarify the requirements and dimensions, model parametrically, export, render, check, then iterate;
  - mandatory checks before reporting: dimensions against spec, watertight/manifold, wall thickness, overhangs and supports, print-bed fit, tolerances for fits, and units in mm;
  - the deliverables: source, STL/3MF/STEP and preview renders.
- Add pi **skills** relevant to the work (once research confirms pi's skill format and location), for example:
  - build123d modelling patterns;
  - OpenSCAD patterns;
  - export and render;
  - printability checks;
  - fits and tolerances;
  - a review checklist for the reviewer role.
- Anything else the lead judges relevant, such as helper scripts for render and checks and an example part as a smoke test.

## Status (2026-12-26, at the usage limit)
- DONE and merged:
  - base phase 1 and phase 2 (4a3213d): deps, git identity, skills layering, /workspace project, mechanism-agnostic AGENTS.md;
  - agent-coder (02cf7a6).
- IN PROGRESS: pair/3d (impl-3d / rev-3d). The image build was running. Merge it once approved.
- TODO after 3d:
  - rebuild agent-coder on the new base and drop its duplicate uv/apt packages and its git-config recipe in AGENTS.type.md (the what-not-how rule);
  - `scripts/build`'s generated overlay Dockerfile should also copy `skills/` to `/opt/piweb/skills.agent/`;
  - run the full suite, then give the user the final report.
- UPDATE: impl-3d committed 719749e on pair/3d, built and self-tested at 3.22 GB. It is NOT yet approved: rev-3d is reviewing it. On resume, get rev-3d's verdict, then merge. Renders are in .claude/worktrees/agent-af3d050a5b89e4dfb/images/agent-3d/TESTING/.
- UPDATE: pair/3d (e73e9e3) is MERGED. On resume: rebuild agent-3d and agent-coder on the new base under the lock, rerun the health check, the 3d example end to end and the full suite, then do the remaining TODOs (coder cleanup, overlay skills in build) and give the final report. Shut down rev-3d.
- UPDATE: the finish pair (impl-finish / rev-finish, branch pair/finish) is running the coder cleanup, the overlay skills in scripts/build, and the rebuild and verify of all images plus the full suite. On resume: merge its approved commit, run the suite, give the final report, and delete the watchdog cron.
- UPDATE: impl-finish committed c01f740 on pair/finish. All images were rebuilt on the new base and every check passed. It is waiting for rev-finish's verdict. On resume: merge once approved, run the suite, give the final report, delete the watchdog.
- DONE (2026-12-26): pair/finish merged. Full suite green: netns 10/0, all tests/*.sh, shellcheck. Images rebuilt: base 1.06G, coder 1.55G, 3d 3.22G. Watchdog deleted. Task complete.
