#!/usr/bin/env bash
# SessionStart hook: tells a new session that this project has saved rovers.
# It prints one JSON object: systemMessage for the screen and additionalContext for Claude.
# Claude Code doesn't reliably display a SessionStart systemMessage (nothing showed after
# /clear), so additionalContext tells Claude to pass the reminder on in its first reply.
# The hook runs before the first prompt, so only Claude can tell whether that prompt is a
# /redrover: command that makes the reminder redundant.
# A reminder must never stop a session from starting, so every path exits 0 and errors
# print nothing.

set -u

rover_script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/scripts/redrover.sh"

session_directory=$(jq -r '.cwd // empty' 2>/dev/null) || exit 0
[[ -n "$session_directory" ]] || exit 0
cd "$session_directory" 2>/dev/null || exit 0

summary=$("$rover_script" summary 2>/dev/null) || exit 0
IFS=$'\t' read -r rover_count newest_timestamp newest_status newest_title <<<"$summary" || exit 0
[[ -n "$newest_title" ]] || exit 0

reminder=$(printf 'This project has %s saved rover(s). Newest: %s (%s, %s)' \
  "$rover_count" "$newest_title" "$newest_timestamp" "$newest_status")

# jq escapes titles containing quotes or backslashes; stdout must be nothing but this object.
jq -cn --arg reminder "$reminder" '{
  systemMessage: ($reminder + ". Run /redrover:resume to load it or /redrover:list to see all."),
  hookSpecificOutput: {
    hookEventName: "SessionStart",
    additionalContext: ($reminder + ". The user may not have seen this on screen. Mention it once at the start of your first reply, with the suggestion to run /redrover:resume to load it or /redrover:list to see all. Skip the mention if the first message is itself a /redrover: command, which already covers it.")
  }
}' 2>/dev/null || exit 0
exit 0
