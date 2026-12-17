#!/usr/bin/env bash
# Manual code quality check, called by the develop skill before review and commit:
#   quality-check.sh <file>...
# Runs .quality.lint, .quality.analyze and .quality.checks of each file's repository on the given
# files (absolute or relative to the current directory). Files outside a git
# repository, in repositories without "quality", or not covered by include/
# exclude/extensions are skipped.
# Exit codes: 0 - passed or nothing to check; 1 - violations; 3 - a tool could
# not run or the configuration is invalid (nothing failed); 4 - only
# whole-project checks (files: false) failed, possibly outside the given files;
# 2 - usage error.
TASKFLOW_STRICT=1
source "$(dirname "$0")/lib.sh"

[ "$#" -gt 0 ] || { echo "usage: $(basename "$0") <file>..." >&2; exit 2; }

files=()
for f in "$@"; do
  a=$(abs_path "$f") && [ -f "$a" ] && files+=("$a")
done
[ "${#files[@]}" -gt 0 ] || { echo "taskflow: nothing to check."; exit 0; }

report=$(check_files "${files[@]}"); rc=$?
[ -z "$report" ] || echo "$report"
case "$rc" in
  0) echo "taskflow: quality check passed." ;;
  3) echo "taskflow: some tools are unavailable; the files were not fully checked." ;;
  4) echo "taskflow: only whole-project checks failed; the violations may be outside the given files." ;;
  *) echo "taskflow: quality check failed." ;;
esac
exit "$rc"
