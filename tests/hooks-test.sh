#!/usr/bin/env bash
# Tests for the taskflow quality hooks. Builds throwaway git repositories with fake
# linters; never touches real projects. Usage: tests/hooks-test.sh
set -u
HOOKS="$(cd "$(dirname "$0")/../hooks" && pwd)"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
export CLAUDE_PLUGIN_DATA="$TMP/data"
unset CLAUDE_PROJECT_DIR
fails=0
pass() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; sed 's/^/  | /' "$TMP/err" "$TMP/out" 2>/dev/null; fails=$((fails + 1)); }

# check <name> <expected rc> <actual rc> [text expected in stdout+stderr]
check() {
  if [ "$2" = "$3" ] && { [ -z "${4:-}" ] || cat "$TMP/out" "$TMP/err" | grep -q -- "$4"; }; then
    pass "$1"
  else
    fail "$1 (expected rc=$2 '${4:-}', got rc=$3)"
  fi
}
# check_absent <name> <text that must not appear>
check_absent() {
  if cat "$TMP/out" "$TMP/err" | grep -q -- "$2"; then fail "$1"; else pass "$1"; fi
}
# check_json <name>: stdout must be valid JSON (or empty)
check_json() {
  if [ ! -s "$TMP/out" ] || jq -e . "$TMP/out" >/dev/null 2>&1; then pass "$1"; else fail "$1: invalid JSON"; fi
}

# file_hook <path> [session] [cwd]
file_hook() {
  jq -n --arg f "$1" --arg s "${2:-s1}" --arg c "${3:-$REPO}" \
    '{session_id: $s, cwd: $c, tool_name: "Edit", tool_input: {file_path: $f}}' \
    | "$HOOKS/quality-file.sh" >"$TMP/out" 2>"$TMP/err"
}
# stop_hook [active] [session] [cwd]
stop_hook() {
  jq -n --argjson a "${1:-false}" --arg s "${2:-s1}" --arg c "${3:-$REPO}" \
    '{session_id: $s, cwd: $c, stop_hook_active: $a}' \
    | "$HOOKS/quality-stop.sh" >"$TMP/out" 2>"$TMP/err"
}
manual() { (cd "$REPO" && "$HOOKS/quality-check.sh" "$@") >"$TMP/out" 2>"$TMP/err"; }
# patch_hook <patch text> [session] [cwd]: Codex apply_patch event
patch_hook() {
  jq -n --arg p "$1" --arg s "${2:-s1}" --arg c "${3:-$REPO}" \
    '{session_id: $s, cwd: $c, tool_name: "apply_patch", tool_input: {command: $p}}' \
    | "$HOOKS/quality-file.sh" >"$TMP/out" 2>"$TMP/err"
}

# Fake tools: lint fails on files containing BAD and logs its arguments;
# fix replaces FIXME with fixed.
make_repo() {
  local r="$1"
  mkdir -p "$r/src" "$r/vendor/pkg" "$r/bin" "$r/.claude"
  git -C "$r" init -q && git -C "$r" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  cat >"$r/bin/lint" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$(dirname "$0")/lint.args"
rc=0; for f in "$@"; do grep -q BAD "$f" && { echo "$f: BAD found"; rc=1; }; done; exit $rc
S
  cat >"$r/bin/fix" <<'S'
#!/usr/bin/env bash
for f in "$@"; do sed -i.bak 's/FIXME/fixed/' "$f" && rm -f "$f.bak"; done
S
  chmod +x "$r/bin/lint" "$r/bin/fix"
}
config() { echo "$1" >"$REPO/.claude/taskflow.json"; }
STD='{"quality":{"runner":"local","include":["src/*"],"extensions":["php"],"fix":["./bin/fix"],"lint":["./bin/lint"],"analyze":["./bin/lint"]}}'

REPO="$TMP/repo"; make_repo "$REPO"; cd "$REPO" || exit 1
echo ok >src/a.php

echo "== opt-in"
file_hook "$REPO/src/a.php"; check "no config: file hook is a no-op" 0 $?
echo BAD >src/a.php; stop_hook; check "no config: stop hook is a no-op" 0 $?
config '{"stack":"drupal"}'
file_hook "$REPO/src/a.php"; check "no quality section: no-op" 0 $?
config '{"quality":{"lint":"./bin/lint src"}}'
file_hook "$REPO/src/a.php"; check "string command: config error reported, not blocking" 0 $? "must be an array"
check_json "string command: output is valid JSON"

