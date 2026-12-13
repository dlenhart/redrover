---
name: list
description: Lists this project's newest saved rovers, newest first. Use when the user types /redrover:list, or asks to see their saved rovers or what work was saved earlier.
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh:*)
---

# List rovers

## Rules

- Rovers live in `~/.claude/projects/<project>/redrover/`. Read them **only** through
  `${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh`, called by that exact path. Never use your own file
  tools on them. That is what keeps this command free of permission prompts.
- When the script exits non-zero, show its stderr to the user and stop. Do not work around a
  failure by hand.
- Run each command exactly as written here, as its own Bash call. Don't wrap it in shell
  variables, pipes, `;`, `&&`, `echo` or other commands. Anything beyond the script call itself
  triggers a permission prompt.
- Never edit or delete a rover. This command never changes a status either. Only
  `/redrover:prune` deletes rovers.
- Follow the user's CLAUDE.md throughout. It outranks anything here.

## Flow

Run `${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh list` and show its output to the user as is, along
with any `malformed rover:` lines from stderr. It lists the newest rovers of every status, 10 unless
the user set `DEFAULT_ROVERS_PER_PROJECT`.

If there are rovers, end with:

Load one with `/redrover:resume <timestamp>` or `/redrover:resume <word from the title>`, or
remove one with `/redrover:prune <timestamp>`.

Add nothing else: no commentary or suggestions.
