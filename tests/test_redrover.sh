#!/usr/bin/env bash
# Runs redrover.sh against temporary repos and a temporary HOME and checks its output.

set -euo pipefail

project_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
redrover="$project_directory/scripts/redrover.sh"
test_root="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$test_root"' EXIT
export HOME="$test_root/home"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset REDROVER_TIMESTAMP CLAUDE_CODE_SESSION_ID
mkdir -p "$HOME"

current_test=""
fail() { printf 'FAIL: %s: %s\n' "$current_test" "$1" >&2; exit 1; }
begin() { current_test="$1"; cd "$test_root"; }
end() { printf 'PASS: %s\n' "$current_test"; }

# Captures stdout, stderr and the exit code of one redrover.sh call.
run() {
  code=0
  out="$("$redrover" "$@" 2>"$test_root/stderr")" || code=$?
  err="$(cat "$test_root/stderr")"
}
# Same as run, with stdin from the first argument.
run_with_input() {
  local input=$1
  shift
  code=0
  out="$(printf '%s' "$input" | "$redrover" "$@" 2>"$test_root/stderr")" || code=$?
  err="$(cat "$test_root/stderr")"
}
assert_code() { [[ "$code" == "$1" ]] || fail "expected exit $1, got $code (stderr: $err)"; }
assert_out() { [[ "$out" == "$1" ]] || fail "expected stdout [$1], got [$out]"; }
assert_out_has() { [[ "$out" == *"$1"* ]] || fail "expected [$1] in stdout [$out]"; }
assert_out_lacks() { [[ "$out" != *"$1"* ]] || fail "unexpected [$1] in stdout [$out]"; }
assert_err_has() { [[ "$err" == *"$1"* ]] || fail "expected [$1] in stderr [$err]"; }
assert_file_has() { grep -qxF -- "$2" "$1" || fail "expected line [$2] in $1"; }
assert_no_rovers() {
  local directory
  directory="$("$redrover" directory)"
  [[ -z "$(ls -A "$directory" 2>/dev/null)" ]] || fail "expected no rover files in $directory"
}