echo "== file hook"
config "$STD"
echo FIXME >src/b.php
file_hook "$REPO/src/b.php"; check "clean file passes with context" 0 $? "lint passed for src/b.php"
check_json "success output is valid JSON"
grep -q fixed src/b.php && pass "fixer changed the file" || fail "fixer did not run"
grep -q "rewrote src/b.php" "$TMP/out" && pass "fixer change is reported" || fail "fixer change not reported"
file_hook "$REPO/src/a.php"; check "violation blocks with exit 2" 2 $? "BAD found"
file_hook "src/a.php"; check "relative path resolved against cwd" 2 $? "BAD found"
echo BAD >vendor/pkg/x.php; config '{"quality":{"runner":"local","lint":["./bin/lint"]}}'
file_hook "$REPO/vendor/pkg/x.php"; check "vendor excluded by default" 0 $?
check_absent "vendor file not linted" "BAD found"
config "$STD"
echo BAD >src/c.txt; file_hook "$REPO/src/c.txt"; check "other extension skipped" 0 $?
echo BAD >.claude/plan.php; config '{"quality":{"runner":"local","lint":["./bin/lint"]}}'
file_hook "$REPO/.claude/plan.php"; check ".claude/ never checked" 0 $?
config '{"quality":{"runner":"local","include":["src/*"],"exclude":["src/gen/*"],"lint":["./bin/lint"]}}'
mkdir -p src/gen && echo BAD >src/gen/g.php
file_hook "$REPO/src/gen/g.php"; check "custom exclude" 0 $?
config "$STD"
mkdir -p "src/sub dir" && echo BAD >"src/sub dir/a b.php"
file_hook "$REPO/src/sub dir/a b.php"; check "path with spaces" 2 $? "BAD found"
echo BAD >"src/Тест.php"
file_hook "$REPO/src/Тест.php"; check "non-ASCII file name" 2 $? "BAD found"
ln -s "$REPO" "$TMP/link"
file_hook "$TMP/link/src/a.php"; check "path through a symlink" 2 $? "BAD found"
mkdir -p "$TMP/nogit" && echo BAD >"$TMP/nogit/x.php"
file_hook "$TMP/nogit/x.php"; check "file outside any repository skipped" 0 $?
config '{"quality":{"runner":"local","include":["src/*"],"lint":["./bin/missing-linter"]}}'
file_hook "$REPO/src/a.php"; check "missing linter does not block" 0 $? "linter unavailable"
config '{"quality":{"runner":"local","include":["src/*"],"lint":["no-such-tool-xyz"]}}'
file_hook "$REPO/src/a.php"; check "missing command on PATH does not block" 0 $? "linter unavailable"

echo "== Codex apply_patch"
config "$STD"
echo ok >src/p1.php; echo BAD >src/p2.php
patch_hook "*** Begin Patch
*** Update File: src/p1.php
@@
-x
+ok
*** Add File: src/p2.php
+BAD
*** End Patch"; check "patch: violation in the second file blocks" 2 $? "src/p2.php"
check_absent "patch: clean file not reported as violation" "src/p1.php still has"
echo ok >src/p2.php
patch_hook "*** Begin Patch
*** Update File: src/p1.php
*** Update File: src/p2.php
*** End Patch"; check "patch: two clean files pass" 0 $? "lint passed for src/p2.php"
check_json "patch: output is valid JSON"
echo BAD >src/moved.php
patch_hook "*** Begin Patch
*** Update File: src/old.php
*** Move to: src/moved.php
*** End Patch"; check "patch: moved file checked at its new path" 2 $? "src/moved.php"
rm -f src/moved.php
patch_hook "*** Begin Patch
*** Delete File: src/gone.php
*** End Patch"; check "patch: deletion only is a no-op" 0 $?

echo "== Kimi"
rm -rf "$CLAUDE_PLUGIN_DATA"; config "$STD"
echo BAD >src/k.php
jq -n --arg c "$REPO" '{session_id: "k1", cwd: $c, hook_event_name: "PostToolUse", tool_name: "WriteFile", tool_input: {path: "src/k.php"}}' \
  | (cd "$TMP" && "$HOOKS/quality-file.sh") >"$TMP/out" 2>"$TMP/err"
