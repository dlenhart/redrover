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
- Never edit or delete a rover. Each one is a fixed record.
- Follow the user's CLAUDE.md throughout. It outranks anything here.

Below, `redrover.sh` is short for `${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh`. Always call it by
the full path.

## 1. Gather

- Run `redrover.sh context`. It prints the git status, unstaged and staged diff stats, and the
  last five commits, or `not a git repository`.
- Go back over the conversation for:
  - the goal
  - what got done
  - what is left
  - what was tried and abandoned, and why
  - decisions and the reasons behind them
  - preferences the user stated
  - errors and how they were resolved

## 2. Compose

Frontmatter holds exactly two fields. The script adds `created`, `project`, `branch` and `commit`
itself, and rejects a rover that already sets them.

```
---
title: <one line naming the work>
status: <in-progress | blocked | done>
---
```

Then these sections, in this order. Leave out any section with nothing to say, **except Failed
Approaches**, which is always present and says `None` when nothing was abandoned.

1. **Goal**: what the work is for, in a sentence or two.
2. **Completed**: a checklist of finished items.
3. **Not Yet Done**: a checklist of what remains.
4. **Failed Approaches**: each thing tried, why it didn't work, and why the current direction is
   better. This is what stops the next session from walking into the same wall.
5. **Key Decisions**: a table of decision and rationale, including preferences the user voiced.
6. **Current State**: what works, what is broken, and what is uncommitted.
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
- Keep it tight. Someone resuming wants facts, not narrative.
- **Never write a secret value**: tokens, passwords, keys, connection strings. Replace each with
  `<redacted>`, even inside a quoted error.

## 3. Save

Pipe the rover to the script with a quoted heredoc, so nothing in it gets expanded:

```
${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh save <<'ROVER'
---
title: ...
status: ...
---
...
ROVER
```

If the body itself contains a line reading exactly `ROVER`, pick a different delimiter.

## 4. Report

Reply with the path the script printed, the title and the status. Nothing else is written, and
nothing is committed.
