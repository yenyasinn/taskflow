#!/usr/bin/env bash
# Shared helpers for the taskflow code quality checks.
#
# Checks are opt-in per repository: nothing runs unless the repository's
# .claude/taskflow.json has a "quality" object. Every file is checked against the
# configuration of the git repository it belongs to, so one session can touch
# several repositories (a multi-repo workspace, worktrees).
#
# Compatible with bash 3.2 (macOS default): no mapfile, no associative arrays.

# Exit codes of a check group.
RC_OK=0
RC_VIOLATIONS=1
RC_UNAVAILABLE=3
# Only whole-project checks (files: false) failed: the violations may be outside
# the checked files, so callers report them instead of blocking.
RC_PROJECT=4

# Prints the worse of two group results: violations, then whole-project
# failures, then unavailable tools, then success.
worse_rc() {
  local r
  for r in "$RC_VIOLATIONS" "$RC_PROJECT" "$RC_UNAVAILABLE"; do
    if [ "$1" -eq "$r" ] || [ "$2" -eq "$r" ]; then echo "$r"; return; fi
  done
  echo "$RC_OK"
}

# Hooks silently do nothing without jq/git. The manual check (TASKFLOW_STRICT=1)
# must not report success then: it exits with RC_UNAVAILABLE and a message.
for _tool in jq git; do
  if ! command -v "$_tool" >/dev/null 2>&1; then
    if [ -n "${TASKFLOW_STRICT:-}" ]; then
      echo "taskflow: $_tool is not installed, the quality check cannot run."
      exit "$RC_UNAVAILABLE"
    fi
    exit 0
  fi
done

GIT=(git -c core.quotePath=false)