check "tool_input.path, hook run from another directory" 2 $? "src/k.php"
kimi_stop() {
  jq -n --arg c "$REPO" '{session_id: "k1", cwd: $c, hook_event_name: "Stop", turn_id: "t1"}' \
    | "$HOOKS/quality-stop.sh" >"$TMP/out" 2>"$TMP/err"
}
kimi_stop; check "stop without stop_hook_active blocks (attempt 1)" 2 $? "attempt 1 of 3"
echo "BAD 2" >src/k.php
kimi_stop; check "counter is not reset without stop_hook_active" 2 $? "attempt 2 of 3"
echo "BAD 3" >src/k.php; kimi_stop; echo "BAD 4" >src/k.php; kimi_stop; rc=$?
check "loop guard ends the loop without stop_hook_active" 0 $rc "still fails after 3"
kimi_stop; check "unchanged files after a block: no new block" 0 $?
jq -n '{session_id: "k1", hook_event_name: "UserPromptSubmit"}' | "$HOOKS/quality-reset.sh" >"$TMP/out" 2>"$TMP/err"
check "reset hook succeeds" 0 $?
echo "BAD 5" >src/k.php
kimi_stop; check "new prompt resets the counter" 2 $? "attempt 1 of 3"
echo ok >src/k.php
kimi_stop; check "clean file passes" 0 $?

echo "== input formats"
config "$STD"; echo BAD >src/w.php
jq -n --arg f "$REPO/src/w.php" '{session_id: "f1", cwd: "/", tool_name: "Write", tool_input: {file_path: "ignored.php"}, tool_response: {filePath: $f}}' \
  | "$HOOKS/quality-file.sh" >"$TMP/out" 2>"$TMP/err"
check "Write: tool_response.filePath wins" 2 $? "src/w.php"
jq -n --arg f "$REPO/src/w.php" '{session_id: "f1", cwd: "/", tool_name: "MultiEdit", tool_input: {file_path: $f, edits: []}}' \
  | "$HOOKS/quality-file.sh" >"$TMP/out" 2>"$TMP/err"
check "MultiEdit file_path" 2 $? "src/w.php"
jq -n '{session_id: "f1", tool_name: "Edit", tool_input: {file_path: "src/w.php"}}' \
  | (cd "$TMP" && CLAUDE_PROJECT_DIR="$REPO" "$HOOKS/quality-file.sh") >"$TMP/out" 2>"$TMP/err"
check "no cwd: CLAUDE_PROJECT_DIR fallback" 2 $? "src/w.php"
jq -n --arg c "$REPO" '{session_id: "f1", cwd: $c, tool_name: "apply_patch", tool_input: "*** Begin Patch\n*** Update File: src/w.php\n*** End Patch"}' \
  | "$HOOKS/quality-file.sh" >"$TMP/out" 2>"$TMP/err"
check "string tool_input patch" 2 $? "src/w.php"
check_absent "no jq error leaks to the agent" "Cannot index"
patch_hook "$(printf '*** Begin Patch\r\n*** Update File: %s\r\n*** End Patch\r\n' "$REPO/src/w.php")"
check "CRLF patch with an absolute path" 2 $? "src/w.php"
echo ok >src/w.php
config '{"quality":{"runner":"local","include":["src/*"],"fix":["./bin/fix"]}}'
echo FIXME >src/fo.php
file_hook "$REPO/src/fo.php"; check "fix-only config" 0 $? "rewrote src/fo.php"
grep -q fixed src/fo.php && pass "fix-only: fixer ran" || fail "fix-only: fixer did not run"
echo FIXME >src/tracked.php; git add src/tracked.php; git -c user.email=t@t -c user.name=t commit -q -m tracked
config '{"quality":{"runner":"local","include":["src/*"],"fixScope":"new","fix":["./bin/fix"],"lint":["./bin/lint"]}}'
echo "FIXME 2" >src/tracked.php; echo FIXME >src/new.php
file_hook "$REPO/src/tracked.php"; check "fixScope new: tracked file passes lint" 0 $?
grep -q FIXME src/tracked.php && pass "fixScope new: tracked file not fixed" || fail "fixScope new: tracked file was fixed"
file_hook "$REPO/src/new.php"; grep -q fixed src/new.php && pass "fixScope new: new file fixed" || fail "fixScope new: new file not fixed"
rm -f src/fo.php src/new.php

echo "== config validation"
config '{"quality":{"lint":["./bin/lint"],}}'
manual src/a.php; check "invalid JSON: manual check exit 3" 3 $? "not valid JSON"
file_hook "$REPO/src/a.php"; check "invalid JSON: file hook reports, no block" 0 $? "not valid JSON"
config '{"quality":{"include":"src/*","lint":["./bin/lint"]}}'
manual src/a.php; check "include as a string: exit 3" 3 $? "quality.include must be an array"
config '{"quality":{"extensions":["php",1],"lint":["./bin/lint"]}}'
manual src/a.php; check "non-string extension: exit 3" 3 $? "quality.extensions must be an array"
config '{"quality":{"runner":"docker","lint":["./bin/lint"]}}'
manual src/a.php; check "unknown runner: exit 3" 3 $? "unknown value of quality.runner"
NOJQ="$TMP/nojq"; mkdir -p "$NOJQ"
for t in bash git sed grep cksum sort cut tr dirname basename cat head mkdir find touch rm env wc; do
  p=$(command -v "$t") && ln -sf "$p" "$NOJQ/$t"
