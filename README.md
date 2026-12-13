# redrover
*Red rover, red rover, send my memory over.*

A Claude Code plugin that saves a **rover**, a snapshot of where a piece of work stands, so a fresh
session can pick it up without the old conversation.

## Commands

```
/redrover:create [focus]                          # save a rover of the current work
/redrover:list                                    # show this project's newest rovers, newest first
/redrover:resume [timestamp | words from title]   # load the newest rover, or a chosen one
/redrover:prune [all | timestamps | title words]  # delete all or chosen rovers, after confirming
```

## Settings

| Variable | Default | Effect |
|---|---|---|
| `DEFAULT_ROVERS_PER_PROJECT` | `10` | How many rovers `/redrover:list` shows, newest first, of every status. Must be a positive whole number. |

Set it in your environment, or in `settings.json`:

```json
{ "env": { "DEFAULT_ROVERS_PER_PROJECT": "20" } }
```

## Install

From a local clone:

```
/plugin marketplace add /path/to/redrover
/plugin install redrover@redrover
```

For development, load it for one session without installing: `claude --plugin-dir /path/to/redrover`.

## What's here

| Path | Purpose |
|---|---|
| `.claude-plugin/plugin.json` | Plugin manifest; `name` sets the `redrover:` command namespace |
| `.claude-plugin/marketplace.json` | Lets this repo act as its own marketplace for `/plugin install` |
| `skills/create/SKILL.md` | `/redrover:create`: gathers context, composes the rover, links it to a rover it continues, saves it |
| `skills/list/SKILL.md` | `/redrover:list` |
| `skills/prune/SKILL.md` | `/redrover:prune`: picks all or chosen rovers, asks "Are you sure…?", then deletes |
| `skills/resume/SKILL.md` | `/redrover:resume`: finds a rover, checks drift, summarizes, asks before continuing |
| `scripts/redrover.sh` | Reads, writes and deletes every rover and gathers repo state for `create`; the only thing that touches rover files |
| `hooks/hooks.json` | Registers the SessionStart hook |
| `hooks/session-start.sh` | SessionStart hook that reminds Claude when saved rovers exist |
| `tests/` | Tests for the script and the hook |

## How it works

