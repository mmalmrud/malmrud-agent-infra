---
name: delegate
description: Using pi-web sub-sessions for executor and reviewer sub-agents. Read before delegating a task.
---
# Delegating with pi-web sub-sessions

The roles, brief, task folder, pair loop and quality gate are in your global instructions. This covers what pi-web offers.

If you have these tools, you can run a separate agent. Delegating under your global instructions needs no request from the user.

## Tools
- `spawn_subsession`: start a tracked sub-agent from a prompt.
- `yield_to_subsessions`: wait until a sub-agent goes idle or fails.
- `check_subsession`, `read_subsession`, `list_subsessions`: see status, output and transcript.
- `manage_subsession`: stop, resume with further instructions, or archive.
- `send_session_message`: message another session, such as the other half of a pair.

## Checklist for a pair
- The prompt states the role and points to the brief: a sub-session has no other instructions of its own.
- Executor and reviewer know how to reach each other, and the round limit.
- The verdict ends up in the task folder, and you have read it and the result before accepting.
- Finished sub-sessions are archived.

## Pitfalls
- Wait for a helper only after the request that starts it has returned. Waiting issued alongside the start can find nothing running yet.
- "Idle" is not "done": judge from the output. You are also notified in the middle of a pair's loop. Don't poll.
- Sub-sessions share your working directory and cannot spawn their own.
- Spawning needs a working directory inside a registered pi-web project (`/workspace` is registered at first start).
- Restarting the session daemon kills running sub-sessions; continue from the task folder.
- Sub-sessions should run on your model and thinking level unless the user asks otherwise.