done
config "$STD"
(cd "$REPO" && PATH="$NOJQ" "$HOOKS/quality-check.sh" src/a.php) >"$TMP/out" 2>"$TMP/err"
check "no jq: manual check exit 3" 3 $? "jq is not installed"
jq -n --arg f "$REPO/src/a.php" '{tool_input: {file_path: $f}}' >"$TMP/in.json"
PATH="$NOJQ" "$HOOKS/quality-file.sh" <"$TMP/in.json" >"$TMP/out" 2>"$TMP/err"
check "no jq: file hook is a no-op" 0 $?

echo "== tool configuration changes"
rm -rf "$CLAUDE_PLUGIN_DATA"
echo '<rules/>' >rules.xml
config '{"quality":{"runner":"local","include":["src/*"],"lint":["./bin/lint","--standard=./rules.xml"]}}'
echo ok >src/r.php; file_hook "$REPO/src/r.php" r1
stop_hook false r1; check "clean with custom rules" 0 $?
: >bin/lint.args; stop_hook false r1
[ -s bin/lint.args ] && fail "re-run without changes" || pass "unchanged rules: skipped"
echo '<rules v="2"/>' >rules.xml; stop_hook false r1
[ -s bin/lint.args ] && pass "changed rules file: re-checked" || fail "rules change ignored"
rm -f src/r.php rules.xml

echo "== mixed results across repositories"
MX="$TMP/mixed"; mkdir -p "$MX"; make_repo "$MX/a"; make_repo "$MX/b"
echo '{"quality":{"runner":"local","include":["src/*"],"lint":["./bin/lint"]}}' >"$MX/a/.claude/taskflow.json"
echo '{"quality":{"runner":"local","include":["src/*"],"lint":["./bin/missing"]}}' >"$MX/b/.claude/taskflow.json"
echo BAD >"$MX/a/src/x.php"; echo ok >"$MX/b/src/y.php"
(cd "$MX" && "$HOOKS/quality-check.sh" a/src/x.php b/src/y.php) >"$TMP/out" 2>"$TMP/err"
check "violations beat an unavailable tool" 1 $? "BAD found"

echo "== manifests"
ROOTDIR="$(cd "$HOOKS/.." && pwd)"
for s in $(jq -r '.hooks[][] | .hooks[] | .command' "$ROOTDIR/hooks/hooks.json" | grep -o 'hooks/[a-z-]*\.sh'; \
           jq -r '.hooks[].command' "$ROOTDIR/kimi.plugin.json" | grep -o 'hooks/[a-z-]*\.sh'); do
  [ -f "$ROOTDIR/$s" ] && pass "manifest script exists: $s" || fail "missing script: $s"
done
jq -r '.hooks[].command' "$ROOTDIR/kimi.plugin.json" | grep -qv '^bash ' && fail "kimi hook not run via bash" || pass "kimi hooks run via bash"

echo "== multi-repo workspace"
WS="$TMP/ws"; mkdir -p "$WS"; make_repo "$WS/sub"
echo "$STD" >"$WS/sub/.claude/taskflow.json"; echo BAD >"$WS/sub/src/w.php"
file_hook "$WS/sub/src/w.php" ws "$WS"; check "file in a sub-repository of a non-git workspace" 2 $? "BAD found"
stop_hook false ws "$WS"; check "stop hook finds the sub-repository file" 2 $? "BAD found"

