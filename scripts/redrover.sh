#!/usr/bin/env bash
# Locates, writes, reads, lists and checks rovers for the redrover plugin, and gathers the
# repo state that create records.
# Every rover file operation goes through this script, so the plugin needs no
# other permission to touch ~/.claude/projects. Must stay compatible with bash 3.2.

set -euo pipefail

readonly ALLOWED_STATUSES="in-progress done"
readonly REQUIRED_FIELDS="title branch commit"
readonly STAMPED_FIELDS="status created project branch commit session"
readonly ROVER_FILE_PATTERN='^rover-[0-9]{8}-[0-9]{6}\.md$'
readonly TIMESTAMP_PATTERN='^[0-9]{8}-[0-9]{6}$'
readonly SESSION_ID_PATTERN='^[A-Za-z0-9-]+$'
readonly TIMESTAMP_QUERY_PATTERN='^[0-9]{1,8}(-[0-9]{0,6})?$'
readonly DEFAULT_LIST_LIMIT=10
# Keeps context short in a repo with hundreds of changed or untracked files.
readonly CONTEXT_LINE_LIMIT=50

fail() {
  local exit_code=$1
  shift
  printf 'redrover: %s\n' "$*" >&2
  exit "$exit_code"
}

usage() {
  cat >&2 <<'EOF'
usage: redrover.sh directory
       redrover.sh save < rover.md
       redrover.sh show <file>
       redrover.sh set-status <file> <in-progress | done>
       redrover.sh latest
       redrover.sh load [timestamp-prefix | words from the title]
       redrover.sh find <timestamp-prefix | words from the title>
       redrover.sh list
       redrover.sh delete <--all | file...>
       redrover.sh summary
       redrover.sh drift <file>
       redrover.sh context
EOF
  exit 2
}

is_git_repository() {
  git rev-parse --git-dir >/dev/null 2>&1
}

project_root() {
  git rev-parse --show-toplevel 2>/dev/null || pwd -P
}

