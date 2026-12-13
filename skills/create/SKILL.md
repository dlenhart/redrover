---
name: create
description: Saves a rover, a snapshot of where the current work stands, so a fresh session can pick it up. Use when the user types /redrover:create.
argument-hint: "[focus]"
disable-model-invocation: true
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh:*)
---

# Create a rover

Focus: $ARGUMENTS

Write a snapshot of where the current work stands, so a fresh session can pick it up without this
conversation. If a focus is given above, give that part of the work extra weight.

## Rules

- Rovers live in `~/.claude/projects/<project>/redrover/`. Read and write them **only** through
  `${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh`, called by that exact path. Never use your own file
  tools on them. That is what keeps this command free of permission prompts.
- When the script exits non-zero, show its stderr to the user and stop. Do not work around a
  failure by hand.
- Run each command exactly as written here, as its own Bash call. Don't wrap it in shell
  variables, pipes, `;`, `&&`, `echo` or other commands. Anything beyond the script call itself
  triggers a permission prompt.
- Never delete a rover (only `/redrover:prune` does), and never edit its body or its stamped
  fields (`created`, `project`, `branch`, `commit`, `session`). Its status changes only through
  `redrover.sh set-status`, and only in step 3.
- Follow the user's CLAUDE.md throughout. It outranks anything here.

Below, `redrover.sh` is short for `${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh`. Always call it by
the full path.

## 1. Gather

- Run `redrover.sh context`. It prints the git status, unstaged and staged diff stats and the
  last five commits (or `not a git repository`), then this project's three newest rovers under
  `== rovers`.
- Check those rovers. If one is `in-progress` and covers the same work as this
  session (usually the same branch and goal), this rover continues it: set `supersedes` to its
  timestamp. Decide this yourself; don't ask the user.
- Go back over the conversation for:
  - the goal
  - what got done
  - what is left
  - what was tried and abandoned, and why
  - decisions and the reasons behind them
  - preferences the user stated
  - errors and how they were resolved
  - the plan, if the work follows one

## 2. Compose

Frontmatter holds `title`, plus `supersedes` when step 1 found a rover this one continues. The
script adds `status`, `created`, `project`, `branch`, `commit` and `session` itself, and rejects a
rover that already sets them. Every rover is saved `in-progress`, because it is waiting to be picked up; resume
marks it `done`. The script also rejects a `supersedes` that names no rover in this project.

```
---
title: <one line naming the work>
supersedes: <timestamp of the rover this continues; leave the line out otherwise>
---
```

Then these sections, in this order. Leave out any section with nothing to say, **except Failed
Approaches**, which is always present and says `None` when nothing was abandoned.

1. **Goal**: what the work is for, in a sentence or two.
2. **Completed**: a checklist of finished items.
3. **Not Yet Done**: a checklist of what remains. Mark each item that needs a decision from the
   user before work can go on with **(waiting on user)**, and say what the choice is.
4. **Failed Approaches**: each thing tried, why it didn't work, and why the current direction is
   better. This is what stops the next session from walking into the same wall.
5. **Key Decisions**: a table of decision and rationale, including preferences the user voiced.
6. **Current State**: what works, what is broken, and what is uncommitted, plus anything outside
   the repo that matters: other repos, pull requests, tickets, running services, files elsewhere.
7. **Files to Know**: a table of repo-relative path and why it matters.
8. **Code Context**: signatures, data shapes and non-obvious logic, as code blocks rather than
   descriptions.
9. **Resume Instructions**: numbered steps with exact commands, what each should produce, and what
   to check when it doesn't.
10. **Setup Required**: tools, services, environment variables or credentials needed, by name only.
11. **Warnings**: traps the next session must not fall into.

How to write it:

- Quote error messages exactly.
- Use paths relative to the repo root.
- Show code; don't paraphrase it.
- **Mark what wasn't checked.** Anything this session assumed, inferred or carried over without
  verifying gets **(unverified)**, so the next session doesn't treat a guess as a fact.
- Keep it tight. Someone resuming wants facts, not narrative.
- **Keep the plan.** If the work follows a written plan, put its path in Files to Know and name
  the next step in Resume Instructions. If the plan exists only in the conversation, copy its
  remaining steps into Not Yet Done verbatim. If a step is half done, say exactly where it stopped:
  what is changed and what isn't.
- **Don't let rovers grow.** Work completed in earlier rovers gets a line or two in Completed;
  give detail only to this session's work and what is left. Keep every earlier Key Decision and
  Failed Approach, one short line each: they stop the next session from repeating them.
- **Never write a secret value**: tokens, passwords, keys, connection strings. Replace each with
  `<redacted>`, even inside a quoted error.

## 3. Save

Pipe the rover to the script with a quoted heredoc, so nothing in it gets expanded:

```
${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh save <<'ROVER'
---
title: ...
---
...
ROVER
```

If the body itself contains a line reading exactly `ROVER`, pick a different delimiter.

If the save succeeded and the rover sets `supersedes`, close out the rover it continues:
`redrover.sh set-status <path of that rover> done`. Its path is the rover folder (the save printed
it) plus `rover-<timestamp>.md`.

## 4. Report

Reply with the path the script printed and the title. If it supersedes a rover, name that rover's
timestamp and title and say it is now `done`. If a recent rover looked like the same work but you
didn't set `supersedes`, because it was already `done` or the match was unclear, say so, so the
user can spot a duplicate. Otherwise say nothing about superseding. Nothing else is written, and
nothing is committed.