echo "== stop hook"
rm -rf "$CLAUDE_PLUGIN_DATA"; config "$STD"
echo ok >src/a.php; echo BAD >src/dev-local.php     # developer's own change, never touched
stop_hook false s2; check "nothing touched: no-op" 0 $?
file_hook "$REPO/src/a.php" s2
echo BAD >src/a.php
stop_hook false s2; check "touched file violation blocks (attempt 1)" 2 $? "attempt 1 of 3"
check_absent "untouched developer file not reported" "dev-local"
stop_hook true s2; check "no change since the block: no new block, user told" 0 $? "violations remain"
check_json "no-change message is valid JSON"
stop_hook true s2; check "no change again: silent" 0 $?
check_absent "no-change message only once" "violations remain"
echo "BAD 2" >src/a.php
stop_hook true s2; check "attempt 2 after a change" 2 $? "attempt 2 of 3"
echo "BAD 3" >src/a.php; stop_hook true s2; echo "BAD 4" >src/a.php; stop_hook true s2; rc=$?
check "loop guard lets the agent stop" 0 $rc "still fails after 3"; check_json "loop guard output is valid JSON"
echo "BAD 5" >src/a.php
stop_hook false s2; check "new turn resets the counter" 2 $? "attempt 1 of 3"
stop_hook false s3; check "other session is isolated" 0 $?
echo ok >src/a.php
stop_hook false s2; check "clean touched files pass" 0 $?
: >bin/lint.args; stop_hook false s2; check "unchanged files skipped by hash" 0 $?
[ -s bin/lint.args ] && fail "linter ran despite unchanged hash" || pass "linter not re-run"
echo BAD >src/a.php
stop_hook false s2; check "content change invalidates the hash" 2 $? "BAD found"
rm src/a.php; stop_hook false s2; check "deleted touched file ignored" 0 $?
echo ok >src/a.php
config '{"quality":{"runner":"local","include":["src/*"],"analyze":["./bin/missing"]}}'
stop_hook false s2; check "unavailable analyzer: no block, system message" 0 $? "unavailable"
check_json "unavailable output is valid JSON"
stop_hook false s2; check "unavailable reported once per file state" 0 $?
check_absent "no repeated message" "unavailable"
config '{"quality":{"runner":"local","include":["src/*"],"analyze":["./bin/lint"]}}'; echo BAD >src/a.php
stop_hook false s2; check "re-checked once the tool is back" 2 $? "BAD found"
echo ok >src/a.php

echo "== several repositories, tool reading stdin"
MR="$TMP/multi"; mkdir -p "$MR"
for r in a b c; do
  make_repo "$MR/$r"
  # This linter drains stdin like `ddev exec` does.
  printf '#!/usr/bin/env bash\ncat >/dev/null\nexec "$(dirname "$0")/lint" "$@"\n' >"$MR/$r/bin/lint-stdin"
  chmod +x "$MR/$r/bin/lint-stdin"
  echo '{"quality":{"runner":"local","include":["src/*"],"lint":["./bin/lint-stdin"]}}' >"$MR/$r/.claude/taskflow.json"
  echo ok >"$MR/$r/src/1.php"; echo ok >"$MR/$r/src/2.php"
done
echo BAD >"$MR/c/src/2.php"
(cd "$MR" && "$HOOKS/quality-check.sh" a/src/1.php a/src/2.php b/src/1.php b/src/2.php c/src/1.php c/src/2.php) >"$TMP/out" 2>"$TMP/err"
check "violation in the last of three repositories is found" 1 $? "c/src/2.php\|src/2.php: BAD"
for r in a b c; do file_hook "$MR/$r/src/1.php" ms "$MR"; file_hook "$MR/$r/src/2.php" ms "$MR"; done
stop_hook false ms "$MR"; check "stop hook checks all repositories" 2 $? "BAD found"

echo "== worktree without its own config"
git -C "$REPO" add -A >/dev/null 2>&1; git -C "$REPO" -c user.email=t@t -c user.name=t commit -q -m files >/dev/null 2>&1
config "$STD"
git -C "$REPO" worktree add -q "$TMP/wt" -b wt >/dev/null 2>&1
rm -f "$TMP/wt/.claude/taskflow.json"; echo BAD >"$TMP/wt/src/w.php"
file_hook "$TMP/wt/src/w.php" wt "$TMP/wt"; check "worktree uses the main tree config" 2 $? "BAD found"
mkdir -p "$TMP/wt/.ddev"
echo '{"quality":{"runner":"ddev","include":["src/*"],"lint":["./bin/lint"]}}' >"$TMP/wt/.claude/taskflow.json"
file_hook "$TMP/wt/src/w.php" wt "$TMP/wt"; check "runner ddev refuses a linked worktree" 0 $? "cannot check a linked worktree"
rm -f "$TMP/wt/.claude/taskflow.json"

echo "== manual check"
config "$STD"; echo BAD >src/m.php
manual; check "usage error without files" 2 $?
manual src/m.php; check "violations: exit 1" 1 $? "BAD found"
manual src/a.php; check "clean: exit 0" 0 $? "passed"
manual src/c.txt "$TMP/nogit/x.php"; check "nothing applicable: exit 0" 0 $?
config '{"quality":{"runner":"local","include":["src/*"],"lint":["./bin/missing"]}}'
manual src/a.php; check "unavailable: exit 3" 3 $? "unavailable"
config '{"quality":{"lint":"./bin/lint"}}'
manual src/a.php; check "config error: exit 3 with message" 3 $? "must be an array"