# Mirrors how Claude Code names its per-project folder, but from the repo root so
# subdirectories of one repo share a rover folder. LC_ALL=C makes the encoding
# byte-wise in every environment; otherwise a non-ASCII path would encode differently
# with and without a UTF-8 locale and split one project across two folders.
rover_directory() {
  local encoded
  encoded=$(printf '%s' "$(project_root)" | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g')
  printf '%s/.claude/projects/%s/redrover\n' "$HOME" "$encoded"
}

current_branch() {
  if ! is_git_repository; then
    echo none
    return 0
  fi
  if git symbolic-ref --quiet --short HEAD 2>/dev/null; then
    return 0
  fi
  echo detached
}

# Claude Code sets CLAUDE_CODE_SESSION_ID in Bash commands; it names the session's transcript, so
# `claude --resume <id>` can recover the full conversation while the transcript still exists.
current_session() {
  local session=${CLAUDE_CODE_SESSION_ID:-}
  if [[ -z "$session" ]]; then
    echo none
    return 0
  fi
  [[ "$session" =~ $SESSION_ID_PATTERN ]] || fail 2 "bad CLAUDE_CODE_SESSION_ID: $session"
  printf '%s\n' "$session"
}

current_commit() {
  git rev-parse --verify --quiet HEAD 2>/dev/null || echo none
}

lowercase() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

has_closed_frontmatter() {
  local file=$1
  [[ "$(head -n 1 "$file")" == "---" ]] || return 1
  awk 'NR > 1 && $0 == "---" { closed = 1; exit } END { exit !closed }' "$file"
}

# Prints the value of key from the first frontmatter block, splitting on the first ": ".
read_field() {
  local file=$1 key=$2
  awk -v key="$key" '
    NR == 1 { if ($0 != "---") { exit } next }
    $0 == "---" { closed = 1; exit }
    !found && index($0, key ": ") == 1 { value = substr($0, length(key) + 3); found = 1 }
    END { if (!closed || !found) exit 1; print value }
  ' "$file"
}

validate_frontmatter() {
  local file=$1 field value
  if ! has_closed_frontmatter "$file"; then
    echo "no closed frontmatter block"
    return 1
  fi
  for field in $REQUIRED_FIELDS; do
    if ! value=$(read_field "$file" "$field"); then
      echo "missing $field"
      return 1
    fi
    if [[ -z "$value" ]]; then
      echo "empty $field"
      return 1
    fi
  done
}

report_malformed() {
  printf 'malformed rover: %s: %s\n' "$1" "$2" >&2
}

timestamp_of() {
  local name
  name=$(basename "$1")
  name=${name#rover-}
  printf '%s\n' "${name%.md}"
}

rover_files_newest_first() {
  local directory file
  directory=$(rover_directory)
  [[ -d "$directory" ]] || return 0
  for file in "$directory"/rover-*.md; do
    # ${file##*/}, not basename: this runs once per rover, and the session-start hook needs it fast.
    if [[ -f "$file" && "${file##*/}" =~ $ROVER_FILE_PATTERN ]]; then
      printf '%s\n' "$file"
    fi
  done | sort -r
}

save_rover() {
  [[ $# -eq 0 ]] || usage
  local input field timestamp offset created session stamped_lines directory target title supersedes
  local superseded_path=""
  # Global, because the EXIT trap runs after this function's locals are gone.
  save_input_file=$(mktemp)
  trap 'rm -f "$save_input_file"' EXIT
  input=$save_input_file
  cat >"$input"

  has_closed_frontmatter "$input" || fail 2 "input has no closed frontmatter block"
  title=$(read_field "$input" title) || fail 2 "input is missing title"
  [[ -n "$title" ]] || fail 2 "input has an empty title"
  for field in $STAMPED_FIELDS; do
    if read_field "$input" "$field" >/dev/null; then
      fail 2 "input must not set $field; save fills it in"
    fi
  done
  if supersedes=$(read_field "$input" supersedes); then
    [[ "$supersedes" =~ $TIMESTAMP_PATTERN ]] ||
      fail 2 "supersedes must be a rover timestamp (YYYYMMDD-HHMMSS), got '$supersedes'"
    superseded_path="$(rover_directory)/rover-$supersedes.md"
    [[ -f "$superseded_path" ]] ||
      fail 2 "supersedes names no rover in this project: $supersedes"
    # Checked before writing, so marking it done below can't fail on a missing status line.
    read_field "$superseded_path" status >/dev/null ||
      fail 2 "superseded rover has no status line in its frontmatter: $superseded_path"
  fi

  # REDROVER_TIMESTAMP (YYYYMMDD-HHMMSS) pins "now"; only the tests set it.
  timestamp=${REDROVER_TIMESTAMP:-$(date +%Y%m%d-%H%M%S)}
  [[ "$timestamp" =~ $TIMESTAMP_PATTERN ]] || fail 2 "bad REDROVER_TIMESTAMP: $timestamp"
  offset=$(date +%z)
  session=$(current_session)
  created="${timestamp:0:4}-${timestamp:4:2}-${timestamp:6:2}T${timestamp:9:2}:${timestamp:11:2}:${timestamp:13:2}${offset}"
  # Every rover starts in-progress: it waits to be picked up. resume marks it done.
  stamped_lines=$(printf 'status: in-progress\ncreated: %s\nproject: %s\nbranch: %s\ncommit: %s\nsession: %s' \
    "$created" "$(project_root)" "$(current_branch)" "$(current_commit)" "$session")

  directory=$(rover_directory)
  target="$directory/rover-$timestamp.md"
  mkdir -p "$directory"
  [[ ! -e "$target" ]] || fail 1 "$target already exists; wait a second and save again"

  # noclobber makes the write fail rather than overwrite if a file appears in between.
  set -o noclobber
  STAMPED_LINES="$stamped_lines" awk '
    NR > 1 && !inserted && $0 == "---" { print ENVIRON["STAMPED_LINES"]; inserted = 1 }
    { print }
  ' "$input" >"$target" || fail 1 "could not write $target"
  set +o noclobber
  printf '%s\n' "$target"
  # The newer rover now carries this work, so the one it continues has been picked up.
  if [[ -n "$superseded_path" ]]; then
    replace_status "$superseded_path" done
    printf 'marked done: %s\n' "$superseded_path"
  fi
}

# Fails unless path names a rover file inside this project's rover folder, so no
# subcommand can be pointed at another file.
require_rover_path() {
  local path=$1 directory parent
  [[ "$(basename "$path")" =~ $ROVER_FILE_PATTERN ]] || fail 2 "not a rover file name: $path"
  directory=$(rover_directory)
  [[ -d "$directory" ]] || fail 1 "no rovers for $(project_root)"
  parent=$(cd "$(dirname "$path")" 2>/dev/null && pwd -P) ||
    fail 2 "refusing path outside rover folder: $path"
  [[ "$parent" == "$(cd "$directory" && pwd -P)" ]] ||
    fail 2 "refusing path outside rover folder: $path"
  [[ -f "$path" ]] || fail 1 "no such rover: $path"
}

show_rover() {
  [[ $# -eq 1 ]] || usage
  require_rover_path "$1"
  cat "$1"
}

# Status is the one field that changes after save; the body and stamped fields never do.
set_rover_status() {
  [[ $# -eq 2 ]] || usage
  local path=$1 status=$2
  require_rover_path "$path"
  [[ " $ALLOWED_STATUSES " == *" $status "* ]] ||
    fail 2 "status must be one of: $ALLOWED_STATUSES (got '$status')"
  read_field "$path" status >/dev/null || fail 2 "rover has no status line in its frontmatter: $path"
  replace_status "$path" "$status"
  printf 'status: %s\n' "$status"
}

# Rewrites only the first status line inside the frontmatter, never one in the body. Callers
# check that the line exists. No EXIT trap, because save already owns one.
replace_status() {
  local path=$1 status=$2 temp_file
  temp_file=$(mktemp "$(dirname "$path")/.set-status.XXXXXX") || fail 1 "could not create a temp file for $path"
  # mv within one folder is atomic, so a failure never leaves a half-written rover.
  if ! awk -v status="$status" '
    NR == 1 { print; next }
    !closed && $0 == "---" { closed = 1 }
    !closed && !replaced && index($0, "status: ") == 1 { print "status: " status; replaced = 1; next }
    { print }
  ' "$path" >"$temp_file" || ! mv "$temp_file" "$path"; then
    rm -f "$temp_file"
    fail 1 "could not update the status of $path"
  fi
}

latest_rover() {
  [[ $# -eq 0 ]] || usage
  local files
  files=$(rover_files_newest_first)
  [[ -n "$files" ]] || fail 1 "no rovers for $(project_root)"
  printf '%s\n' "${files%%$'\n'*}"
}

# Everything resume reads, in one call: the rover's path, its drift, then the rover itself, last
# so its body can never be mistaken for a section marker. With no query it loads the newest.
# When several rovers match it prints their rows and exits 3, like find.
load_rover() {
  local matches path find_code=0
  if [[ $# -eq 0 ]]; then
    matches=$(latest_rover) || exit $?
  else
    matches=$(find_rover "$@") || find_code=$?
  fi
  if [[ $find_code -eq 3 ]]; then
    printf '%-15s  %-11s  %-20s  %s\n' TIMESTAMP STATUS BRANCH TITLE
    while IFS= read -r path; do
      if [[ -n "$path" ]]; then
        print_rover_row "$path"
      fi
    done <<<"$matches"
    exit 3
  fi
  [[ $find_code -eq 0 ]] || exit "$find_code"
  path=$matches
  printf 'path: %s\n== drift\n' "$path"
  check_drift "$path"
  echo "== rover"
  cat "$path"
}

# True when every word appears somewhere in the title, in any order, ignoring case.
title_has_all_words() {
  local lowercase_title word
  lowercase_title=$(lowercase "$1")
  shift
  for word in "$@"; do
    [[ "$lowercase_title" == *"$(lowercase "$word")"* ]] || return 1
  done
}

find_rover() {
  [[ $# -gt 0 ]] || usage
  local query="$*" file reason title matches="" match_count=0
  local -a query_words
  # read splits on whitespace without globbing, so a quoted multi-word argument works too.
  read -r -a query_words <<<"$query"
  [[ ${#query_words[@]} -gt 0 ]] || usage
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    # A number can be a timestamp prefix or a title word ("Fix 404"), so try both.
    if [[ "$query" =~ $TIMESTAMP_QUERY_PATTERN && "$(timestamp_of "$file")" == "$query"* ]]; then
      matches="$matches$file"$'\n'
      match_count=$((match_count + 1))
      continue
    fi
    if ! reason=$(validate_frontmatter "$file"); then
      report_malformed "$file" "$reason"
      continue
    fi
    title=$(read_field "$file" title)
    title_has_all_words "$title" "${query_words[@]}" || continue
    matches="$matches$file"$'\n'
    match_count=$((match_count + 1))
  done <<<"$(rover_files_newest_first)"

  [[ $match_count -gt 0 ]] || fail 1 "no rover matches: $query"
  printf '%s' "$matches"
  [[ $match_count -eq 1 ]] || exit 3
}

print_rover_row() {
  local file=$1 status
  status=$(read_field "$file" status) || status="-"
  printf '%-15s  %-11s  %-20s  %s\n' "$(timestamp_of "$file")" "$status" \
    "$(read_field "$file" branch)" "$(read_field "$file" title)"
}

# The user sets DEFAULT_ROVERS_PER_PROJECT (for example in settings.json "env") to change
# how many rovers list shows.
list_limit() {
  local limit=${DEFAULT_ROVERS_PER_PROJECT:-$DEFAULT_LIST_LIMIT}
  [[ "$limit" =~ ^[1-9][0-9]*$ ]] ||
    fail 2 "DEFAULT_ROVERS_PER_PROJECT must be a positive whole number, got '$limit'"
  printf '%s\n' "$limit"
}

list_rovers() {
  [[ $# -eq 0 ]] || usage
  local limit
  limit=$(list_limit)
  if [[ -z "$(rover_files_newest_first)" ]]; then
    echo "no rovers for $(project_root)"
    return 0
  fi
  printf '%-15s  %-11s  %-20s  %s\n' TIMESTAMP STATUS BRANCH TITLE
  print_recent_rovers "$limit"
}

# Checks every path before removing any, so a bad path in the list deletes nothing.
# --all removes every rover file in the folder, malformed ones included.
delete_rovers() {
  [[ $# -gt 0 ]] || usage
  local path
  local -a paths
  if [[ "$1" == --all ]]; then
    [[ $# -eq 1 ]] || usage
    while IFS= read -r path; do
      if [[ -n "$path" ]]; then
        paths+=("$path")
      fi
    done <<<"$(rover_files_newest_first)"
    [[ ${#paths[@]} -gt 0 ]] || fail 1 "no rovers for $(project_root)"
  else
    paths=("$@")
  fi
  for path in "${paths[@]}"; do
    require_rover_path "$path"
  done
  for path in "${paths[@]}"; do
    rm -- "$path" || fail 1 "could not delete $path"
    printf 'deleted: %s\n' "$path"
  done
}

# One tab-separated line for the session-start hook: count, then the newest rover's
# timestamp, status and title. Parses only the newest file, so it stays fast however many
# rovers pile up.
summarize_rovers() {
  [[ $# -eq 0 ]] || usage
  local files newest reason status file_count
  files=$(rover_files_newest_first)
  [[ -n "$files" ]] || fail 1 "no rovers for $(project_root)"
  newest=${files%%$'\n'*}
  reason=$(validate_frontmatter "$newest") || fail 1 "malformed rover: $newest: $reason"
  status=$(read_field "$newest" status) || status="-"
  file_count=$(printf '%s\n' "$files" | wc -l | tr -d ' ')
  printf '%s\t%s\t%s\t%s\n' "$file_count" "$(timestamp_of "$newest")" "$status" \
    "$(read_field "$newest" title)"
}

# Prints the newest rover whose supersedes field names this one; fails when there is none.
# The link lives in the newer rover, so the older one is never edited.
newest_superseder_of() {
  local target_timestamp candidate
  target_timestamp=$(timestamp_of "$1")
  while IFS= read -r candidate; do
    [[ -n "$candidate" ]] || continue
    if [[ "$(read_field "$candidate" supersedes 2>/dev/null)" == "$target_timestamp" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done <<<"$(rover_files_newest_first)"
  return 1
}

# Compares against the saved branch, not HEAD, so switching branches is never
# mistaken for rewritten history.
check_drift() {
  [[ $# -eq 1 ]] || usage
  local file=$1 reason saved_branch saved_commit superseder branch_now reference commit_count finding_count=0
  [[ -f "$file" ]] || fail 1 "no such rover: $file"
  reason=$(validate_frontmatter "$file") || fail 1 "malformed rover: $file: $reason"
  saved_branch=$(read_field "$file" branch)
  saved_commit=$(read_field "$file" commit)

  if superseder=$(newest_superseder_of "$file"); then
    echo "superseded by $(timestamp_of "$superseder"): $(read_field "$superseder" title || echo -)"
    finding_count=$((finding_count + 1))
  fi

  if [[ "$saved_branch" == none ]] || ! is_git_repository; then
    echo "drift not checked: not a git repository"
    return 0
  fi

  branch_now=$(current_branch)
  if [[ "$saved_branch" != detached && "$branch_now" != "$saved_branch" ]]; then
    echo "branch changed: $saved_branch -> $branch_now"
    finding_count=$((finding_count + 1))
  fi

  if [[ "$saved_commit" != none ]]; then
    reference=""
    if [[ "$saved_branch" == detached ]]; then
      reference=HEAD
    elif git show-ref --verify --quiet "refs/heads/$saved_branch"; then
      reference=$saved_branch
    else
      echo "saved branch no longer exists: $saved_branch"
      finding_count=$((finding_count + 1))
    fi

    if [[ -n "$reference" ]]; then
      if ! git cat-file -e "$saved_commit^{commit}" 2>/dev/null ||
        ! git merge-base --is-ancestor "$saved_commit" "$reference" 2>/dev/null; then
        echo "history rewritten: saved commit ${saved_commit:0:7} is not on $reference"
        finding_count=$((finding_count + 1))
      else
        commit_count=$(git rev-list --count "$saved_commit..$reference")
        if [[ $commit_count -gt 0 ]]; then
          echo "$commit_count commits since rover on $reference"
          finding_count=$((finding_count + 1))
        fi
      fi
    fi
  fi

  if [[ -n "$(git status --porcelain)" ]]; then
    echo "uncommitted changes present"
    finding_count=$((finding_count + 1))
  fi

  if [[ $finding_count -eq 0 ]]; then
    echo "no drift"
  fi
}

# Prints at most CONTEXT_LINE_LIMIT lines, then how many were left out.
print_capped() {
  local text=$1 placeholder=$2 line_count
  if [[ -z "$text" ]]; then
    printf '%s\n' "$placeholder"
    return 0
  fi
  line_count=$(printf '%s\n' "$text" | wc -l | tr -d ' ')
  printf '%s\n' "$text" | head -n "$CONTEXT_LINE_LIMIT"
  if [[ $line_count -gt $CONTEXT_LINE_LIMIT ]]; then
    printf '... %s more\n' $((line_count - CONTEXT_LINE_LIMIT))
  fi
}

# Like print_capped, but always keeps diff --stat's last line, the files-changed summary.
print_capped_stat() {
  local text=$1 placeholder=$2 line_count
  if [[ -z "$text" ]]; then
    printf '%s\n' "$placeholder"
    return 0
  fi
  line_count=$(printf '%s\n' "$text" | wc -l | tr -d ' ')
  if [[ $line_count -le $((CONTEXT_LINE_LIMIT + 1)) ]]; then
    printf '%s\n' "$text"
    return 0
  fi
  printf '%s\n' "$text" | head -n "$CONTEXT_LINE_LIMIT"
  printf '... %s more\n' $((line_count - 1 - CONTEXT_LINE_LIMIT))
  printf '%s\n' "$text" | tail -n 1
}

# Everything create needs in one call, so its skill needs no git allow rules and the model
# has no reason to chain commands. Stats only, never full diffs, to keep it short.
print_context() {
  [[ $# -eq 0 ]] || usage
  if is_git_repository; then
    print_git_context
  else
    echo "not a git repository"
  fi
  echo "== rovers"
  print_recent_rovers 3
}

print_git_context() {
  echo "== status"
  print_capped "$(git status --short)" clean
  echo "== unstaged"
  print_capped_stat "$(git diff --stat)" none
  echo "== staged"
  print_capped_stat "$(git diff --cached --stat)" none
  echo "== log"
  if [[ "$(current_commit)" == none ]]; then
    echo "no commits yet"
    return 0
  fi
  git log --oneline -5
}

# The newest well-formed rovers, so create can tell whether it continues one of them.
print_recent_rovers() {
  local limit=$1 shown_count=0 file reason
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    if ! reason=$(validate_frontmatter "$file"); then
      report_malformed "$file" "$reason"
      continue
    fi
    print_rover_row "$file"
    shown_count=$((shown_count + 1))
    [[ $shown_count -lt $limit ]] || break
  done <<<"$(rover_files_newest_first)"
  [[ $shown_count -gt 0 ]] || echo none
}

main() {
  local subcommand=${1:-}
  if [[ $# -gt 0 ]]; then
    shift
  fi
  case "$subcommand" in
    directory)
      [[ $# -eq 0 ]] || usage
      rover_directory
      ;;
    save) save_rover "$@" ;;
    show) show_rover "$@" ;;
    set-status) set_rover_status "$@" ;;
    latest) latest_rover "$@" ;;
    load) load_rover "$@" ;;
    find) find_rover "$@" ;;
    list) list_rovers "$@" ;;
    delete) delete_rovers "$@" ;;
    summary) summarize_rovers "$@" ;;
    drift) check_drift "$@" ;;
    context) print_context "$@" ;;
    *) usage ;;
  esac
}

main "$@"
