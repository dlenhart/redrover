# redrover
*Red rover, red rover, send my memory over.*

A Claude Code plugin that saves a **rover**, a snapshot of where a piece of work stands, so a fresh
session can pick it up without the old conversation.

## Commands

```
/redrover:create [focus]                          # save a rover of the current work
/redrover:list                                    # show this project's rovers, newest first
/redrover:resume [timestamp | words from title]   # load the newest rover, or a chosen one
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
| `skills/resume/SKILL.md` | `/redrover:resume`: finds a rover, checks drift, summarizes, asks before continuing |
| `scripts/redrover.sh` | Reads and writes every rover and gathers repo state for `create`; the only thing that touches rover files |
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
  (`in-progress` or `done`), creation time, project, branch and commit; the body follows a
  fixed set of sections, with Failed Approaches always present.
- **Status:** says whether a rover has been picked up yet. `save` stamps every new rover
  `in-progress`, since it exists to be resumed; input that sets a status is rejected. `resume`
  marks a rover `done` once the user confirms continuing from it, and a superseding `create` marks
  the rover it continues `done`. `redrover.sh set-status <file> <status>` rewrites only
  the frontmatter `status:` line, through a temp file and `mv`, so a failure never leaves a
  half-written rover.
- **Supersedes:** when a new rover continues an `in-progress` one, `create` adds
  `supersedes: <timestamp>` to the new rover's frontmatter and then marks the old one `done`.
  Claude decides from the three newest rovers that `redrover.sh context` lists, without asking.
  The link lives in the newer rover; the older one only has its status changed. `save` rejects a
  `supersedes` that names no rover in the project, and `create` reports the link, or a likely
  duplicate it didn't link.
- **Finding one:** `resume` matches a timestamp prefix (`20261211`, `20261211-1430`) or every word
  of the query anywhere in the title, in any order, ignoring case.
- **Resume** reports drift since the rover (new commits, a branch change, rewritten history,
  uncommitted changes, a newer rover that supersedes it), summarizes it, and asks before
  continuing.
- **Fixed records:** the plugin never edits a rover's body or its stamped fields and never deletes a
  rover. Status is the only thing that changes after a save, and only through `set-status`.
- **Typed commands only:** every skill sets `disable-model-invocation`, so Claude never runs one on
  its own.
- **Reminder at session start:** `hooks/hooks.json` registers `hooks/session-start.sh` for
  `startup`, `clear` and `compact` (not `claude --resume`), with a 10-second timeout. If the project
  has rovers, it shows an on-screen message (`systemMessage`) with how many there are and which is
  newest, and gives Claude the same facts as context (`additionalContext`) with an instruction to
  mention them in its first reply, because Claude Code doesn't reliably display a SessionStart
  `systemMessage` (it showed nothing after `/clear`). Claude skips the mention when the first
  message is itself a `/redrover:` command, which already covers it; the hook runs before that
  message exists, so it can't decide this itself. It prints nothing otherwise, never stops a
  session from starting, and reads only the newest rover so it stays fast.
- **No permission prompts:** every rover read and write goes through `scripts/redrover.sh`. Each
  skill pre-approves it with `allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/redrover.sh:*)`,
  and nothing else. `create` gets git status, diff stats and recent commits from
  `redrover.sh context`, along with the newest rovers, rather than running git itself. Claude Code expands `${CLAUDE_PLUGIN_ROOT}`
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
