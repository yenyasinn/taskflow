---
name: "code-reviewer"
description: "Quick start of the code-reviewer agent outside the full cycle: review the current branch against its parent (including uncommitted and new files), a commit range or specific files, and show the full report. Changes nothing in the code."
---

# Review: quick start of `code-reviewer`

Talk to the user in the user's language. The skill only runs the reviewer and shows its
report: it does not fix findings on its own and does not commit.

## Environment

`<root>` is the plugin root: `${CLAUDE_PLUGIN_ROOT}`. If the previous sentence shows a literal
`${CLAUDE_PLUGIN_ROOT}`, `<root>` is the directory two levels above this file
(`<root>/skills/code-reviewer/SKILL.md`); in Kimi that is `${KIMI_SKILL_DIR}/../..`.

"Start the role agent", "lighter model" and "continue the same agent" mean the same as in the
"Environment" table of `<root>/skills/develop/SKILL.md`: read that table (only it) before
the first start.

## Step 1: Arguments

The arguments are `$ARGUMENTS` (in Codex and Kimi — the text after the skill name). Any of
these, in any order:

- `light` — run on the **lighter model**;
- an issue number or URL — the task the change implements (load it as in step 1 of the
  develop skill, without changing its status);
- a path to a plan file (`*.md` in `<plansDir>`) — pass it to the reviewer;
- a commit range (`A..B`) or a single ref (review `<ref>..HEAD` plus uncommitted changes);
- file or directory paths — review only these;
- the rest is free text: what to focus on, the essence of the task.

## Step 2: Scope

1. Find the repository and read the settings as in step 0 of `<root>/skills/develop/SKILL.md`
   (items 0–2): `<stack>`, `<plansDir>`, the parent branch.
2. If no range and no paths were given:
   - parent `<parent>`: `git config branch.$(git branch --show-current).parentBranch`,
     otherwise `git.parentBranch` or the default from step 0;
   - if the current branch is not `<parent>`: `<base>` = `git merge-base origin/<parent> HEAD`
     (or `<parent>` if it is not in `origin`); the range is `git diff <base>` (committed and
     uncommitted changes);
   - if you are on `<parent>`: the range is `git diff HEAD` (uncommitted changes only).
3. New files: `git ls-files --others --exclude-standard` (within the given paths, if any).
   They are not in the diff. Pass them as a separate list, noting that some may be the
   developer's unrelated local files.
4. If the range is empty and there are no new files, tell the user there is nothing to
   review and stop.
5. If no task was given, take its essence from the branch name and the commit messages of the
   range (`git log --format=%s <base>..HEAD`); if there is nothing meaningful, say "task
   unknown, review the change on its own merits".

## Step 3: Start the agent

Start the role agent `code-reviewer` (on the lighter model if `light`). Pass: the task (number
and essence, or "unknown"), the plan path (if any), `<stack>`, the range command, the list of
new files, the paths (if the review is limited to them), the focus from the free text. Do not
ask for the compact format: the user reads the report. Remember how to address the agent.

## Step 4: Result

Show the reviewer's report as is. Then, in one line, offer to fix the 🔴/🟡 findings. If the
user agrees, fix them and **continue the same agent** for the re-check: list what was fixed
for each finding and ask it to re-check the whole change, not just the edits.