echo "== checks"
MAIN_REPO="$REPO"
REPO="$TMP/chk"; make_repo "$REPO"; cd "$REPO" || exit 1
mkdir -p docs
cat >bin/spell <<'S'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$(dirname "$0")/spell.args"
rc=0; for f in "$@"; do [ -f "$f" ] && grep -q TYPO "$f" && { echo "$f: TYPO found"; rc=1; }; done; exit $rc
S
cat >bin/project <<'S'
#!/usr/bin/env bash
echo "args=$#" >>"$(dirname "$0")/project.args"
grep -rl PROJBAD docs src 2>/dev/null | sed 's/$/: PROJBAD found/' | grep . && exit 1; exit 0
S
chmod +x bin/spell bin/project
CHK='{"quality":{"runner":"local","include":["src/*"],"extensions":["php"],"lint":["./bin/lint"],"checks":[
  {"name":"spelling","command":["./bin/spell"],"include":["src/*","docs/*"]},
  {"name":"project","command":"./bin/project","include":["docs/*"],"files":false}]}}'
config "$CHK"
echo TYPO >docs/a.md; echo ok >docs/ok.md; echo ok >src/clean.php; : >bin/lint.args; : >bin/project.args
file_hook "$REPO/docs/a.md" ck; check "check on a file outside the lint filters blocks" 2 $? "Check spelling failed after editing docs/a.md"
grep -q "docs/a.md" bin/lint.args && fail "lint ran on a file outside its filters" || pass "lint skipped a file outside its filters"
file_hook "$REPO/docs/ok.md" ck; check "clean file passes the check" 0 $? "spelling passed for docs/ok.md"
check_json "check success output is valid JSON"
[ -s bin/project.args ] && fail "project check ran on edit without onEdit" || pass "project check waits for the stop"
echo TYPO >src/t.php
file_hook "$REPO/src/t.php" ck; check "lint passes, check fails: blocks" 2 $? "Check spelling failed"
grep -q "lint passed for src/t.php" "$TMP/err" && pass "lint result kept next to the check failure" || fail "lint result missing"
echo ok >docs/a.md; echo ok >src/t.php; echo PROJBAD >docs/p.md
file_hook "$REPO/docs/p.md" ck
stop_hook false ck; check "failed project check is reported, not blocking" 0 $? "whole-project check failed"
stop_hook false ck; check_absent "failed project check is reported once per state" "whole-project check failed"
grep -q "args=0" bin/project.args && pass "project check gets no file arguments" || fail "project check got files"
: >bin/project.args
stop_hook false ck; [ -s bin/project.args ] && fail "unchanged project failure re-checked" || pass "unchanged project failure not re-checked"
manual docs/ok.md; check "manual check: only a project check failed, exit 4" 4 $? "violations may be outside"
manual src/clean.php; check "project check skipped without its files" 0 $? "passed"
rm -f docs/p.md
config '{"quality":{"runner":"local","checks":[{"name":"s","command":"./bin/spell --flag","include":["docs/*"]}]}}'
: >bin/spell.args; echo TYPO >"docs/sp ace.md"
file_hook "$REPO/docs/sp ace.md" ck; check "string command with files" 2 $? "TYPO found"
grep -qx -- "--flag" bin/spell.args && grep -qx "docs/sp ace.md" bin/spell.args \
  && pass "string command keeps its words and gets the file as one argument" || fail "string command arguments"
config '{"quality":{"runner":"local","checks":[{"name":"p","command":["./bin/project"],"include":["docs/*"],"files":false,"onEdit":true}]}}'
: >bin/project.args; echo PROJBAD >docs/q.md
file_hook "$REPO/docs/ok.md" ck; check "project check with onEdit informs, not blocks" 0 $? "whole-project check p failed"
check_json "project check context is valid JSON"
: >bin/project.args
patch_hook "*** Begin Patch
*** Update File: docs/ok.md
*** Update File: docs/a.md
*** End Patch" ck
[ "$(wc -l <bin/project.args | tr -d ' ')" = 1 ] && pass "project check runs once for a patch of two files" || fail "project check ran $(wc -l <bin/project.args) times"
rm -f docs/q.md
config '{"quality":{"runner":"local","checks":[{"name":"m","command":["./bin/missing"],"include":["docs/*"]}]}}'
file_hook "$REPO/docs/ok.md" ck; check "missing check tool does not block" 0 $? "m unavailable"
for bad in '{"quality":{"checks":{}}}' '{"quality":{"checks":[{"command":["x"]}]}}' \
  '{"quality":{"checks":[{"name":"x","command":[]}]}}' '{"quality":{"checks":[{"name":"x","command":"x","files":"no"}]}}' \
  '{"quality":{"checks":[{"name":"x","command":"x","include":"docs/*"}]}}'; do
  config "$bad"
  file_hook "$REPO/docs/ok.md" ck; check "invalid checks reported, not blocking: $bad" 0 $? "quality.checks"
