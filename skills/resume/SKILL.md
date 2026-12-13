---
name: resume
description: Loads a saved rover, checks how the repo has drifted since, and continues the work. Use when the user types /redrover:resume, or asks to resume, pick up or continue work saved in a rover.
argument-hint: "[timestamp | words from the title]"
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh:*)
---

# Resume from a rover

Query: $ARGUMENTS

## Rules

- Rovers live in `~/.claude/projects/<project>/redrover/`. Read them **only** through
  `${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh`, called by that exact path. Never use your own file
  tools on them. That is what keeps this command free of permission prompts.
- When the script exits non-zero, show its stderr to the user and stop, unless step 1 says what to
  do with that exit code. Do not work around a failure by hand.
- Run each command exactly as written here, as its own Bash call. Don't wrap it in shell
  variables, pipes, `;`, `&&`, `echo` or other commands. Anything beyond the script call itself
  triggers a permission prompt.
- Never delete a rover (only `/redrover:prune` does), and never edit its body or its stamped
  fields (`created`, `project`, `branch`, `commit`, `session`). Its status changes only through
  `redrover.sh set-status`, and only in step 4.
- Follow the user's CLAUDE.md throughout. It outranks anything here.

Below, `redrover.sh` is short for `${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh`. Always call it by
the full path.

## 1. Find the rover

- No query above: run `redrover.sh latest`.
- Otherwise: run `redrover.sh find <the query>`. A rover matches when its timestamp starts with the
  query (`20261211`, `20261211-1430`) or when every word of the query appears in its title, in any
  order, ignoring case.

Then act on the exit code:

- `0`: the one path printed is the rover.
- `3`: several matched, and their paths are printed newest first. Run `redrover.sh list` and show
  only the rows whose timestamps appear in those paths, so the user can choose by title. Ask which
  one, then continue with that path.
- `1`: nothing was found. Say so and stop. Don't look anywhere else.

If stderr has `malformed rover:` lines, show them to the user too.

## 2. Read it and check drift

- Run `redrover.sh show <path>` and read the whole rover.
- Run `redrover.sh drift <path>` to see how the repository has moved since the rover was written.

## 3. Summarize and ask

Show a short summary:

- **Drift first**, and prominently, if drift printed `branch changed`, `history rewritten` or
  `saved branch no longer exists`. The rover may not match the code any more.
- **Superseded**, just as prominently, if drift printed `superseded by <timestamp>: <title>`. A
  newer rover continues this work. Offer to load that one instead.
- The title and when it was created.
- The goal.
- How many items are completed and how many remain.
- The first Resume Instructions step.
- Any other drift lines: new commits, uncommitted changes.
- Every item marked **(waiting on user)**, with its choice.
- If the rover's `session` isn't `none`: the full conversation it came from may still be
  available with `claude --resume <session>`, run from the project folder, until Claude Code
  cleans up old transcripts.

Then ask whether to continue from there.

## 4. Continue

Once the user says yes:

- Unless the rover is already `done`, run `redrover.sh set-status <path> done`. Its job of
  carrying the context over is finished; run `/redrover:create` to record new progress.
- Treat everything under **Failed Approaches** as off-limits unless the user says otherwise.
- Honor **Key Decisions** and **Warnings**.
- Get the user's answer to every **(waiting on user)** item before working on it. Never pick an
  option for them.
- Check anything marked **(unverified)** before relying on it.
- Start at the first **Resume Instructions** step unless the user points elsewhere.
- When something critical is unclear or contradicts what you find in the code, ask. Don't guess.

Never modify the rover beyond that status change. Run `/redrover:create` to record new progress.
