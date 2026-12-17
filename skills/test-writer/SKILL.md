---
name: "test-writer"
description: "Quick start of the test-writer agent outside the full cycle: write and run unit and integration tests for the changes of the current branch, a commit range or specific files, following the project's conventions."
---

# Test: quick start of `test-writer`

Talk to the user in the user's language. The skill runs the test agent and relays its
report: the agent writes test files and runs them, but does not change the code under test
and does not commit.

## Environment

`<root>` is the plugin root: `${CLAUDE_PLUGIN_ROOT}`. If the previous sentence shows a literal
`${CLAUDE_PLUGIN_ROOT}`, `<root>` is the directory two levels above this file
(`<root>/skills/test-writer/SKILL.md`); in Kimi that is `${KIMI_SKILL_DIR}/../..`.

"Start the role agent" means the same as in the "Environment" table of
`<root>/skills/develop/SKILL.md`: read that table (only it) before the first start.

## Step 1: Arguments

The arguments are `$ARGUMENTS` (in Codex and Kimi — the text after the skill name). Any of
these, in any order:

- an issue number or URL — the task whose behavior the tests verify (load it as in step 1 of
  the develop skill, without changing its status);
- a path to a plan file (`*.md` in `<plansDir>`);
- a commit range (`A..B`) or a single ref (test `<ref>..HEAD` plus uncommitted changes);
- file, class or directory paths — test only these;
- the rest is free text: what counts as correct behavior, what to mock, which test type.

## Step 2: Scope

1. Find the repository and read the settings as in step 0 of `<root>/skills/develop/SKILL.md`
   (items 0–2): `<stack>`, `<plansDir>`, the parent branch, `tests.command`.
2. If no paths were given, determine the range exactly as in step 2 of
   `<root>/skills/code-reviewer/SKILL.md` (branch against its parent, or uncommitted changes on the
   parent branch) and collect new files with `git ls-files --others --exclude-standard`.
3. If there is nothing to test (no paths, an empty range and no new files), say so and stop.
   If the change contains no logic (templates, styles, translations, configuration,
   documentation only), say that tests are not needed and stop unless the user insists.

## Step 3: Start the agent

Start the role agent `test-writer`. Pass: the task (number and essence, if known), the plan
path (if any), `<stack>`, the range command or the paths, the list of new files (note that
some may be unrelated local files), and the free-text instructions from the user. Ask it to
list any discrepancies between the code and the intended behavior.

## Step 4: Result

Relay to the user: the test files written, the test type and why, what they cover, the run
command and its result (or why they could not be run), and the discrepancies found in the
code — as a separate list. Do not fix the code under test on your own: offer it.