encode() { printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g'; }
make_repo() {
  mkdir -p "$1"
  git -C "$1" init -q -b main
  git -C "$1" config user.name Test
  git -C "$1" config user.email test@example.com
  git -C "$1" commit -q --allow-empty -m initial
}
commit_empty() { git commit -q --allow-empty -m "${1:-change}"; }
rover_text() {
  printf -- '---\ntitle: %s\n---\n%s\n' "$1" "${2:-## Goal\nShip it.}"
}
# Saves a rover in the current directory at a fixed timestamp and sets saved_path.
# Usage: save_at <timestamp> <title> [status] [body]. save always writes in-progress, so a
# done status is applied afterwards with set-status, the way resume does it.
save_at() {
  local timestamp=$1 title=$2 status=${3:-in-progress} body=${4:-}
  saved_path="$(rover_text "$title" "$body" | REDROVER_TIMESTAMP="$timestamp" "$redrover" save)" ||
    fail "save failed"
  if [[ "$status" != in-progress ]]; then
    "$redrover" set-status "$saved_path" "$status" >/dev/null || fail "set-status failed"
  fi
}

# --- directory ---

begin directory_encodes_repo_root
make_repo "$test_root/my_repo.v2"
mkdir -p "$test_root/my_repo.v2/sub/dir"
cd "$test_root/my_repo.v2/sub/dir"
run directory
assert_code 0
assert_out "$HOME/.claude/projects/$(encode "$test_root/my_repo.v2")/redrover"
[[ "$out" == *"-my-repo-v2/redrover" ]] || fail "unexpected encoding: $out"
end

begin directory_path_with_spaces
make_repo "$test_root/Novel Writer"
cd "$test_root/Novel Writer"
run directory
[[ "$out" == *"-Novel-Writer/redrover" ]] || fail "unexpected encoding: $out"
save_at 20261211-143005 "Spaces work"
run list
assert_out_has "Spaces work"
end

begin directory_outside_git
mkdir -p "$test_root/plain"
cd "$test_root/plain"
run directory
assert_out "$HOME/.claude/projects/$(encode "$test_root/plain")/redrover"
end

begin directory_does_not_create
mkdir -p "$test_root/untouched"
cd "$test_root/untouched"
run directory
[[ ! -e "$out" ]] || fail "directory created $out"
end

# --- save ---

begin save_writes_and_stamps
make_repo "$test_root/save"
cd "$test_root/save"
directory="$("$redrover" directory)"
code=0
out="$(rover_text T 'body line' | REDROVER_TIMESTAMP=20261211-143005 "$redrover" save 2>"$test_root/stderr")" || code=$?
err="$(cat "$test_root/stderr")"
assert_code 0
assert_out "$directory/rover-20261211-143005.md"
assert_file_has "$out" "branch: main"
assert_file_has "$out" "commit: $(git rev-parse HEAD)"
assert_file_has "$out" "project: $test_root/save"
assert_file_has "$out" "title: T"
assert_file_has "$out" "status: in-progress"
grep -q '^created: 2026-12-11T14:30:05[+-][0-9]\{4\}$' "$out" || fail "bad created line"
[[ "$(tail -n 1 "$out")" == "body line" ]] || fail "body changed"
[[ "$(head -n 1 "$out")" == "---" ]] || fail "frontmatter start moved"
end

begin save_collision_fails
cd "$test_root/save"
before="$(cat "$directory/rover-20261211-143005.md")"
code=0
rover_text Other | REDROVER_TIMESTAMP=20261211-143005 "$redrover" save >/dev/null 2>"$test_root/stderr" || code=$?
err="$(cat "$test_root/stderr")"
assert_code 1
assert_err_has "already exists"
[[ "$(cat "$directory/rover-20261211-143005.md")" == "$before" ]] || fail "first file changed"
end

begin save_rejects_bad_input
make_repo "$test_root/reject"
cd "$test_root/reject"
for input in \
  $'---\nstatus: done\n---\nbody' \
  $'---\ntitle: \nstatus: done\n---\nbody' \
  $'---\ntitle: T\nstatus: in-progress\n---\nbody' \
  $'---\ntitle: T\nstatus: done\n---\nbody' \
  $'title: T\nstatus: done\nbody' \
  $'---\ntitle: T\nstatus: done\nbody' \
  $'---\ntitle: T\nstatus: done\ncommit: abc\n---\nbody'; do
  run_with_input "$input" save
  assert_code 2
done
assert_no_rovers
end

begin save_body_with_rule_line
cd "$test_root/reject"
save_at 20261211-100000 "Rule line" done $'above\n---\nbelow\ntitle: wrong'
assert_file_has "$saved_path" "below"
[[ "$(grep -c '^commit: ' "$saved_path")" == 1 ]] || fail "stamped more than once"
end

begin save_detached_head
make_repo "$test_root/detached"
cd "$test_root/detached"
git checkout -q --detach
save_at 20261211-100000 Detached
assert_file_has "$saved_path" "branch: detached"
assert_file_has "$saved_path" "commit: $(git rev-parse HEAD)"
end

begin save_unborn_repo
mkdir -p "$test_root/unborn"
cd "$test_root/unborn"
git init -q -b main
save_at 20261211-100000 Unborn
assert_file_has "$saved_path" "branch: main"
assert_file_has "$saved_path" "commit: none"
end

begin save_outside_git
cd "$test_root/plain"
save_at 20261211-100000 Plain
assert_file_has "$saved_path" "branch: none"
assert_file_has "$saved_path" "commit: none"
end

# --- show ---

begin show_prints_file
cd "$test_root/plain"
run show "$saved_path"
assert_code 0
assert_out "$(cat "$saved_path")"
end

begin show_refuses_outside
cd "$test_root/plain"
run show /etc/passwd
assert_code 2
mkdir -p "$test_root/elsewhere"
cp "$saved_path" "$test_root/elsewhere/rover-20261211-100000.md"
run show "$test_root/elsewhere/rover-20261211-100000.md"
assert_code 2
run show "$(dirname "$saved_path")/../elsewhere/rover-20261211-100000.md"
assert_code 2
end

begin show_missing
cd "$test_root/plain"
run show "$(dirname "$saved_path")/rover-20200101-000000.md"
assert_code 1
end

begin unknown_subcommand
run frobnicate
assert_code 2
assert_err_has "usage:"
run
assert_code 2
end

# --- latest ---

begin latest_empty
make_repo "$test_root/listing"
cd "$test_root/listing"
run latest
assert_code 1
assert_err_has "no rovers for"
end

begin latest_picks_newest
cd "$test_root/listing"
save_at 20261210-090000 "Older work"
older_path=$saved_path
save_at 20261211-143005 "Fix: Parser crash" done
newer_path=$saved_path
run latest
assert_code 0
assert_out "$newer_path"
end

# --- find ---

begin find_timestamp_prefix
cd "$test_root/listing"
run find 20261211
assert_code 0
assert_out "$newer_path"
run find 2026121
assert_code 3
assert_out "$newer_path"$'\n'"$older_path"
end

begin find_title_case_insensitive
cd "$test_root/listing"
run find parser
assert_code 0
assert_out "$newer_path"
end

begin find_multi_word_query
cd "$test_root/listing"
run find PARSER crash
assert_code 0
assert_out "$newer_path"
end

begin find_title_with_colon
cd "$test_root/listing"
run find "fix: parser"
assert_code 0
assert_out "$newer_path"
end

begin find_no_match
cd "$test_root/listing"
run find nothing-like-this
assert_code 1
assert_err_has "no rover matches"
end

begin find_skips_malformed
make_repo "$test_root/malformed"
cd "$test_root/malformed"
save_at 20261211-120000 "Good one"
good_path=$saved_path
printf -- '---\nbranch: main\ncommit: none\n---\nno title\n' >"$(dirname "$good_path")/rover-20261211-130000.md"
run find good
assert_code 0
assert_out "$good_path"
assert_err_has "malformed rover:"
assert_err_has "missing title"
end

# --- list ---

begin list_empty
make_repo "$test_root/empty-list"
cd "$test_root/empty-list"
run list
assert_code 0
assert_out "no rovers for $test_root/empty-list"
end

begin list_newest_first_and_full_title
cd "$test_root/listing"
run list
assert_code 0
[[ "$(printf '%s\n' "$out" | sed -n 1p)" == TIMESTAMP* ]] || fail "missing header"
[[ "$(printf '%s\n' "$out" | sed -n 2p)" == "20261211-143005  done         main                  Fix: Parser crash" ]] ||
  fail "bad first row: $(printf '%s\n' "$out" | sed -n 2p)"
[[ "$(printf '%s\n' "$out" | sed -n 3p)" == 20261210-090000* ]] || fail "rows not newest first"
end

begin list_ignores_body_rule_line
cd "$test_root/reject"
run list
assert_out_has "done         main                  Rule line"
assert_out_lacks "wrong"
end

begin list_reports_malformed_keeps_others
cd "$test_root/malformed"
save_at 20261211-140000 "Second good"
run list
assert_code 0
[[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" == 3 ]] || fail "expected header and two rows: $out"
assert_out_has "Good one"
assert_out_has "Second good"
assert_err_has "rover-20261211-130000.md: missing title"
end

# --- drift ---

# Creates a fresh repo, cds into it, and saves a rover there.
drift_setup() {
  make_repo "$test_root/drift-$1"
  cd "$test_root/drift-$1"
  save_at 20261211-100000 "Drift $1"
}

begin drift_none
drift_setup none
run drift "$saved_path"
assert_code 0
assert_out "no drift"
end

begin drift_new_commits
drift_setup commits
commit_empty one
commit_empty two
run drift "$saved_path"
assert_out "2 commits since rover on main"
end

begin drift_branch_switch_not_rewrite
drift_setup switch
git checkout -q -b feature
commit_empty on-feature
run drift "$saved_path"
assert_out "branch changed: main -> feature"
assert_out_lacks "history rewritten"
end

begin drift_rewritten
drift_setup rewritten
git commit -q --amend --allow-empty -m rewritten
run drift "$saved_path"
assert_out_has "history rewritten: saved commit"
assert_out_has "is not on main"
assert_out_lacks "commits since"
end

begin drift_branch_deleted
make_repo "$test_root/drift-deleted"
cd "$test_root/drift-deleted"
git checkout -q -b feature
save_at 20261211-100000 "On feature"
git checkout -q main
git branch -q -D feature
run drift "$saved_path"
assert_out "branch changed: feature -> main"$'\n'"saved branch no longer exists: feature"
end

begin drift_uncommitted
drift_setup uncommitted
touch new-file
run drift "$saved_path"
assert_out "uncommitted changes present"
end

begin drift_detached
make_repo "$test_root/drift-detached"
cd "$test_root/drift-detached"
git checkout -q --detach
save_at 20261211-100000 Detached
git checkout -q main
commit_empty after
git checkout -q --detach
run drift "$saved_path"
assert_out "1 commits since rover on HEAD"
end

begin drift_unborn
mkdir -p "$test_root/drift-unborn"
cd "$test_root/drift-unborn"
git init -q -b main
save_at 20261211-100000 Unborn
touch new-file
run drift "$saved_path"
assert_code 0
assert_out "uncommitted changes present"
end

begin drift_not_git
cd "$test_root/plain"
run drift "$(dirname "$("$redrover" latest)")/rover-20261211-100000.md"
assert_code 0
assert_out "drift not checked: not a git repository"
end

begin drift_malformed
cd "$test_root/malformed"
run drift "$(dirname "$good_path")/rover-20261211-130000.md"
assert_code 1
assert_err_has "malformed rover:"
run drift "$(dirname "$good_path")/rover-20200101-000000.md"
assert_code 1
end

# --- review fixes ---

begin directory_same_in_every_locale
make_repo "$test_root/café proj"
cd "$test_root/café proj"
c_locale_directory="$(LC_ALL=C "$redrover" directory)"
utf8_locale_directory="$(LC_ALL=en_US.UTF-8 "$redrover" directory 2>/dev/null)"
[[ "$c_locale_directory" == "$utf8_locale_directory" ]] ||
  fail "locales disagree: [$c_locale_directory] vs [$utf8_locale_directory]"
[[ "$c_locale_directory" == *"-caf---proj/redrover" ]] || fail "unexpected encoding: $c_locale_directory"
end

begin find_numeric_title_word
make_repo "$test_root/numeric"
cd "$test_root/numeric"
save_at 20261211-100000 "Fix 404 errors: part 2"
numeric_path=$saved_path
run find 404
assert_code 0
assert_out "$numeric_path"
run find 2026
assert_code 0
assert_out "$numeric_path"
end

begin find_words_any_order
make_repo "$test_root/words"
cd "$test_root/words"
save_at 20261211-100000 "Login fix"
login_path=$saved_path
run find fix login
assert_code 0
assert_out "$login_path"
run find "fix login"
assert_code 0
assert_out "$login_path"
run find fix logout
assert_code 1
run find "   "
assert_code 2
end

# --- context ---

begin context_outside_git
mkdir -p "$test_root/context-plain"
cd "$test_root/context-plain"
run context
assert_code 0
assert_out "$(printf 'not a git repository\n== rovers\nnone')"
end

begin context_clean_repo
make_repo "$test_root/context-clean"
cd "$test_root/context-clean"
run context
assert_code 0
[[ "$out" =~ ^"== status"$'\n'"clean"$'\n'"== unstaged"$'\n'"none"$'\n'"== staged"$'\n'"none"$'\n'"== log"$'\n'[0-9a-f]+" initial"$'\n'"== rovers"$'\n'"none"$ ]] ||
  fail "unexpected clean context: [$out]"
end

begin context_unborn_branch
mkdir -p "$test_root/context-unborn"
cd "$test_root/context-unborn"
git init -q -b main
run context
assert_code 0
assert_out "$(printf '== status\nclean\n== unstaged\nnone\n== staged\nnone\n== log\nno commits yet\n== rovers\nnone')"
end

begin context_staged_unstaged_untracked
make_repo "$test_root/context-changes"
cd "$test_root/context-changes"
printf 'one\n' >tracked.txt
printf 'one\n' >staged.txt
git add tracked.txt staged.txt
git commit -q -m "add files"
printf 'two\n' >>tracked.txt
printf 'two\n' >>staged.txt
git add staged.txt
printf 'new\n' >untracked.txt
run context
assert_code 0
status_section=${out#*== status$'\n'}
status_section=${status_section%%$'\n'== unstaged*}
unstaged_section=${out#*== unstaged$'\n'}
unstaged_section=${unstaged_section%%$'\n'== staged*}
staged_section=${out#*== staged$'\n'}
staged_section=${staged_section%%$'\n'== log*}
[[ "$status_section" == *" M tracked.txt"* && "$status_section" == *"M  staged.txt"* &&
  "$status_section" == *"?? untracked.txt"* ]] || fail "status section wrong: [$status_section]"
[[ "$unstaged_section" == *"tracked.txt"* && "$unstaged_section" != *"staged.txt"* ]] ||
  fail "unstaged section wrong: [$unstaged_section]"
[[ "$staged_section" == *"staged.txt"* && "$staged_section" != *"tracked.txt"* ]] ||
  fail "staged section wrong: [$staged_section]"
end

begin context_log_limited_to_five
make_repo "$test_root/context-log"
cd "$test_root/context-log"
for number in 1 2 3 4 5 6 7; do commit_empty "change $number"; done
run context
assert_code 0
log_section=${out#*== log$'\n'}
log_section=${log_section%%$'\n'== rovers*}
[[ "$(printf '%s\n' "$log_section" | wc -l | tr -d ' ')" == 5 ]] ||
  fail "expected 5 log lines, got [$log_section]"
assert_out_has "change 7"
assert_out_has "change 3"
assert_out_lacks "change 2"
assert_out_lacks "initial"
end

begin context_rejects_arguments
make_repo "$test_root/context-arguments"
cd "$test_root/context-arguments"
run context extra
assert_code 2
assert_err_has "usage:"
end

begin context_lists_newest_three_rovers
make_repo "$test_root/context-rovers"
cd "$test_root/context-rovers"
save_at 20261211-100000 "First work"
save_at 20261211-110000 "Second work"
save_at 20261211-120000 "Third work" done
save_at 20261211-130000 "Fourth work"
run context
assert_code 0
rovers_section=${out#*== rovers$'\n'}
[[ "$(printf '%s\n' "$rovers_section" | wc -l | tr -d ' ')" == 3 ]] ||
  fail "expected 3 rover rows, got [$rovers_section]"
[[ "$rovers_section" == "20261211-130000"*"Fourth work"$'\n'"20261211-120000  done"*"Third work"$'\n'"20261211-110000"*"Second work" ]] ||
  fail "rover rows wrong: [$rovers_section]"
end

begin context_skips_malformed_rovers
make_repo "$test_root/context-malformed"
cd "$test_root/context-malformed"
save_at 20261211-100000 "Good work"
printf 'no frontmatter\n' >"$("$redrover" directory)/rover-20261211-110000.md"
run context
assert_code 0
rovers_section=${out#*== rovers$'\n'}
[[ "$rovers_section" == "20261211-100000"*"Good work" ]] || fail "rover rows wrong: [$rovers_section]"
assert_err_has "malformed rover:"
end

# --- supersedes ---

begin save_accepts_supersedes_and_marks_it_done
make_repo "$test_root/supersedes-ok"
cd "$test_root/supersedes-ok"
save_at 20261211-100000 "Login fix" in-progress "$(printf '## Notes\nstatus: in-progress')"
original_path=$saved_path
before="$(cat "$original_path")"
run_with_input "$(printf -- '---\ntitle: Login fix, part two\nsupersedes: 20261211-100000\n---\nbody\n')" save
assert_code 0
new_path="$(printf '%s\n' "$out" | sed -n 1p)"
[[ "$(printf '%s\n' "$out" | sed -n 2p)" == "marked done: $original_path" ]] ||
  fail "missing marked-done line: [$out]"
assert_file_has "$new_path" "supersedes: 20261211-100000"
assert_file_has "$new_path" "status: in-progress"
[[ "$(cat "$original_path")" == "${before/status: in-progress/status: done}" ]] ||
  fail "superseded rover changed beyond its status: [$(cat "$original_path")]"
[[ -z "$(ls -A "$(dirname "$original_path")" | grep -v '^rover-')" ]] || fail "temp file left behind"
end

begin save_supersedes_rejects_rover_without_status_before_writing
make_repo "$test_root/supersedes-no-status"
cd "$test_root/supersedes-no-status"
directory="$("$redrover" directory)"
mkdir -p "$directory"
printf -- '---\ntitle: Old\nbranch: main\ncommit: abc\n---\nbody\n' >"$directory/rover-20261211-100000.md"
run_with_input "$(printf -- '---\ntitle: Next\nsupersedes: 20261211-100000\n---\nbody\n')" save
assert_code 2
assert_err_has "superseded rover has no status line"
[[ "$(ls "$directory" | wc -l | tr -d ' ')" == 1 ]] || fail "a rejected save wrote a file"
end

begin save_rejects_bad_supersedes
make_repo "$test_root/supersedes-bad"
cd "$test_root/supersedes-bad"
save_at 20261211-100000 "Login fix"
for value in 20261211-999999 "" yesterday 20261211; do
  run_with_input "$(printf -- '---\ntitle: Next\nsupersedes: %s\n---\nbody\n' "$value")" save
  assert_code 2
done
run_with_input "$(printf -- '---\ntitle: Next\nsupersedes: 20261211-999999\n---\nbody\n')" save
assert_err_has "supersedes names no rover in this project: 20261211-999999"
run_with_input "$(printf -- '---\ntitle: Next\nsupersedes: yesterday\n---\nbody\n')" save
assert_err_has "supersedes must be a rover timestamp"
[[ "$(ls "$("$redrover" directory)" | wc -l | tr -d ' ')" == 1 ]] || fail "a rejected save wrote a file"
end

begin drift_reports_newest_superseder
make_repo "$test_root/supersedes-drift"
cd "$test_root/supersedes-drift"
save_at 20261211-100000 "Login fix"
original_path=$saved_path
printf -- '---\ntitle: Login fix, part two\nsupersedes: 20261211-100000\n---\nbody\n' |
  REDROVER_TIMESTAMP=20261211-110000 "$redrover" save >/dev/null
printf -- '---\ntitle: Login fix, part three\nsupersedes: 20261211-100000\n---\nbody\n' |
  REDROVER_TIMESTAMP=20261211-120000 "$redrover" save >/dev/null
run drift "$original_path"
assert_code 0
assert_out "superseded by 20261211-120000: Login fix, part three"
run drift "$("$redrover" directory)/rover-20261211-120000.md"
assert_out "no drift"
end

begin drift_superseded_outside_git
mkdir -p "$test_root/supersedes-plain"
cd "$test_root/supersedes-plain"
save_at 20261211-100000 "Notes"
original_path=$saved_path
printf -- '---\ntitle: More notes\nsupersedes: 20261211-100000\n---\nbody\n' |
  REDROVER_TIMESTAMP=20261211-110000 "$redrover" save >/dev/null
run drift "$original_path"
assert_code 0
assert_out "$(printf 'superseded by 20261211-110000: More notes\ndrift not checked: not a git repository')"
end

# --- set-status ---

begin set_status_changes_only_the_frontmatter_line
make_repo "$test_root/status-flip"
cd "$test_root/status-flip"
save_at 20261211-100000 "Status work" in-progress "$(printf '## Notes\nstatus: in-progress\nleave this line')"
before="$(cat "$saved_path")"
run set-status "$saved_path" done
assert_code 0
assert_out "status: done"
after="$(cat "$saved_path")"
[[ "$after" == "${before/status: in-progress/status: done}" ]] ||
  fail "more than the frontmatter status changed: [$after]"
assert_file_has "$saved_path" "status: in-progress"
[[ "$(sed -n '2,/^---$/p' "$saved_path" | grep '^status: ')" == "status: done" ]] ||
  fail "frontmatter status not updated"
run set-status "$saved_path" in-progress
assert_code 0
[[ "$(cat "$saved_path")" == "$before" ]] || fail "flipping back did not restore the original"
[[ -z "$(ls -A "$(dirname "$saved_path")" | grep -v '^rover-')" ]] || fail "temp file left behind"
end

begin set_status_rejections
make_repo "$test_root/status-bad"
cd "$test_root/status-bad"
save_at 20261211-100000 "Status work"
before="$(cat "$saved_path")"
run set-status "$saved_path" blocked
assert_code 2
assert_err_has "status must be one of: in-progress done"
run set-status "$test_root/rover-20261211-100000.md" done
assert_code 2
assert_err_has "refusing path outside rover folder"
run set-status "$(dirname "$saved_path")/notes.md" done
assert_code 2
run set-status "$(dirname "$saved_path")/rover-20261211-999999.md" done
assert_code 1
assert_err_has "no such rover"
run set-status "$saved_path"
assert_code 2
[[ "$(cat "$saved_path")" == "$before" ]] || fail "a rejected set-status changed the rover"
end

begin set_status_requires_a_status_line
make_repo "$test_root/status-missing"
cd "$test_root/status-missing"
save_at 20261211-100000 "Status work"
no_status_path="$(dirname "$saved_path")/rover-20261211-110000.md"
printf -- '---\ntitle: Old\nbranch: main\ncommit: abc\n---\nstatus: in-progress\n' >"$no_status_path"
run set-status "$no_status_path" done
assert_code 2
assert_err_has "no status line in its frontmatter"
end

begin save_always_writes_in_progress
make_repo "$test_root/status-stamped"
cd "$test_root/status-stamped"
run_with_input "$(printf -- '---\ntitle: Fresh work\n---\nbody\n')" save
assert_code 0
[[ "$(sed -n '2,/^---$/p' "$out" | grep '^status: ')" == "status: in-progress" ]] ||
  fail "saved rover is not in-progress: $(cat "$out")"
run_with_input "$(printf -- '---\ntitle: Other work\nstatus: done\n---\nbody\n')" save
assert_code 2
assert_err_has "input must not set status; save fills it in"
end

# --- list limit ---

begin list_shows_newest_ten_by_default
make_repo "$test_root/list-limit"
cd "$test_root/list-limit"
for minute in 00 01 02 03 04 05 06 07 08 09 10 11; do
  save_at "20261211-10${minute}00" "Work $minute"
done
run list
assert_code 0
[[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" == 11 ]] || fail "expected header and ten rows: $out"
[[ "$(printf '%s\n' "$out" | sed -n 2p)" == 20261211-101100* ]] || fail "newest not first: $out"
assert_out_has "Work 02"
assert_out_lacks "Work 01"
assert_out_lacks "Work 00"
end

begin list_honors_rovers_per_project_setting
cd "$test_root/list-limit"
DEFAULT_ROVERS_PER_PROJECT=3 run list
assert_code 0
[[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" == 4 ]] || fail "expected header and three rows: $out"
assert_out_has "Work 09"
assert_out_lacks "Work 08"
end

begin list_rejects_bad_rovers_per_project_setting
cd "$test_root/list-limit"
for bad in 0 -1 abc 1.5 ''; do
  DEFAULT_ROVERS_PER_PROJECT=$bad run list
  if [[ -z "$bad" ]]; then
    assert_code 0
    continue
  fi
  assert_code 2
  assert_err_has "DEFAULT_ROVERS_PER_PROJECT must be a positive whole number"
done
end

begin find_still_reaches_rovers_past_the_list_limit
cd "$test_root/list-limit"
run find "work 00"
assert_code 0
assert_out_has "rover-20261211-100000.md"
end

# --- delete ---

begin delete_selected_rovers
make_repo "$test_root/delete-some"
cd "$test_root/delete-some"
save_at 20261211-100000 "First"
first_path=$saved_path
save_at 20261211-110000 "Second"
second_path=$saved_path
save_at 20261211-120000 "Third"
third_path=$saved_path
run delete "$first_path" "$third_path"
assert_code 0
assert_out "$(printf 'deleted: %s\ndeleted: %s' "$first_path" "$third_path")"
[[ ! -e "$first_path" && ! -e "$third_path" ]] || fail "selected rovers still exist"
[[ -f "$second_path" ]] || fail "unselected rover was deleted"
end

begin delete_checks_every_path_before_removing_any
cd "$test_root/delete-some"
run delete "$second_path" /etc/passwd
assert_code 2
[[ -f "$second_path" ]] || fail "a rejected delete removed a rover"
run delete "$second_path" "$(dirname "$second_path")/rover-20200101-000000.md"
assert_code 1
assert_err_has "no such rover"
[[ -f "$second_path" ]] || fail "a rejected delete removed a rover"
mkdir -p "$test_root/delete-elsewhere"
cp "$second_path" "$test_root/delete-elsewhere/"
run delete "$test_root/delete-elsewhere/$(basename "$second_path")"
assert_code 2
assert_err_has "refusing path outside rover folder"
[[ -f "$test_root/delete-elsewhere/$(basename "$second_path")" ]] || fail "deleted a file outside the folder"
end

begin delete_all_includes_malformed
make_repo "$test_root/delete-all"
cd "$test_root/delete-all"
save_at 20261211-100000 "Keep nothing"
directory="$(dirname "$saved_path")"
printf -- '---\nbranch: main\ncommit: none\n---\nno title\n' >"$directory/rover-20261211-110000.md"
printf 'not a rover\n' >"$directory/notes.md"
run delete --all
assert_code 0
assert_out_has "deleted: $directory/rover-20261211-110000.md"
assert_out_has "deleted: $saved_path"
[[ "$(ls -A "$directory")" == notes.md ]] || fail "expected only notes.md left: $(ls -A "$directory")"
run delete --all
assert_code 1
assert_err_has "no rovers for"
end

begin delete_usage
cd "$test_root/delete-all"
run delete
assert_code 2
run delete --all extra
assert_code 2
end

# --- session ---

begin save_stamps_session_id
make_repo "$test_root/session"
cd "$test_root/session"
saved_path="$(rover_text "With session" | CLAUDE_CODE_SESSION_ID=a3e22494-3fe7-47d2-8b6d-f72352204cd2 \
  REDROVER_TIMESTAMP=20261211-100000 "$redrover" save)" || fail "save failed"
assert_file_has "$saved_path" "session: a3e22494-3fe7-47d2-8b6d-f72352204cd2"
end

begin save_stamps_session_none_outside_claude_code
cd "$test_root/session"
save_at 20261211-110000 "Without session"
assert_file_has "$saved_path" "session: none"
end

begin save_rejects_bad_session_id_and_input_session
cd "$test_root/session"
code=0
out="$(rover_text "Bad session" | CLAUDE_CODE_SESSION_ID='x y' REDROVER_TIMESTAMP=20261211-120000 \
  "$redrover" save 2>"$test_root/stderr")" || code=$?
err="$(cat "$test_root/stderr")"
assert_code 2
assert_err_has "bad CLAUDE_CODE_SESSION_ID"
[[ ! -e "$(dirname "$saved_path")/rover-20261211-120000.md" ]] || fail "rover written despite bad session id"
run_with_input "$(printf -- '---\ntitle: Sneaky\nsession: abc\n---\nbody\n')" save
assert_code 2
assert_err_has "input must not set session; save fills it in"
end

# --- load ---

begin load_prints_path_drift_then_rover
make_repo "$test_root/load"
cd "$test_root/load"
save_at 20261211-100000 "Parser crash" in-progress "$(printf '== drift\nnot a marker')"
parser_path=$saved_path
save_at 20261211-110000 "Login fix"
login_path=$saved_path
run load parser
assert_code 0
assert_out "$(printf 'path: %s\n== drift\nno drift\n== rover\n%s' "$parser_path" "$(cat "$parser_path")")"
end

begin load_without_query_loads_newest
cd "$test_root/load"
run load
assert_code 0
[[ "$(printf '%s\n' "$out" | sed -n 1p)" == "path: $login_path" ]] || fail "not the newest: [$out]"
end

begin load_several_matches_prints_rows_and_exits_3
cd "$test_root/load"
run load 20261211
assert_code 3
[[ "$(printf '%s\n' "$out" | sed -n 1p)" == TIMESTAMP* ]] || fail "missing header: [$out]"
[[ "$(printf '%s\n' "$out" | sed -n 2p)" == 20261211-110000*"Login fix" ]] || fail "bad rows: [$out]"
[[ "$(printf '%s\n' "$out" | sed -n 3p)" == 20261211-100000*"Parser crash" ]] || fail "bad rows: [$out]"
end

begin load_no_match_and_no_rovers
cd "$test_root/load"
run load nothing-like-this
assert_code 1
assert_err_has "no rover matches"
make_repo "$test_root/load-empty"
cd "$test_root/load-empty"
run load
assert_code 1
assert_err_has "no rovers for"
end

# --- context caps ---

begin context_caps_status_and_stats
make_repo "$test_root/context-big"
cd "$test_root/context-big"
for number in $(seq 1 60); do printf 'one\n' >"tracked-$number.txt"; done
git add . && git commit -q -m "add files"
for number in $(seq 1 60); do printf 'two\n' >>"tracked-$number.txt"; done
for number in $(seq 1 70); do printf 'new\n' >"untracked-$number.txt"; done
run context
assert_code 0
status_section=${out#*== status$'\n'}
status_section=${status_section%%$'\n'== unstaged*}
unstaged_section=${out#*== unstaged$'\n'}
unstaged_section=${unstaged_section%%$'\n'== staged*}
[[ "$(printf '%s\n' "$status_section" | wc -l | tr -d ' ')" == 51 ]] ||
  fail "status not capped: $(printf '%s\n' "$status_section" | wc -l)"
[[ "$(printf '%s\n' "$status_section" | tail -n 1)" == "... 80 more" ]] ||
  fail "bad status tail: $(printf '%s\n' "$status_section" | tail -n 1)"
[[ "$(printf '%s\n' "$unstaged_section" | wc -l | tr -d ' ')" == 52 ]] ||
  fail "stat not capped: $(printf '%s\n' "$unstaged_section" | wc -l)"
[[ "$(printf '%s\n' "$unstaged_section" | sed -n 51p)" == "... 10 more" ]] ||
  fail "bad stat marker: $(printf '%s\n' "$unstaged_section" | sed -n 51p)"
[[ "$(printf '%s\n' "$unstaged_section" | tail -n 1)" == *"60 files changed"* ]] ||
  fail "stat summary dropped: $(printf '%s\n' "$unstaged_section" | tail -n 1)"
end

begin context_stat_at_limit_is_not_capped
make_repo "$test_root/context-edge"
cd "$test_root/context-edge"
for number in $(seq 1 50); do printf 'one\n' >"file-$number.txt"; done
git add . && git commit -q -m "add files"
for number in $(seq 1 50); do printf 'two\n' >>"file-$number.txt"; done
run context
assert_code 0
assert_out_lacks "more"
unstaged_section=${out#*== unstaged$'\n'}
unstaged_section=${unstaged_section%%$'\n'== staged*}
[[ "$(printf '%s\n' "$unstaged_section" | wc -l | tr -d ' ')" == 51 ]] || fail "stat changed at the limit"
end
