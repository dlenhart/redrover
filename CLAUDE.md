# Project Instructions

These instructions apply only to this repo. The global instructions in `~/.claude/CLAUDE.md` still apply.

## Keep the README in Sync
- **Source of truth**: `README.md` is the source of truth for what this repo ships
- **Update with every change**: Whenever a skill, hook, script, plugin manifest or other config here is added, removed or changed, update `README.md` as part of the same change
- **Definition of done**: A change that isn't reflected in `README.md` is incomplete

## Plugin Layout
This repo is the `redrover` Claude Code plugin. Each skill is one command, `/redrover:<name>`.
Create only the folders something needs.

```
.claude-plugin/
  plugin.json       # manifest; name sets the redrover: namespace
  marketplace.json  # lets this repo be installed as its own marketplace
hooks/
  hooks.json        # hook registration; commands use ${CLAUDE_PLUGIN_ROOT}
  *.sh              # hook scripts, mode 755
scripts/            # executables shared by several skills, mode 755
skills/<name>/
  SKILL.md          # frontmatter and the full flow for /redrover:<name>
  scripts/          # executables only this skill runs, mode 755
  templates/        # files the skill fills in or copies
tests/              # tests for every script and hook
```

- **One command per skill**: a skill's flow lives in its `SKILL.md`; no subcommand routing
- **Refer to plugin files by `${CLAUDE_PLUGIN_ROOT}`**, in skill bodies, `allowed-tools` and `hooks.json`, never by an installed path
- **Shared rules are repeated in each SKILL.md**, so they are always in context without an extra file read
- **Scripts and hooks get tests** in `tests/`; skill prose is verified manually
- **Naming**: the saved record is a *rover*, stored in `~/.claude/projects/<project>/redrover/`