done

echo "== checks: string commands, filters, state"
echo ok >docs/keep.md
config '{"quality":{"runner":"local","checks":[{"name":"pipe","command":"./bin/spell | tee","include":["docs/*"]}]}}'
manual docs/keep.md; check "pipeline without \"\$@\" is a config error" 3 $? 'put "\$@" where the files go'
grep -qx ok docs/keep.md && pass "checked file left intact" || fail "checked file was overwritten"
config '{"quality":{"runner":"local","checks":[{"name":"pipe","command":"set -o pipefail; ./bin/spell \"$@\" | cat","include":["docs/*"]}]}}'
: >bin/spell.args; echo TYPO >docs/pp.md
manual docs/pp.md; check "pipeline with explicit \"\$@\" gets the files" 1 $? "TYPO found"
grep -qx "docs/pp.md" bin/spell.args && pass "files reach the command named by \"\$@\"" || fail "files did not reach the check"
config '{"quality":{"runner":"local","checks":[{"name":"x","command":"   "}]}}'
file_hook "$REPO/docs/ok.md" ck; check "whitespace-only command is a config error" 0 $? "quality.checks"
config '{"quality":{"runner":"local","checks":[1]}}'
file_hook "$REPO/docs/ok.md" ck; check "non-object check is a config error" 0 $? "must be an object"
config '{"quality":{"runner":"local","checks":[{"name":"","command":"x"}]}}'
file_hook "$REPO/docs/ok.md" ck; check "empty name is a config error" 0 $? "name must be"
config '{"quality":{"runner":"local","checks":[{"name":"s","command":["./bin/spell"],"include":["docs/*"],"exclude":["docs/skip/*"],"extensions":["md"]}]}}'
mkdir -p docs/skip; echo TYPO >docs/skip/s.md; echo TYPO >docs/t.txt
file_hook "$REPO/docs/skip/s.md" ck; check "check exclude" 0 $?
file_hook "$REPO/docs/t.txt" ck; check "check extensions" 0 $?
check_absent "excluded files not checked" "TYPO found"
config '{"quality":{"runner":"local","checks":[{"name":"s","command":["./bin/spell"],"include":["docs/*"]}]}}'
: >bin/lint.args; echo BAD >src/only.php
file_hook "$REPO/src/only.php" ok1; check "checks-only config ignores files outside the checks" 0 $?
[ -s bin/lint.args ] && fail "fix/lint ran without commands" || pass "no fix/lint without commands"
stop_hook false ok1; check "file outside the checks is not recorded for the stop" 0 $?
echo TYPO >docs/st.md
file_hook "$REPO/docs/st.md" st
stop_hook false st; check "stop blocks on a file covered only by a check" 2 $? "TYPO found"
stop_hook true st; check "no second block without changes" 0 $? "no changes after the last report"
echo '{"strict":false}' >cfg.json
config '{"quality":{"runner":"local","checks":[{"name":"s","command":["./bin/spell","--config=cfg.json"],"include":["docs/*"]}]}}'
echo ok >docs/st.md
stop_hook false st; check "stop passes after the fix" 0 $?
: >bin/spell.args
stop_hook false st; [ -s bin/spell.args ] && fail "unchanged state re-checked" || pass "unchanged state not re-checked"
echo '{"strict":true}' >cfg.json
stop_hook false st; [ -s bin/spell.args ] && pass "editing the check config re-checks" || fail "check config change ignored"
config '{"quality":{"runner":"local","checks":[{"name":"r","command":"./bin/spell 2>&1","include":["docs/*"]}]}}'
: >bin/spell.args
manual docs/ok.md; check "a redirection like 2>&1 is not a chain" 0 $? "passed"
grep -qx "docs/ok.md" bin/spell.args && pass "files appended after a redirection" || fail "files missing after a redirection"
config '{"quality":{"runner":"local","checks":[{"name":"b","command":"./bin/spell ${@} | cat","include":["docs/*"]}]}}'
: >bin/spell.args
manual docs/ok.md; check "\${@} is accepted as the files" 0 $? "passed"
[ "$(grep -cx "docs/ok.md" bin/spell.args)" = 1 ] && pass "\${@} gets the files once" || fail "files passed $(grep -cx docs/ok.md bin/spell.args) times"
config '{"quality":{"runner":"local","checks":[{"name":"p","command":"./bin/project | cat","include":["docs/*"],"files":false}]}}'
: >bin/project.args
manual docs/ok.md; check "whole-project string with a pipe is valid" 0 $? "passed"
grep -q "args=0" bin/project.args && pass "whole-project string gets no files" || fail "whole-project string got files"
config '{"quality":{"runner":"local","include":["src/*"],"lint":["./bin/lint"],"checks":[{"name":"p","command":["./bin/project"],"include":["src/*","docs/*"],"files":false}]}}'
echo BAD >src/mix.php; echo PROJBAD >docs/mix.md
manual src/mix.php; check "lint violation with a red project check: exit 1" 1 $? "whole-project check failed"
config '{"quality":{"runner":"local","include":["src/*"],"lint":["./bin/missing"],"checks":[{"name":"p","command":["./bin/project"],"include":["src/*"],"files":false}]}}'
manual src/mix.php; check "unavailable tool with a red project check: exit 4" 4 $? "whole-project check failed"
mkdir -p "$TMP/pb"
config '{"quality":{"runner":"local","include":["src/*"],"lint":["toolx"],"checks":[{"name":"p","command":["./bin/project"],"include":["src/*"],"files":false}]}}'
echo BAD >src/back.php; echo PROJBAD >docs/back.md
file_hook "$REPO/src/back.php" back
PATH="$TMP/pb:$PATH" stop_hook false back; check "unavailable tool with a red project check: reported" 0 $? "whole-project check failed"
PATH="$TMP/pb:$PATH" stop_hook false back; check_absent "mixed state reported once" "whole-project check failed"
cp bin/lint "$TMP/pb/toolx"
PATH="$TMP/pb:$PATH" stop_hook false back; check "tool back with unchanged files: re-checked and blocks" 2 $? "BAD found"
rm -f src/back.php docs/back.md
rm -f src/mix.php docs/mix.md
REPO="$MAIN_REPO"; cd "$REPO" || exit 1

