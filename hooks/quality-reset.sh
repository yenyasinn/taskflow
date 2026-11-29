#!/usr/bin/env bash
# UserPromptSubmit: a new user prompt starts a new turn, so reset the Stop hook's
# block counter. Needed where Stop input has no stop_hook_active field (Kimi).
input=$(cat)
source "$(dirname "$0")/lib.sh"
sid=$(echo "$input" | jq -r '.session_id // empty')
echo 0 >"$(session_dir "$sid")/blocks"
cleanup_sessions
exit 0
