#!/usr/bin/env bash
# Stop: run .quality.lint, .quality.analyze and .quality.checks on the files this session edited
# (recorded by quality-file.sh) before Claude replies. Files the session did not
# touch (e.g. a developer's permanent local changes) are never checked.
# On violations the report goes back to Claude (exit 2), at most MAX_BLOCKS times
# per user turn.
input=$(cat)
source "$(dirname "$0")/lib.sh"

MAX_BLOCKS=3
sid=$(echo "$input" | jq -r '.session_id // empty')
# "true"/"false" when the runtime reports whether this stop continues a blocked turn
# (Claude Code, Codex); "unknown" otherwise (Kimi), where quality-reset.sh resets the
# counter on each new user prompt instead.
active=$(echo "$input" | jq -r 'if has("stop_hook_active") then (.stop_hook_active | tostring) else "unknown" end')
sdir=$(session_dir "$sid")

# A new user turn starts: reset the block counter and drop stale sessions.
if [ "$active" = "false" ]; then
  echo 0 >"$sdir/blocks"
  cleanup_sessions
fi

[ -s "$sdir/touched" ] || exit 0
files=()
while IFS= read -r f; do
  [ -f "$f" ] && files+=("$f")
done < <(sort -u "$sdir/touched")
[ "${#files[@]}" -gt 0 ] || exit 0

# Skip if the files, their contents and the configurations are unchanged since
# the last successful check.
configs=$(for f in "${files[@]}"; do
  r=$(repo_root_of "$f") && load_config "$r" && { echo "$CONFIG"; config_inputs; }
done | sort -u)
hash=$( { printf '%s\n' "${files[@]}"; cat "${files[@]}"; echo "$configs" | while IFS= read -r c; do cat "$c" 2>/dev/null; done; } | cksum | cut -d' ' -f1)
[ "$(cat "$sdir/passed" 2>/dev/null)" = "$hash" ] && exit 0

# Nothing changed since the last block: the agent could not fix the violations
# (e.g. old violations in a legacy file). Blocking again would only loop, also
# where the runtime gives no stop_hook_active (Kimi). Tell the user once.
if [ "$(cat "$sdir/blocked" 2>/dev/null)" = "$hash" ]; then
  [ "$(cat "$sdir/blocked_told" 2>/dev/null)" = "$hash" ] && exit 0
  echo "$hash" >"$sdir/blocked_told"
  jq -n '{systemMessage: "taskflow: code quality violations remain in the edited files; the agent made no changes after the last report. Fix them or commit knowingly."}'
  exit 0
fi

# Only whole-project checks failed for this state, every tool ran, and the user
# was told: the result cannot change until the files or the configuration do.
[ "$(cat "$sdir/project" 2>/dev/null)" = "$hash" ] && exit 0

report=$(check_files "${files[@]}"); rc=$?

if [ "$rc" -eq "$RC_OK" ]; then
  echo "$hash" >"$sdir/passed"
  exit 0
fi
if [ "$rc" -eq "$RC_PROJECT" ]; then
  # Only whole-project checks failed. Their violations may predate the session or
  # sit in files it did not touch, so blocking would push the agent to fix
  # unrelated code. Tell the user once per file state instead.
  if echo "$report" | grep -q "^== .*: tool unavailable in "; then
    # A tool could not run as well: re-check on every stop (it may come back and
    # find violations in the edited files), but tell the user only once.
    [ "$(cat "$sdir/project_told" 2>/dev/null)" = "$hash" ] && exit 0
    echo "$hash" >"$sdir/project_told"
  else
    echo "$hash" >"$sdir/project"
  fi
  jq -n --arg m "taskflow: a whole-project check failed; the violations may be outside the edited files. $(echo "$report" | head -3 | tr '\n' ' ')" \
    '{systemMessage: $m}'
  exit 0
fi
if [ "$rc" -eq "$RC_UNAVAILABLE" ]; then
  # Never block on a broken environment. Re-check on every stop (the tools may come
  # back), but tell the user only once per file state.
  [ "$(cat "$sdir/unavailable" 2>/dev/null)" = "$hash" ] && exit 0
  echo "$hash" >"$sdir/unavailable"
  jq -n --arg m "taskflow: code quality tools are unavailable, changed files were not checked. $(echo "$report" | head -3 | tr '\n' ' ')" \
    '{systemMessage: $m}'
  exit 0
fi

blocks=$(( $(cat "$sdir/blocks" 2>/dev/null || echo 0) + 1 ))
echo "$blocks" >"$sdir/blocks"
echo "$hash" >"$sdir/blocked"
if [ "$blocks" -gt "$MAX_BLOCKS" ]; then
  # Loop guard: after several failed attempts let Claude stop.
  jq -n --arg m "taskflow: code quality check still fails after $MAX_BLOCKS fix attempts. Fix the violations manually before committing." \
    '{systemMessage: $m}'
  exit 0
fi

{
  echo "Code quality check failed (attempt $blocks of $MAX_BLOCKS). Fix the violations in the files you changed:"
  echo "$report"
} >&2
exit 2
