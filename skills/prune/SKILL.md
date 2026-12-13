---
name: prune
description: Deletes all of this project's rovers, or the ones the user picks, after asking them to confirm. Use when the user types /redrover:prune.
argument-hint: "[all | timestamps | words from a title]"
disable-model-invocation: true
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh:*)
---

# Prune rovers

Selection: $ARGUMENTS

## Rules

- Rovers live in `~/.claude/projects/<project>/redrover/`. Read and delete them **only** through
  `${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh`, called by that exact path. Never use your own file
  tools or `rm` on them. That is what keeps this command free of permission prompts.
- When the script exits non-zero, show its stderr to the user and stop, unless step 2 says what to
  do with that exit code. Do not work around a failure by hand.
- Run each command exactly as written here, as its own Bash call. Don't wrap it in shell
  variables, pipes, `;`, `&&`, `echo` or other commands. Anything beyond the script call itself
  triggers a permission prompt.
- **Never delete anything until the user has answered yes to the confirmation in step 3.** Any
  other answer, or no answer, deletes nothing.
- Never edit a rover or change its status.
- Follow the user's CLAUDE.md throughout. It outranks anything here.

Below, `redrover.sh` is short for `${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh`. Always call it by
the full path.

## 1. Show the rovers

Run `redrover.sh list` and show its output as is, along with any `malformed rover:` lines from
stderr. If it prints `no rovers for ...`, say so and stop.

## 2. Pick what to remove

If no selection is given above, ask the user whether to remove all rovers or which ones.

- **All**: every rover in this project, including older ones the list doesn't show and malformed
  ones. Nothing to look up.
- **Specific rovers**: for each timestamp or set of title words the user gives, run
  `redrover.sh find <that query>`.
  - `0`: the path printed is the rover.
  - `3`: several matched. Show the matching rows from the list and ask which ones the user means.
  - `1`: nothing matched. Say so and leave it out.

## 3. Confirm

Ask, and wait for the answer:

- For all: **Are you sure you want to remove all rovers?**
- For one: **Are you sure you want to remove rover `<timestamp>`: <title>?**
- For several: **Are you sure you want to remove these rovers?** followed by each one's timestamp
  and title.

If the answer isn't yes, say nothing was removed and stop.

## 4. Delete

- For all: run `redrover.sh delete --all`.
- Otherwise: run `redrover.sh delete <path> <path> ...` with every chosen path in one call.

The script checks every path before removing any. Report the `deleted:` lines it prints.