# Prints the physical absolute path of a file (symlinks in the directory part are
# resolved, e.g. /var -> /private/var on macOS). Relative paths are taken from $2.
abs_path() {
  local f="$1" base="${2:-$PWD}" dir
  case "$f" in /*) ;; *) f="$base/$f" ;; esac
  dir=$(cd "$(dirname "$f")" 2>/dev/null && pwd -P) || return 1
  echo "$dir/$(basename "$f")"
}

# Prints the top level of the git repository that contains an absolute path.
repo_root_of() {
  "${GIT[@]}" -C "$(dirname "$1")" rev-parse --show-toplevel 2>/dev/null
}

# Prints an absolute git directory of a repository: --git-dir or --git-common-dir.
# Works on git older than 2.31 (no --path-format).
git_dir_abs() {
  local d
  d=$("${GIT[@]}" -C "$1" rev-parse "$2" 2>/dev/null) || return 1
  case "$d" in /*) ;; *) d="$1/$d" ;; esac
  (cd "$d" 2>/dev/null && pwd -P)
}

# Prints the absolute common git directory (the main tree's .git) of a repository.
main_git_dir() {
  git_dir_abs "$1" --git-common-dir
}

# True when a repository root is a linked worktree (not the main working tree).
# A submodule has its own git dir equal to its common dir, so it is not one.
is_linked_worktree() {
  local own common
  own=$(git_dir_abs "$1" --git-dir) || return 1
  common=$(git_dir_abs "$1" --git-common-dir) || return 1
  [ "$own" != "$common" ]
}

# Loads the quality configuration of a repository root into CONFIG/QROOT.
# Returns 1 when checks are not enabled there. A malformed command (a string
# instead of an array) is reported in CONFIG_ERROR and disables the checks.
load_config() {
  QROOT="$1"
  CONFIG="$QROOT/.claude/taskflow.json"
  CONFIG_ERROR=""
  _RUNNER=""
  if [ ! -f "$CONFIG" ]; then
    # A linked worktree may lack an uncommitted config: use the main tree's one.
    is_linked_worktree "$QROOT" || return 1
    local main
    main=$(dirname "$(main_git_dir "$QROOT")")
    [ -f "$main/.claude/taskflow.json" ] || return 1
    CONFIG="$main/.claude/taskflow.json"
  fi
  if ! jq empty "$CONFIG" >/dev/null 2>&1; then
    CONFIG_ERROR="$CONFIG is not valid JSON. Quality checks are disabled until it is fixed."
    return 1
  fi
  jq -e '.quality | type == "object"' "$CONFIG" >/dev/null 2>&1 || return 1
  local bad
  bad=$(jq -r '.quality | to_entries[]
      | select(.key == "fix" or .key == "lint" or .key == "analyze"
               or .key == "include" or .key == "exclude" or .key == "extensions")
      | select((.value | type != "array") or (.value | any(type != "string")))
      | .key' "$CONFIG" 2>/dev/null | head -1)
  if [ -n "$bad" ]; then
    CONFIG_ERROR="$CONFIG: quality.$bad must be an array of strings, e.g. [\"./vendor/bin/phpcs\", \"--standard=phpcs.xml\"] or [\"src/*\"]. Quality checks are disabled until it is fixed."
    return 1
  fi
  bad=$(jq -r '.quality | to_entries[]
      | select((.key == "runner" and (.value | IN("auto", "ddev", "local") | not))
               or (.key == "fixScope" and (.value | IN("all", "new") | not)))
      | .key' "$CONFIG" 2>/dev/null | head -1)
  if [ -n "$bad" ]; then
    CONFIG_ERROR="$CONFIG: unknown value of quality.$bad. Quality checks are disabled until it is fixed."
    return 1
  fi
  bad=$(jq -r 'def strings: type == "array" and all(.[]; type == "string");
      .quality.checks // [] |
      if type != "array" then "checks must be an array of objects"
      else to_entries[] | .key as $i | .value |
        if type != "object" then "checks[\($i)] must be an object"
        elif (.name | type) != "string" or .name == "" then "checks[\($i)].name must be a non-empty string"
        elif ((.command | type) == "string" and (.command | test("\\S"))) or ((.command | strings) and (.command | length) > 0) | not
          then "checks[\($i)].command must be a string or a non-empty array of strings"
        elif .files != false and (.command | type) == "string"
             and (.command | gsub("[0-9]*[<>]&[0-9-]*|&>>?"; "") | test("[|;&#\n]"))
             and (.command | test("\\$\\{?[@*]\\}?") | not)
          then "checks[\($i)].command has |, ;, &, # or a line break: put \"$@\" where the files go"
        elif [.include, .exclude, .extensions | select(. != null) | strings | not] | any
          then "checks[\($i)]: include, exclude and extensions must be arrays of strings"
        elif [.files, .onEdit | select(. != null) | type != "boolean"] | any
          then "checks[\($i)]: files and onEdit must be true or false"
        else empty end
      end' "$CONFIG" 2>/dev/null | head -1)
  if [ -n "$bad" ]; then
    CONFIG_ERROR="$CONFIG: quality.$bad. Quality checks are disabled until it is fixed."
    return 1
  fi
  return 0
}

# Reads the command array .quality.<key> into the CMD array.
read_cmd() {
  CMD=()
  local arg
  while IFS= read -r arg; do
    CMD+=("$arg")
  done < <(jq -r --arg k "$1" '.quality[$k] // [] | .[]' "$CONFIG")
}

# Prints existing files the quality tools read their rules from: files named in
# command arguments (e.g. --standard=./config/phpcs.xml) and well-known config
# files in QROOT. The Stop hook includes them in its "already checked" hash.
config_inputs() {
  local key arg v f
  for key in fix lint analyze; do
    read_cmd "$key"
    for arg in "${CMD[@]}"; do
      v="${arg#*=}"
      case "$v" in /*) f="$v" ;; *) f="$QROOT/$v" ;; esac
      [ -f "$f" ] && echo "$f"
    done
  done
  # Words of the commands of .quality.checks (a string command is split on spaces).
  while IFS= read -r arg; do
    v="${arg#*=}"
    [ -n "$v" ] || continue
    case "$v" in /*) f="$v" ;; *) f="$QROOT/$v" ;; esac
    [ -f "$f" ] && echo "$f"
  done < <(jq -r '.quality.checks // [] | .[].command
      | if type == "string" then split(" ")[] else .[] end' "$CONFIG")
  for f in phpcs.xml phpcs.xml.dist .phpcs.xml phpstan.neon phpstan.neon.dist \
    .eslintrc .eslintrc.json .eslintrc.js eslint.config.js eslint.config.mjs \
    pyproject.toml setup.cfg .ruff.toml ruff.toml; do
    [ -f "$QROOT/$f" ] && echo "$QROOT/$f"
  done
  return 0
}

# True for an existing file outside .claude/ and .git/ (paths relative to QROOT).
is_eligible() {
  [ -f "$QROOT/$1" ] || return 1
  case "$1" in .claude/* | .git/*) return 1 ;; esac
  return 0
}

# Checks a path relative to QROOT against the include/exclude/extensions of the
# configuration object at the jq path $1 (".quality" or ".quality.checks[N]").
matches_filters() {
  local obj="$1" f="$2" pat ext ok
  if jq -e "$obj.extensions | type == \"array\" and length > 0" "$CONFIG" >/dev/null 2>&1; then
    ok=0
    while IFS= read -r ext; do
      case "$f" in *."$ext") ok=1; break ;; esac
    done < <(jq -r "$obj.extensions[]" "$CONFIG")
    [ "$ok" -eq 1 ] || return 1
  fi

  ok=0
  while IFS= read -r pat; do
    # shellcheck disable=SC2254
    case "$f" in $pat) ok=1; break ;; esac
  done < <(jq -r "$obj.include // [\"*\"] | .[]" "$CONFIG")
  [ "$ok" -eq 1 ] || return 1

  while IFS= read -r pat; do
    # shellcheck disable=SC2254
    case "$f" in $pat) return 1 ;; esac
  done < <(jq -r "$obj.exclude // [\"vendor/*\", \"*/vendor/*\", \"node_modules/*\", \"*/node_modules/*\"] | .[]" "$CONFIG")
  return 0
}

# Checks that a path relative to QROOT is a file fix/lint/analyze cover. Without
# any of the three commands no file is covered (a config may have only checks).
is_checked() {
  is_eligible "$1" || return 1
  jq -e '.quality | [.fix, .lint, .analyze] | any(. != null and length > 0)' "$CONFIG" >/dev/null 2>&1 || return 1
  matches_filters .quality "$1"
}

# Prints the number of .quality.checks entries.
check_count() {
  jq -r '.quality.checks // [] | length' "$CONFIG"
}

# Checks that a path relative to QROOT is a file the check number $1 covers.
is_checked_by() {
  is_eligible "$2" && matches_filters ".quality.checks[$1]" "$2"
}

# Checks that any part of the configuration (fix/lint/analyze or a check) covers a file.
is_covered() {
  local i=0 n
  is_checked "$1" && return 0
  is_eligible "$1" || return 1
  n=$(check_count)
  while [ "$i" -lt "$n" ]; do
    matches_filters ".quality.checks[$i]" "$1" && return 0
    i=$((i + 1))
  done
  return 1
}

# Reads the check number $1 into CMD, CHECK_NAME, CHECK_FILES ("true": the files
# are passed to the command; "false": the command checks the whole project)
# and CHECK_ON_EDIT ("true": also after each file edit). A string command runs
# through bash -c with the files as its positional arguments: a string that
# names "$@" or "$*" (also as ${@}, ${*}) places them itself (e.g. in a pipeline), any other string
# gets "$@" appended at its end.
read_check() {
  local i="$1" line
  CMD=()
  CHECK_NAME=$(jq -r ".quality.checks[$i].name" "$CONFIG")
  CHECK_FILES=$(jq -r ".quality.checks[$i] | if .files == false then \"false\" else \"true\" end" "$CONFIG")
  CHECK_ON_EDIT=$(jq -r ".quality.checks[$i] | if has(\"onEdit\") then (.onEdit | tostring)
      else (.files != false | tostring) end" "$CONFIG")
  if [ "$(jq -r ".quality.checks[$i].command | type" "$CONFIG")" = "string" ]; then
    line=$(jq -r ".quality.checks[$i].command" "$CONFIG")
    case "$line" in
      *'$@'* | *'$*'* | *'${@}'* | *'${*}'*) ;;
      *) line="$line \"\$@\"" ;;
    esac
    CMD=(bash -c "$line" taskflow-check)
  else
    while IFS= read -r line; do
      CMD+=("$line")
    done < <(jq -r ".quality.checks[$i].command[]" "$CONFIG")
  fi
}

# Runs a command in QROOT, inside DDEV or directly according to .quality.runner.
# Returns 127 when the tool (or the DDEV project) is not available.
run_tool() {
  if [ -z "$_RUNNER" ]; then
    _RUNNER=$(jq -r '.quality.runner // "auto"' "$CONFIG")
    if [ "$_RUNNER" = "ddev" ] && is_linked_worktree "$QROOT"; then
      # DDEV mounts the main tree: in a worktree it would check the wrong files.
      _RUNNER=unavailable-worktree
    elif [ "$_RUNNER" = "auto" ] && is_linked_worktree "$QROOT"; then
      _RUNNER=local
    elif [ "$_RUNNER" = "auto" ] || [ "$_RUNNER" = "ddev" ]; then
      if [ -d "$QROOT/.ddev" ] && command -v ddev >/dev/null 2>&1 \
        && [ "$( (cd "$QROOT" && ddev describe -j 2>/dev/null) | jq -r '.raw.status // empty' 2>/dev/null)" = "running" ]; then
        _RUNNER=ddev
      elif [ "$_RUNNER" = "ddev" ]; then
        _RUNNER=unavailable
      else
        _RUNNER=local
      fi
    fi
  fi
  case "$_RUNNER" in
    unavailable)
      echo "DDEV project is not running."
      return 127 ;;
    unavailable-worktree)
      echo "runner \"ddev\" cannot check a linked worktree: DDEV mounts the main working tree."
      return 127 ;;
    ddev)
      (cd "$QROOT" && ddev exec --raw -- "$@") ;;
    *)
      case "$1" in
        */*) [ -x "$QROOT/$1" ] || [ -x "$1" ] || { echo "$1: not found or not executable"; return 127; } ;;
        *) command -v "$1" >/dev/null 2>&1 || { echo "$1: command not found"; return 127; } ;;
      esac
      (cd "$QROOT" && "$@") ;;
  esac
}

