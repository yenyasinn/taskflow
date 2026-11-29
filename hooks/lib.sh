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
  for f in phpcs.xml phpcs.xml.dist .phpcs.xml phpstan.neon phpstan.neon.dist \
    .eslintrc .eslintrc.json .eslintrc.js eslint.config.js eslint.config.mjs \
    pyproject.toml setup.cfg .ruff.toml ruff.toml; do
    [ -f "$QROOT/$f" ] && echo "$QROOT/$f"
  done
  return 0
}

# Checks that a path relative to QROOT is a file the configuration covers.
is_checked() {
  local f="$1" pat ext ok
  [ -f "$QROOT/$f" ] || return 1
  case "$f" in .claude/* | .git/*) return 1 ;; esac

  if jq -e '.quality.extensions | type == "array" and length > 0' "$CONFIG" >/dev/null 2>&1; then
    ok=0
    while IFS= read -r ext; do
      case "$f" in *."$ext") ok=1; break ;; esac
    done < <(jq -r '.quality.extensions[]' "$CONFIG")
    [ "$ok" -eq 1 ] || return 1
  fi

  ok=0
  while IFS= read -r pat; do
    # shellcheck disable=SC2254
    case "$f" in $pat) ok=1; break ;; esac
  done < <(jq -r '.quality.include // ["*"] | .[]' "$CONFIG")
  [ "$ok" -eq 1 ] || return 1

  while IFS= read -r pat; do
    # shellcheck disable=SC2254
    case "$f" in $pat) return 1 ;; esac
  done < <(jq -r '.quality.exclude // ["vendor/*", "*/vendor/*", "node_modules/*", "*/node_modules/*"] | .[]' "$CONFIG")
  return 0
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

# Runs lint and analyze for files of one repository (paths relative to QROOT,
# load_config must have succeeded). Prints a report and returns RC_OK,
# RC_VIOLATIONS or RC_UNAVAILABLE (nothing failed, but a tool could not run).
check_group() {
  local key out rc result=$RC_OK
  for key in lint analyze; do
    read_cmd "$key"
    [ "${#CMD[@]}" -gt 0 ] || continue
    # Tools must not read stdin: callers iterate over lists fed through it.
    out=$(run_tool "${CMD[@]}" "$@" 2>&1 </dev/null 3<&-); rc=$?
    if [ "$rc" -eq 0 ]; then
      continue
    elif is_unavailable_rc "$rc"; then
      echo "== $key: tool unavailable in $QROOT =="
      echo "$out" | filter_noise | head -5
      [ "$result" -eq "$RC_VIOLATIONS" ] || result=$RC_UNAVAILABLE
    else
      echo "== $key: $QROOT =="
      echo "$out" | filter_noise
      result=$RC_VIOLATIONS
    fi
  done
  return $result
}

# Checks absolute file paths that may belong to different repositories.
# Prints the combined report; returns the worst result (violations beat
# unavailable tools). Repositories without quality checks are skipped.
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
    if [ "$rc" -eq "$RC_VIOLATIONS" ]; then result=$RC_VIOLATIONS
    elif [ "$rc" -eq "$RC_UNAVAILABLE" ] && [ "$result" -eq "$RC_OK" ]; then result=$RC_UNAVAILABLE
    fi
  }

  while IFS='	' read -r -u 3 root rel; do
    [ -n "$root" ] || continue
    if [ "$root" != "$prev" ]; then
      flush
      group=(); prev="$root"
      if ! load_config "$root"; then
        if [ -n "$CONFIG_ERROR" ]; then
          echo "== config error == $CONFIG_ERROR"
          [ "$result" -eq "$RC_VIOLATIONS" ] || result=$RC_UNAVAILABLE
        fi
        prev=""; continue
      fi
    fi
    [ -n "$prev" ] || continue
    is_checked "$rel" && group+=("$rel")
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
