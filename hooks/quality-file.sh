#!/usr/bin/env bash
# PostToolUse (file edits): run .quality.fix and .quality.lint on each edited file,
# then the .quality.checks entries with onEdit that cover it, and remember the
# files for the Stop hook.
#  - Claude Code: Edit/Write/MultiEdit give the path in tool_input.file_path;
#  - Codex: apply_patch gives a patch in tool_input.command, one or more files
#    in "*** Add File: <path>", "*** Update File: <path>", "*** Move to: <path>";
#  - Kimi: file tools give the path in tool_input.path. Kimi's PostToolUse cannot
#    block or add context, so there the results only matter for the Stop hook.
# Results:
#  - violations the fixer could not fix: stderr + exit 2 (the agent must fix them);
#  - success: additionalContext "lint passed", so the agent can tell the hook ran;
#  - a tool that cannot run, or a failed whole-project check (files: false):
#    additionalContext, exit 0 (never blocks).
input=$(cat)
source "$(dirname "$0")/lib.sh"

cwd=$(echo "$input" | jq -r '.cwd // empty')
base="${cwd:-${CLAUDE_PROJECT_DIR:-$PWD}}"
sid=$(echo "$input" | jq -r '.session_id // empty')

# Paths of the edited files, one per line.
edited_files() {
  local f patch
  f=$(echo "$input" | jq -r '(.tool_response | if type == "object" then .filePath else empty end)
    // (.tool_input | if type == "object" then (.file_path // .path) else empty end) // empty')
  if [ -n "$f" ]; then
    echo "$f"
    return
  fi
  patch=$(echo "$input" | jq -r '.tool_input | if type == "string" then . else (.command // .input // .patch // empty) end')
  echo "$patch" | tr -d '\r' | sed -n -e 's/^\*\*\* Add File: //p' -e 's/^\*\*\* Update File: //p' -e 's/^\*\*\* Move to: //p'
}

CONTEXT=""
ERRORS=""

context_add() { CONTEXT="${CONTEXT}${CONTEXT:+ }$1"; }

# Checks one file; appends to CONTEXT or ERRORS.
process_file() {
  local abs root rel
  abs=$(abs_path "$1" "$base") || return 0
  root=$(repo_root_of "$abs") || return 0
  if ! load_config "$root"; then
    [ -z "$CONFIG_ERROR" ] || context_add "taskflow: $CONFIG_ERROR"
    return 0
  fi
  rel="${abs#"$root"/}"
  is_covered "$rel" || return 0

  # Remember the file for the Stop hook of this session.
  echo "$abs" >>"$(session_dir "$sid")/touched"

  if is_checked "$rel"; then
    fix_and_lint "$rel"
  fi
  run_edit_checks "$rel"
}

# Runs .quality.fix and .quality.lint on one file (relative to QROOT).
fix_and_lint() {
  local rel="$1" out rc before note=""
  read_cmd fix
  # fixScope "new": leave files that already exist in HEAD alone, so the fixer
  # does not reformat a whole legacy file for a one-line change.
  if [ "$(jq -r '.quality.fixScope // "all"' "$CONFIG")" = "new" ] \
    && "${GIT[@]}" -C "$QROOT" cat-file -e "HEAD:$rel" 2>/dev/null; then
    CMD=()
  fi
  if [ "${#CMD[@]}" -gt 0 ]; then
    before=$(cksum <"$QROOT/$rel")
    out=$(run_tool "${CMD[@]}" "$rel" 2>&1 </dev/null); rc=$?
    if is_unavailable_rc "$rc"; then
      note="taskflow: fixer unavailable: $(echo "$out" | filter_noise | head -1)."
    elif [ "$before" != "$(cksum <"$QROOT/$rel")" ]; then
      note="taskflow: the fixer rewrote $rel; re-read it before the next edit."
    fi
  fi
  [ -z "$note" ] || context_add "$note"

  read_cmd lint
  [ "${#CMD[@]}" -gt 0 ] || return 0
  out=$(run_tool "${CMD[@]}" "$rel" 2>&1 </dev/null); rc=$?
  if [ "$rc" -eq 0 ]; then
    context_add "taskflow: lint passed for $rel."
  elif is_unavailable_rc "$rc"; then
    context_add "taskflow: linter unavailable, $rel was not checked: $(echo "$out" | filter_noise | head -1)"
  else
    ERRORS="${ERRORS}Lint: $rel still has violations that could not be fixed automatically:
$(echo "$out" | filter_noise)
"
  fi
}

# Whole-project checks already run in this hook call ("<root>#<index>" per line):
# a patch with several files runs each of them once.
PROJECT_DONE=""

# Runs the .quality.checks entries with onEdit that cover one file.
run_edit_checks() {
  local rel="$1" out rc i=0 n
  n=$(check_count)
  while [ "$i" -lt "$n" ]; do
    if is_checked_by "$i" "$rel"; then
      read_check "$i"
      if [ "$CHECK_ON_EDIT" != "true" ]; then
        :
      elif [ "$CHECK_FILES" = "true" ]; then
        out=$(run_tool "${CMD[@]}" "$rel" 2>&1 </dev/null); rc=$?
        if [ "$rc" -eq 0 ]; then
          context_add "taskflow: $CHECK_NAME passed for $rel."
        elif is_unavailable_rc "$rc"; then
          context_add "taskflow: $CHECK_NAME unavailable, $rel was not checked: $(echo "$out" | filter_noise | head -1)"
        else
          ERRORS="${ERRORS}Check $CHECK_NAME failed after editing $rel:
$(echo "$out" | filter_noise)
"
        fi
      elif ! printf '%s\n' "$PROJECT_DONE" | grep -qxF "$QROOT#$i"; then
        PROJECT_DONE="$PROJECT_DONE$QROOT#$i
"
        # A whole-project check: its violations may be outside this file, so it
        # informs the agent instead of blocking.
        out=$(run_tool "${CMD[@]}" 2>&1 </dev/null); rc=$?
        if [ "$rc" -eq 0 ]; then
          context_add "taskflow: $CHECK_NAME passed."
        elif is_unavailable_rc "$rc"; then
          context_add "taskflow: $CHECK_NAME unavailable: $(echo "$out" | filter_noise | head -1)"
        else
          context_add "taskflow: whole-project check $CHECK_NAME failed; the violations may be outside $rel: $(echo "$out" | filter_noise | head -5 | tr '\n' ' ')"
        fi
      fi
    fi
    i=$((i + 1))
  done
}

while IFS= read -r f; do
  [ -n "$f" ] && process_file "$f"
done < <(edited_files)

if [ -n "$ERRORS" ]; then
  { [ -z "$CONTEXT" ] || echo "$CONTEXT"; printf '%s' "$ERRORS"; } >&2
  exit 2
fi
[ -z "$CONTEXT" ] || jq -n --arg c "$CONTEXT" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $c}}'
exit 0