# 125-127: the tool could not be started (missing binary, interpreter, container).
is_unavailable_rc() {
  [ "$1" -ge 125 ] && [ "$1" -le 127 ]
}

# Drops noise lines DDEV prints on a failed command.
filter_noise() {
  grep -v -e "Failed to execute command" -e "^OCI runtime exec failed"
}

# Runs lint, analyze and .quality.checks for files of one repository (paths relative to QROOT,
# load_config must have succeeded). Prints a report and returns RC_OK,
# RC_VIOLATIONS, RC_PROJECT (only whole-project checks failed) or RC_UNAVAILABLE
# (nothing failed, but a tool could not run).
check_group() {
  local key out rc result=$RC_OK f i n
  local -a base=() sel=()

  # Adds the outcome of one tool run ($1 label, $2 output, $3 exit code,
  # $4 "project" for a whole-project check) to result.
  record() {
    if [ "$3" -eq 0 ]; then
      return 0
    elif is_unavailable_rc "$3"; then
      echo "== $1: tool unavailable in $QROOT =="
      echo "$2" | filter_noise | head -5
      result=$(worse_rc "$result" "$RC_UNAVAILABLE")
    elif [ "${4:-}" = "project" ]; then
      echo "== $1: whole-project check failed in $QROOT; the violations may be outside the changed files =="
      echo "$2" | filter_noise
      result=$(worse_rc "$result" "$RC_PROJECT")
    else
      echo "== $1: $QROOT =="
      echo "$2" | filter_noise
      result=$RC_VIOLATIONS
    fi
  }

  for f in "$@"; do
    is_checked "$f" && base+=("$f")
  done
  if [ "${#base[@]}" -gt 0 ]; then
    for key in lint analyze; do
      read_cmd "$key"
      [ "${#CMD[@]}" -gt 0 ] || continue
      # Tools must not read stdin: callers iterate over lists fed through it.
      out=$(run_tool "${CMD[@]}" "${base[@]}" 2>&1 </dev/null 3<&-); rc=$?
      record "$key" "$out" "$rc"
    done
  fi

  n=$(check_count); i=0
  while [ "$i" -lt "$n" ]; do
    sel=()
    for f in "$@"; do
      is_checked_by "$i" "$f" && sel+=("$f")
    done
    if [ "${#sel[@]}" -gt 0 ]; then
      read_check "$i"
      if [ "$CHECK_FILES" = "true" ]; then
        out=$(run_tool "${CMD[@]}" "${sel[@]}" 2>&1 </dev/null 3<&-); rc=$?
        record "$CHECK_NAME" "$out" "$rc"
      else
        out=$(run_tool "${CMD[@]}" 2>&1 </dev/null 3<&-); rc=$?
        record "$CHECK_NAME" "$out" "$rc" project
      fi
    fi
    i=$((i + 1))
  done
  return $result
}

