#!/usr/bin/env bash
# PostToolUse (Edit|Write|MultiEdit): run .quality.fix and .quality.lint on the
# edited file and remember it for the Stop hook.
#  - violations the fixer could not fix: stderr + exit 2 (Claude must fix them);
#  - success: additionalContext "lint passed", so Claude can tell the hook ran;
#  - a tool that cannot run: additionalContext, exit 0 (never blocks).
input=$(cat)
source "$(dirname "$0")/lib.sh"

file=$(echo "$input" | jq -r '.tool_response.filePath // .tool_input.file_path // empty')
[ -n "$file" ] || exit 0
cwd=$(echo "$input" | jq -r '.cwd // empty')
abs=$(abs_path "$file" "${cwd:-${CLAUDE_PROJECT_DIR:-$PWD}}") || exit 0
root=$(repo_root_of "$abs") || exit 0

context() {
  jq -n --arg c "$1" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $c}}'
}

if ! load_config "$root"; then
  [ -z "$CONFIG_ERROR" ] || context "taskflow: $CONFIG_ERROR"
  exit 0
fi
rel="${abs#"$root"/}"
is_checked "$rel" || exit 0

# Remember the file for the Stop hook of this session.
sid=$(echo "$input" | jq -r '.session_id // empty')
echo "$abs" >>"$(session_dir "$sid")/touched"

note=""
read_cmd fix
if [ "${#CMD[@]}" -gt 0 ]; then
  before=$(cksum <"$abs")
  out=$(run_tool "${CMD[@]}" "$rel" 2>&1 </dev/null); rc=$?
  if is_unavailable_rc "$rc"; then
    note="taskflow: fixer unavailable: $(echo "$out" | filter_noise | head -1). "
  elif [ "$before" != "$(cksum <"$abs")" ]; then
    note="taskflow: the fixer rewrote $rel; re-read it before the next edit. "
  fi
fi

read_cmd lint
if [ "${#CMD[@]}" -eq 0 ]; then
  [ -z "$note" ] || context "$note"
  exit 0
fi
out=$(run_tool "${CMD[@]}" "$rel" 2>&1 </dev/null); rc=$?
if [ "$rc" -eq 0 ]; then
  context "${note}taskflow: lint passed for $rel."
  exit 0
fi
if is_unavailable_rc "$rc"; then
  context "${note}taskflow: linter unavailable, $rel was not checked: $(echo "$out" | filter_noise | head -1)"
  exit 0
fi

{
  [ -z "$note" ] || echo "$note"
  echo "Lint: $rel still has violations that could not be fixed automatically:"
  echo "$out" | filter_noise
} >&2
exit 2