echo "== ddev runner (fake ddev)"
mkdir -p "$TMP/fakebin" .ddev
cat >"$TMP/fakebin/ddev" <<'S'
#!/usr/bin/env bash
if [ "$1" = describe ]; then
  [ -f "$PWD/.ddev/stopped" ] && echo '{"raw":{"status":"stopped"}}' || echo '{"raw":{"status":"running"}}'
  exit 0
fi
[ "$1" = exec ] && [ "$2" = --raw ] && [ "$3" = -- ] || { echo "bad ddev args: $*"; exit 99; }
shift 3; exec "$@"
S
chmod +x "$TMP/fakebin/ddev"
PATH="$TMP/fakebin:$PATH"
config '{"quality":{"runner":"auto","include":["src/*"],"lint":["./bin/lint"]}}'
echo BAD >'src/d$HOME`x`.php'; : >bin/lint.args
file_hook "$REPO/src/d\$HOME\`x\`.php"; check "auto runner uses ddev exec --raw" 2 $? "BAD found"
grep -qF 'src/d$HOME`x`.php' bin/lint.args && pass "special characters passed literally" || fail "argument was reinterpreted"
config '{"quality":{"runner":"auto","checks":[{"name":"s","command":"./bin/lint","include":["src/*"]}]}}'
echo BAD >src/ds.php
file_hook "$REPO/src/ds.php"; check "string check command runs inside ddev exec" 2 $? "BAD found"
touch .ddev/stopped
config '{"quality":{"runner":"ddev","include":["src/*"],"lint":["./bin/lint"]}}'
file_hook "$REPO/src/a.php"; check "runner ddev with stopped project does not block" 0 $? "DDEV project is not running"
rm -f .ddev/stopped
SUBSRC="$TMP/subsrc"; make_repo "$SUBSRC"
echo '{"quality":{"runner":"ddev","include":["src/*"],"lint":["./bin/lint"]}}' >"$SUBSRC/.claude/taskflow.json"
mkdir -p "$SUBSRC/.ddev"; touch "$SUBSRC/.ddev/config.yaml"
git -C "$SUBSRC" add -A; git -C "$SUBSRC" -c user.email=t@t -c user.name=t commit -q -m sub
git -c protocol.file.allow=always submodule add -q "$SUBSRC" mod >/dev/null 2>&1
mkdir -p mod/src && echo BAD >mod/src/s.php
file_hook "$REPO/mod/src/s.php"; check "submodule is not treated as a linked worktree" 2 $? "BAD found"

echo
[ $fails -eq 0 ] && echo "All tests passed" || { echo "$fails test(s) failed"; exit 1; }