# Checks absolute file paths that may belong to different repositories.
# Prints the combined report; returns the worst result (see worse_rc). Repositories without quality checks are skipped.
check_files() {
  local f root rel prev="" result=$RC_OK rc
  local -a group=()
  local lines
  lines=$(for f in "$@"; do
    root=$(repo_root_of "$f") || continue
    echo "$root	${f#"$root"/}"
  done | sort -u)

  flush() {
    [ -n "$prev" ] && [ "${#group[@]}" -gt 0 ] || return 0
    check_group "${group[@]}"; rc=$?
    result=$(worse_rc "$result" "$rc")
  }

  while IFS='	' read -r -u 3 root rel; do
    [ -n "$root" ] || continue
    if [ "$root" != "$prev" ]; then
      flush
      group=(); prev="$root"
      if ! load_config "$root"; then
        if [ -n "$CONFIG_ERROR" ]; then
          echo "== config error == $CONFIG_ERROR"
          result=$(worse_rc "$result" "$RC_UNAVAILABLE")
        fi
        prev=""; continue
      fi
    fi
    [ -n "$prev" ] || continue
    is_covered "$rel" && group+=("$rel")
  done 3<<EOF
$lines
EOF
  flush
  return $result
}

# Plugin data dir of the runtime, else a per-user cache dir (never a shared /tmp).
if [ -n "${CLAUDE_PLUGIN_DATA:-}" ]; then
  SESSIONS_DIR="$CLAUDE_PLUGIN_DATA/sessions"
elif [ -n "${KIMI_CODE_HOME:-}" ]; then
  SESSIONS_DIR="$KIMI_CODE_HOME/plugin-data/taskflow/sessions"
else
  SESSIONS_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/taskflow/sessions"
fi

# Per-session state directory (files touched by Edit/Write, Stop hook counters).
session_dir() {
  local sid="${1:-default}" d
  sid=$(echo "$sid" | tr -c 'A-Za-z0-9_-' '_')
  d="$SESSIONS_DIR/$sid"
  mkdir -p "$d" && touch "$d"
  echo "$d"
}

# Removes state of sessions untouched for two weeks.
cleanup_sessions() {
  [ -d "$SESSIONS_DIR" ] || return 0
  find "$SESSIONS_DIR" -mindepth 1 -maxdepth 1 -type d -mtime +14 -exec rm -rf {} + 2>/dev/null
  return 0
}
