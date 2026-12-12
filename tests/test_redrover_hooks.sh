#!/usr/bin/env bash
# Feeds SessionStart JSON to the rover hook and checks what it adds to the session.

set -euo pipefail

project_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
redrover="$project_directory/scripts/redrover.sh"
hook="$project_directory/hooks/session-start.sh"
test_root="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$test_root"' EXIT
export HOME="$test_root/home"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset REDROVER_TIMESTAMP
mkdir -p "$HOME"

current_test=""
fail() { printf 'FAIL: %s: %s\n' "$current_test" "$1" >&2; exit 1; }
begin() { current_test="$1"; cd "$test_root"; }
end() { printf 'PASS: %s\n' "$current_test"; }

# Runs the hook with raw stdin and captures stdout and the exit code.
run_hook_raw() {
  code=0
  out="$(printf '%s' "$1" | "$hook")" || code=$?
}
run_hook() { run_hook_raw "$(jq -n --arg cwd "$1" '{cwd: $cwd, source: "startup"}')"; }
assert_silent_success() {
  [[ "$code" == 0 ]] || fail "expected exit 0, got $code"
  [[ -z "$out" ]] || fail "expected no output, got [$out]"
}
make_repo() {
  mkdir -p "$1"
  git -C "$1" init -q -b main
  git -C "$1" config user.name Test
  git -C "$1" config user.email test@example.com
  git -C "$1" commit -q --allow-empty -m initial
}
# Stdout must be exactly one JSON object, or Claude Code treats it as plain text.
field() {
  jq -e 'type == "object"' >/dev/null <<<"$out" || fail "stdout is not one JSON object: [$out]"
  jq -r "$1" <<<"$out"
}
save_at() {
  printf -- '---\ntitle: %s\n---\nbody\n' "$3" |
    (cd "$1" && REDROVER_TIMESTAMP="$2" "$redrover" save >/dev/null) || fail "save failed"
}

begin no_rovers_prints_nothing
make_repo "$test_root/empty"
run_hook "$test_root/empty"
assert_silent_success
end

begin reports_count_and_newest
make_repo "$test_root/repo"
save_at "$test_root/repo" 20261210-090000 "Older work"
save_at "$test_root/repo" 20261211-143005 "Newer work"
run_hook "$test_root/repo"
[[ "$code" == 0 ]] || fail "exit $code"
expected="This project has 2 saved rover(s). Newest: Newer work (20261211-143005, in-progress)"
message="$(field .systemMessage)"
[[ "$message" == "$expected. "*"/redrover:resume"*"/redrover:list"* ]] || fail "bad systemMessage: $message"
[[ "$(field .hookSpecificOutput.hookEventName)" == SessionStart ]] || fail "bad hookEventName"
context="$(field .hookSpecificOutput.additionalContext)"
[[ "$context" == "$expected. "*"first reply"*"/redrover:resume"*"/redrover:list"* ]] || fail "bad additionalContext: $context"
[[ "$context" == *"Skip the mention if the first message is itself a /redrover: command"* ]] ||
  fail "additionalContext lacks the /redrover: exception: $context"
root_output=$out
end

begin subfolder_cwd_finds_repo_rovers
mkdir -p "$test_root/repo/src"
run_hook "$test_root/repo/src"
[[ "$out" == "$root_output" ]] || fail "subfolder output differs: $out"
end

begin non_git_folder_works
mkdir -p "$test_root/plain"
save_at "$test_root/plain" 20261211-100000 "Plain work"
run_hook "$test_root/plain"
[[ "$(field .systemMessage)" == "This project has 1 saved rover(s)."*"Plain work"* ]] || fail "not reported: $out"
end

begin title_with_quotes_stays_valid_json
make_repo "$test_root/quoted"
save_at "$test_root/quoted" 20261211-110000 'Fix "the" parser \\ again'
run_hook "$test_root/quoted"
[[ "$(field .systemMessage)" == *'Newest: Fix "the" parser \\ again ('* ]] || fail "title mangled: $out"
end

begin bad_input_is_silent
for input in 'not json' '{}' '{"cwd":"/does/not/exist"}' ''; do
  run_hook_raw "$input"
  assert_silent_success
done
end

begin stays_fast_with_many_rovers
make_repo "$test_root/many"
directory="$(cd "$test_root/many" && "$redrover" directory)"
mkdir -p "$directory"
for index in $(seq 1 300); do
  printf -- '---\ntitle: Work %d\nstatus: done\nbranch: main\ncommit: none\n---\n' "$index" \
    >"$directory/rover-20260101-$(printf '%06d' "$index").md"
done
start=$SECONDS
run_hook "$test_root/many"
(( SECONDS - start <= 2 )) || fail "took $((SECONDS - start))s for 300 rovers"
[[ "$(field .systemMessage)" == "This project has 300 saved rover(s). Newest: Work 300 "* ]] || fail "bad output: $out"
end