- **Where:** `~/.claude/projects/<project>/redrover/`, next to Claude Code's own transcripts and
  `memory/`. `<project>` is the git repo root (or the current folder outside git) with every
  byte other than an ASCII letter or digit replaced by `-` (so a non-ASCII path can differ from
  Claude Code's own folder name), and every subfolder of a repo shares one rover folder. Rovers
  never land inside a repo.
- **Files:** `rover-YYYYMMDD-HHMMSS.md`, local time. Frontmatter records the title, status
  (`in-progress` or `done`), creation time, project, branch, commit and session; the body follows a
  fixed set of sections, with Failed Approaches always present.
- **Session:** `save` stamps `session` from `CLAUDE_CODE_SESSION_ID`, which Claude Code sets in Bash
  commands (`none` outside Claude Code; a value that isn't letters, digits and `-` is rejected).
  When a rover turns out too thin, `resume` points to `claude --resume <session>` for the full
  conversation, which works until Claude Code cleans up old transcripts (`cleanupPeriodDays`).
- **Open questions and guesses:** `create` marks items that need the user's decision
  **(waiting on user)** and anything not checked in the session **(unverified)**. `resume` lists
  the waiting items in its summary, gets an answer before working on them, and checks unverified
  claims before relying on them. Current State also records what matters outside the repo: other
  repos, pull requests, tickets, running services.
- **Status:** says whether a rover has been picked up yet. `save` stamps every new rover
  `in-progress`, since it exists to be resumed; input that sets a status is rejected. `resume`
  marks a rover `done` once the user confirms continuing from it, and `save` marks the rover a new
  one supersedes `done`. Both rewrite only the frontmatter `status:` line, through a temp file and
  `mv`, so a failure never leaves a half-written rover.
- **Supersedes:** when a new rover continues an `in-progress` one, `create` adds
  `supersedes: <timestamp>` to the new rover's frontmatter. Claude decides from the three newest
  rovers that `redrover.sh context` lists, without asking. `save` then marks the old rover `done`
  in the same call and prints `marked done: <path>`, so the step can't be forgotten. The link
  lives in the newer rover; the older one only has its status changed. `save` rejects, before
  writing anything, a `supersedes` that names no rover in the project or one with no status line.
  `create` reports the link, or a likely duplicate it didn't link.
- **Plans and size:** `create` keeps the plan the work follows: a plan file's path and next step,
  or the remaining steps verbatim when the plan lives only in the conversation, and exactly where a
  half-done step stopped. Work completed in earlier rovers is summarized in a line or two, so a
  chain of rovers doesn't grow with each save; earlier decisions and failed approaches are kept,
  one short line each.
- **Listing:** `list` shows the newest `DEFAULT_ROVERS_PER_PROJECT` rovers (default 10), `done`
  ones included so they can be resumed again. There is no status filter. `find`, and so `resume`
  and `prune`, still search every rover, so an older one can be reached by timestamp or title.
  It ends by pointing to `/redrover:resume` to load a rover and `/redrover:prune` to remove one,
  and adds no commentary.
- **Pruning:** `prune` asks whether to remove all rovers or which ones, then asks "Are you sure you
  want to remove …?" and deletes only after a yes. `redrover.sh delete <file>...` checks every
  path is a rover in this project's folder before removing any; `redrover.sh delete --all`
  removes every rover file in the folder, malformed ones included.
- **Finding one:** `resume` matches a timestamp prefix (`20261211`, `20261211-1430`) or every word
  of the query anywhere in the title, in any order, ignoring case.
- **Resume** reports drift since the rover (new commits, a branch change, rewritten history,
  uncommitted changes, a newer rover that supersedes it), summarizes it, and asks before
  continuing. One call, `redrover.sh load [query]`, finds the rover and prints its path, its drift
  and then the rover itself; when several match it prints their rows and exits 3.
- **Fixed records:** the plugin never edits a rover's body or its stamped fields, and only `prune`
  deletes a rover. Status is the only thing that changes after a save, and only through
  `set-status`.
- **Who can run what:** Claude can run `list` and `resume` on its own when you ask in plain words
  ("show my rovers", "resume the parser work"). `resume` still asks before continuing, and only
  marks a rover `done` after you say yes. `create` and `prune` set `disable-model-invocation`, so
  they run only when you type them: Claude never saves or deletes rovers on its own.
- **Reminder at session start:** `hooks/hooks.json` registers `hooks/session-start.sh` for
  `startup`, `clear` and `compact` (not `claude --resume`), with a 10-second timeout. If the project
  has rovers, it shows an on-screen message (`systemMessage`) with how many there are and which is
  newest, and gives Claude the same facts as context (`additionalContext`) with an instruction to
  mention them in its first reply, because Claude Code doesn't reliably display a SessionStart
  `systemMessage` (it showed nothing after `/clear`). Claude skips the mention when the first
  message is itself a `/redrover:` command, which already covers it; the hook runs before that
  message exists, so it can't decide this itself. It prints nothing otherwise, never stops a
  session from starting, and reads only the newest rover so it stays fast.
- **Few permission prompts:** every rover read and write goes through `scripts/redrover.sh`, which
  each skill pre-approves with `allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh:*)`,
  and nothing else. In manual mode, `create`'s save step can still prompt, depending on what the
  rover contains; choose "don't ask again" for `redrover.sh save` or use auto mode to skip it.
  `create` gets git status, diff stats and recent commits from `redrover.sh context`, along with
  the newest rovers, rather than running git itself. Status and each diff stat are capped at 50
  lines plus a `... N more` line (a stat keeps its files-changed summary), so a repo with hundreds
  of changed files doesn't flood the context. Claude Code expands `${CLAUDE_PLUGIN_ROOT}`
  in that frontmatter, so the rule follows the plugin wherever it's installed. A command that wraps
  the script in shell variables, pipes, `;` or `&&` falls outside the rule and prompts, so each
  skill tells Claude to run every command on its own, exactly as written.
- **Cleanup:** Claude Code deletes old transcripts after `cleanupPeriodDays` (default 30). It
  removes the `.jsonl` files and leaves sibling folders alone: project folders whose transcripts
  were all cleaned up still keep `memory/` files that are months old, and `redrover/` sits right
  beside `memory/`. That's observed behavior, not documented behavior. If rovers ever go missing,
  change `rover_directory` in the script to a folder of its own.

## Tests

```
bash tests/test_redrover.sh
bash tests/test_redrover_hooks.sh
```

`claude plugin validate .` checks the manifests.
