---
name: "develop"
description: "Full development cycle for a task in any project: load the task from GitLab/GitHub, create a branch from the parent branch, write a plan with self-checks and review, implement, test, check code quality, run an agent review, commit, push and open a Merge Request. Project specifics come from .claude/taskflow.json and the project rule files it lists (or .claude/taskflow.md)."
---

# Task development

Execute the task strictly by the steps below. Do NOT skip steps and do NOT change their order.
Talk to the user in the user's language.

## Environment: Claude Code, Codex or Kimi

The skill works in Claude Code, Codex and Kimi Code. The differences are collected here; below,
the terms from the first column are used. Codex and Kimi support is experimental.

`<root>` is the plugin root: `${CLAUDE_PLUGIN_ROOT}`. If the previous sentence shows a literal
`${CLAUDE_PLUGIN_ROOT}` (the runtime does not substitute it), `<root>` is the directory two levels
above this file (`<root>/skills/develop/SKILL.md`); in Kimi that is `${KIMI_SKILL_DIR}/../..`.

| Term | Claude Code | Codex | Kimi Code |
|---|---|---|---|
| **start the role agent `<role>`** | Agent tool, `subagent_type: "taskflow:<role>"`; if the name is not accepted, look up the exact one in the agent list | `spawn_agent` with `fork_turns: "none"` and a `task_name` like `<role>_<n>` (underscores instead of hyphens); begin the message with "Your role is described in `<root>/agents/<role>.md`: read the whole file and follow it, skip the frontmatter. Plugin root: `<root>`."; then wait for its final answer with `wait_agent` | the `Agent` tool, `subagent_type` is the agent `<role>` from the list of available ones (may be named `taskflow:<role>`); in the assignment state "Plugin root: `<root>`." |
| **lighter model** | `model: "sonnet"` | not available: do not override the model or the reasoning effort | not available: the agent's model is not overridden |
| **continue the same agent** | `SendMessage` by the agent id from the Agent tool response | `followup_task` with `target` = its `task_name`, then `wait_agent` | `Agent` with `resume` = the agent id from the previous response |
| **ask multiple-choice questions** | `AskUserQuestion`: up to 4 questions with 2-4 options each | `request_user_input` (only in Plan mode, up to 3 questions with 2-3 options); otherwise as text, end the turn and wait for the answer. An empty or missing answer is not an approval | `AskUserQuestion`: up to 4 questions with 2-4 options each |

Agent roles: `plan-architect` (plan), `code-reviewer` (review), `test-writer` (tests).

Terms: `<base>` is the point where the branch diverges from the parent branch (step 2); "task files" is
the list of files you created or changed for this task. Keep this list from step 4 on:
it is needed for tests, quality checks, review and commits.

---

## Step 0: Project settings

0. **Repository.** If the current directory is not inside a git repository (for example, a
   workspace folder with several repositories), find the task's repository: by the project
   in the task URL, or by the `origin` of the subdirectories. If it is ambiguous, ask the
   user. Then work in that repository: run commands there and read its settings below.
1. Read `.claude/taskflow.json` in the repository root, if it exists. Project rules are the
   files of its `rules` key, by role (`general`, `plan-architect`, `implementation`,
   `code-reviewer`, `test-writer`, `plan-review`, `after-mr`; paths from the repository
   root); without `rules`, the
   sections of `.claude/taskflow.md`, if it exists ("General", "Plan", …, possibly with
   equivalent names in another language). Below, "project rules `<key>`" means the files of
   `rules.<key>` or, without `rules`, the matching section of `.claude/taskflow.md`. If
   `rules` has keys of taskflow 0.4–0.5 (`plan`, `review`, `tests`, `planReview`,
   `afterMr`), they are no longer read: tell the user in one line to rename them
   (`plan-architect`, `code-reviewer`, `test-writer`, `plan-review`, `after-mr`). The
   schema and defaults are in `<root>/references/config.md`; read it if some key is unclear
   or there are no settings.
2. Determine values missing from the settings yourself and do not ask the user:
   - **tracker** — from `git remote get-url origin`: github.com → `github`; otherwise `gitlab`
     if the `mcp__gitlab__*` tools are available and the MCP points to the same GitLab:
     `mcp__gitlab__get_project` (`project_id: <project>`, `jmespath: web_url`) returned the project,
     and the host of its `web_url` matches the host of `origin`; otherwise `none`;
   - **project in the tracker** — the path from the `origin` URL without `.git`;
   - **default parent branch** — `git symbolic-ref --short
     refs/remotes/origin/HEAD` without the `origin/` prefix; if there is no such ref —
     `git ls-remote --symref origin HEAD`; if that gave nothing either — `main` or
     `master`, whichever exists in `origin`;
   - **stack** — every stack the repository shows that has a plugin profile in
     `<root>/references/stacks/`: `drupal/core*` in `composer.json` → `drupal`,
     `package.json` → `js`, `pyproject.toml` → `python` and so on; none → no profile;
   - task statuses are not changed; quality checks are manual, per the documentation (step 6.2).

   If there are no settings, suggest `/taskflow:init` in one line in the final report.
3. `<stack>` is a list: `stack` in the settings is one name or a list of names. Pass it to
   agents as comma-separated names (`drupal, js`); earlier stacks take priority.
   Remember for the whole task: `<tracker>`, `<project>`, `<stack>`, `<plansDir>` (default
   `.claude/plans`), `<planApproval>` (default `always`), the branch, commit and MR formats,
   the status labels.

---

## Step 1: Get the task

If the user passed a task URL, take the project and number from the URL. If the project in the URL
does not match `<project>`, ask the user which repository to work in: a task from
another project is usually a mistake.

Load the task:
- **GitLab** — `mcp__gitlab__get_issue` (`project_id: <project>`, `issue_iid`, `jmespath:
  {iid: iid, title: title, description: description, labels: labels, milestone: milestone.title}`).
  Do not use `list_issues` with `iid`: the filter is ignored and the last 20 tasks are returned.
- **GitHub** — `gh issue view <number> -R <project> --json number,title,body,labels,milestone`.
- **`none`** — there is no tracker: the number, if the user gave one, is used only in
  branch and commit names; take the task description from the request.

If the task is described in text, use that description directly.

From the task determine the **issue number** (if any) and the **essence of the task**.

---

## Step 2: Branch

The branch is created before the plan, so that the plan is built against the code the implementation will start from.

1. Run `git status`. The working tree often holds permanent uncommitted files
   of the developer — that is normal, do not warn about them and do not touch them. Remember this
   list so as not to include such files in commits. Stop and ask the user
   only if the changes include **tracked** files that may overlap with the
   task or prevent switching branches.
2. Determine the **parent branch** `<parent>` — the branch the task will be merged into.
   - If you are already on this task's branch — take `git config
     branch.$(git branch --show-current).parentBranch`, otherwise the target branch of the open MR,
     otherwise the default value (below).
   - Otherwise: the branch the user specified; the shared feature branch, if the task is part of one
     (for example, the task's milestone matches the name of an existing branch); the branch you
     are on at the user's request; by default — `git.parentBranch` from the settings or
     the value from step 0.
3. Update the parent: `git fetch origin <parent>`.
4. If you are already on this task's branch, do not create a new one. Otherwise create the task branch from
   the fresh parent, without setting the parent as its upstream:
   ```
   git checkout --no-track -b <branch> origin/<parent>
   git config branch.<branch>.parentBranch <parent>
   ```
   If the `<parent>` branch is not in `origin`, create the task branch from the local `<parent>`; if that does not exist either —
   stop and ask the user.

   The branch name follows `git.branchFormat` (default `{issue}-{slug}`, for example
   `846-add-user-export`). Without an issue number, remove `{issue}` from the template together with the adjacent
   separator (`-`, `/`, `_`).
5. Compute `<base>`: `git merge-base origin/<parent> HEAD` (or `git merge-base <parent>
   HEAD` if the branch is not in `origin`). If the command did not return a commit, **stop** and
   tell the user: without `<base>` tests and review would get an incomplete diff.

---

## Step 3: Planning and approval

### 3.1. Write the plan

Planning proceeds in several stages, each of which is checked.

**Stage 1. Drafting.** For any task, regardless of size, start the role agent
`plan-architect`. Begin the prompt with the line `Mode: draft`. Pass: the task
description (issue text or the essence from step 1), the issue number, `<plansDir>`, `<stack>`. The agent
will run exactly three rounds of self-checking and write a "Round log" section at the end of the
plan file. Also pass the branch name from step 2: the agent writes it into the plan header as is.
Wait for completion.

**Stage 2. Check of formal features.** Read the plan file yourself and make sure it contains:
- a `Final` or `Draft` status;
- a "requirement → step" table covering the task items;
- a "Round log" section with three self-check round entries.

The plan may be written in another language; a heading or table with the same meaning in
that language counts.

If there is no log with three rounds, run drafting again: rounds cannot be added
after the fact. If something else is missing (the status, the table, task items), call the agent with
`Mode: fix-up` and the list of what is missing — this mode does not add review entries.
Then check again.

**Stage 3. Independent review — only for non-trivial tasks.** Review is expensive,
so do not run it for simple tasks: three self-check rounds are enough there.
Review is needed if at least one of these holds:
- the DB schema or a data migration is affected;
- the task is about payments, money, orders, access rights or security;
- shared code that many places depend on changes (base classes, shared services),
  cache or routing;
- a criterion from project rules `plan-review` holds (in `.claude/taskflow.md` — the "Plan
  review is needed if" section or its equivalent in another language);
- the plan is longer than ~15 KB or it still has blocking open questions.

If none holds, skip the stage and state in the summary "Independent plan review was skipped:
the task is simple".

If review is needed:
1. Start the role agent `plan-architect` on the **lighter model** (checking facts and completeness
   of a finished plan does not need an expensive model), beginning the prompt with the line `Mode: review`.
   Pass the task description and the path to the plan, nothing else (do not pass the plan
   author's opinion). Remember how to address this agent (id or `task_name`). The reviewer returns
   🔴/🟡/🔵 and a `Summary` line.
2. If there are 🔴 or 🟡 — start the role agent `plan-architect` with `Mode: revise`, passing
   the plan path, the review round number and the findings. The agent will verify the findings, fix
   the valid ones and append a "Review, round N" entry to the log.
3. Do not start a repeat review from scratch: **continue the same agent** (the reviewer), telling it the plan has been revised and asking it to re-check
   the whole plan, not just the edits. This way it does not re-read the code, and the context is already cached.
4. No more than **two** review rounds. If 🔴/🟡 remain after the second, put them into
   questions to the user in step 3.2. Fixing 🔵 is optional.

When the review is finished (or skipped), familiarize yourself with the plan. In the summary for the user
state: whether a review was run, the number of rounds, what was found and fixed, what remains.

### 3.2. Get the plan approved and ask all questions at once

Whether to ask the user depends on `<planApproval>`:

| Value | When to ask |
|---|---|
| `always` (default) | always |
| `on-questions` | only if the plan has open questions or 🔴/🟡 remained after review |
| `never` | only if 🔴 remained after review or an open question has no solution option that the agent recommends |

If the user in the request themselves asked to approve the plan (or, conversely, not to
ask), their request outranks the setting.

**When you ask.** Show a short plan summary and the file path and **in one go
ask multiple-choice questions**: whether the user agrees with the plan or what to change, and
the agent's open questions with solution options. If there are more questions than the
tool accepts, ask the most important ones, and for the rest propose in the same message as text
the decisions you will accept if the user does not object.

**When you do not ask.** 🟡 findings left after the review (step 3.1) go into the plan as
open questions with the option you choose, so they appear in the decisions below.
Show a short plan summary and the file path as plain text and
continue. For each open question choose the option the agent recommends and
record the choice in the plan in a "Decisions made without approval" section (question → chosen option →
why). List these decisions in the final report and in the MR description.

In the plan summary show the tests decision in one line ("Tests: yes/no, why", rules —
step 5), so that the user can object. Do not ask separately about tests and task status.

If you ask, do not proceed to step 4 until the plan is approved. After approval
(or immediately, if you do not ask), move the task to the "in progress" status (see "Changing the task
status").

---

## Step 4: Implementation

Implement the task according to the approved plan. Follow the project rules: `CLAUDE.md`,
the documents it references, project rules `general` and `implementation` (without
`rules`, the whole `.claude/taskflow.md`), and the "General" and "Implementation" sections of
the stack profiles: the files of `stackProfiles`, which take priority, then
`<root>/references/stacks/<name>.md` for each stack in `<stack>`, if it exists. If behavior described in the project documentation changes, update the
documentation.

Keep adding to the task files list. Do not commit along the way: commits are made in step 8,
after the checks. This way the history will not contain a series of small commits with review fixes.

---

## Step 5: Tests

Do not ask the user about tests: decide by the rules and state the decision in the plan summary and in
the final report.

**Always write tests** when logic changes (services, controllers, queries, commands,
event handlers, formatters), and always for a bug fix. Do not write them only if
the change contains no logic: an edit to a template, styles, translations, configuration,
documentation, a rename. If in doubt, write them.

- Tests are written by the role agent `test-writer`. Pass the issue number, the plan path, `<stack>`,
  the change range — `git diff <base>` — and **separately the list of new task files**:
  untracked files do not appear in the diff, and those are exactly what must be tested. The agent does not see
  this conversation: add to the prompt the decisions and specifics that came up during the task and
  affect the tests (what counts as correct behavior, where the tests live, what to mock), and
  ask it to list any discrepancies between the code and the intended behavior.
- **Make small test edits yourself, without the agent**: if only expected values
  in existing tests change or the edit fits in a few lines of an existing test.
  On every call the agent re-reads the documentation and code from scratch — that is excessive for such edits.
  New test classes and methods are still written by the agent.

Add the test files the agent wrote to the task files list. If by the rules
above tests are not needed, go to step 6.

---

## Step 6: Running tests and code quality checks

### 6.1. Tests

The command is `tests.command` from the settings, otherwise from the `docs.tests` document or `CLAUDE.md`.
1. The task's new and changed tests — by file paths.
2. Existing tests of the affected modules or packages (the `tests` directory next to the changed
   code). Run slow types (functional, with a real site) only if the task
   affects them and the environment for them is set up.
3. Fix failing tests. If a test unrelated to the task fails and is also red on
   `<parent>`, do not fix it as part of the task, but report it in the final report.
4. If the tests could not be run (no environment, launch error), do not invent
   a result: say so in the final report.

### 6.2. Code quality

**If the settings have `quality`**, run the check on the task files:

```
bash "<root>/hooks/quality-check.sh" <task files>
```

The script runs `quality.lint`, `quality.analyze` and `quality.checks` on the files that the
configuration covers. Exit code: `0` — the check passed or there is nothing to check, `1` — there are
violations (fix them and run again), `3` — the check could not run: a tool failed to start (for
example, DDEV is stopped or `vendor` is not installed), `.claude/taskflow.json` is invalid, or `jq`
is missing. Report this in the final report and do not present the check as passed. `4` —
only whole-project checks (`checks` with `files: false`) failed: their report may point to
files outside the task. Fix what is in the task files; report the rest in the final
report and do not fix unrelated code.

Violations in lines you did not touch (old code) are not part of the task: do not rewrite
unrelated code to fix them; mention them in the final report instead. If the fixer
reformatted unrelated parts of a file, keep that out of the commit unless the project wants it.

The plugin hooks additionally check every file after an edit (`quality.fix`,
`quality.lint` and the `quality.checks` entries with `onEdit`; on success "taskflow: lint
passed for …" or "taskflow: <check name> passed for …" appears in the context) and all
files changed during the turn at the end of the response. This is a safety net, not a replacement: the hook at the end of the response
fires after the turn is already over, so before review and before committing
rely on the script above.

**If there is no `quality`**, run the linters manually using the commands from `docs.quality` or
`CLAUDE.md` on the task files list. If the project has no linters, say so in the report.

---

## Step 7: Code review

Start the role agent `code-reviewer`. Pass: the task number and essence, the plan path,
`<stack>`, the change range — `git diff <base>` (includes uncommitted changes), the **list of
new task files** (they are not in the diff) and the note "format: compact" (you read the report, not
the user). Do not list the changed files by hand, the agent will take them from the diff.
Remember how to address this agent (id or `task_name`).

In the compact report the reviewer marks severity with letters: `C` = 🔴 critical, `W` = 🟡
warning, `M` = 🔵 minor, `S` = 💡 suggestion.

**Small changes.** If the diff is small (up to ~100 changed lines, no more than three files)
and does not touch the DB schema, payments, access rights and security, cache, shared code that
many places depend on, run the review on the **lighter model** and limit it to one round. A second
round is needed only if there were `C`.

If the agent found `C` or `W` — fix them, then rerun the tests of the affected modules
(step 6.1) and the quality check (step 6.2).

**Review loop.** After the fixes, check the code again until no `C` and `W` remain. Rules:
- do **not start the re-check from scratch**: **continue the same agent** (the reviewer). It has already read the code and its context is cached, so a round costs
  noticeably less than a cold start;
- in the message list what was fixed for each previous finding and ask it to
  re-check the **whole** set of task changes, not just the edits: re-read in full the files changed
  since the last round, check the rest against what it already knows, and
  check the impact of the edits on the rest of the code;
- the model of the repeat round is the same as in the first run;
- the loop ends when a round finds no `C` or `W`;
- after every round of fixes, rerun the tests (6.1) and the quality check (6.2);
- protection against an endless loop: no more than **three** runs (the first and two repeats).
  If `C`/`W` remain, list them to the user and ask how to proceed;
- fix `M` and `S` findings at your discretion: on their own they do not require
  a new round, but if code was changed because of them, it will be included in the next round's check.

In the final report briefly retell the review result: how many runs were needed, how many
findings of each severity there were in each, what was fixed, what remains and why.

---

## Step 8: Commit, push and Merge Request

1. If the code changed after the last quality check, run step 6.2 again.
2. Commit the changes in logical portions. Stage only task files, by
   name (`git add path/to/file`), never `git add .` or `git add -A`. Do not commit:
   the developer's files from step 2, plans from `<plansDir>`, agent memory
   (`.claude/agent-memory*`) — unless the user explicitly asked.
   The message follows `git.commitFormat` (default `#{issue}: {summary}`: a description
   in English with no trailing period). Without an issue number, remove `{issue}` from the template together with the
   adjacent separator characters (`#`, `: `, `-`).
3. If the task comes from a tracker (there is an issue number and the tracker is not `none`), **ask nothing** and
   push and create the MR right away. Otherwise ask the user: "Push the branch and create a
   merge request?"; if they decline, report that the branch is ready locally.

Push and MR:
1. `git push -u origin <branch>`.
2. Create the MR (PR):
   - **GitLab** — `mcp__gitlab__create_merge_request` (`project_id: <project>`,
     `source_branch: <branch>`, `target_branch: <parent>`, `title` per `git.mrTitleFormat`,
     `description` per `git.mrDescription`);
   - **GitHub** — `gh pr create -R <project> --base <parent> --head <branch> --title ... --body ...`;
   - **`none`** — do not create an MR, report the name of the pushed branch.

   Templates without an issue number follow the same rule as for the commit. If in step 3.2
   decisions were made without approval, add them to the MR description as a separate section.
   Do not add a line like `Closes #<number>` to the description: the task is closed by the project
   process, not automatically on merge.
3. If the task comes from a tracker, move it to the "in review" status (see "Changing the task status").
4. Carry out the reminders from project rules `after-mr` (in `.claude/taskflow.md` — the
   "After MR" section or its equivalent in another language), if there are any.
5. Return the MR link to the user.

---

## Changing the task status

The status changes only if there is an issue number, the tracker is not `none` and `tracker.statusLabels`
is set in the settings. Otherwise skip this section. If the settings have `docs.workflow`,
consult it: the project process may forbid some transitions. Labels are set
automatically, without asking the user: `statusLabels.progress` — after the plan
is approved (step 3.2), `statusLabels.review` — after the MR is created.

On GitLab `mcp__gitlab__update_issue` with the `labels` parameter **replaces the whole label set**, so:
1. Take the task's current labels (obtained in step 1; re-request `get_issue` before the change
   if a lot of time has passed since).
2. In the set, replace the label starting with `statusLabels.prefix` with the needed one; leave the other
   labels unchanged. If there is no status label, just add the needed one.
3. Call `update_issue` (`project_id: <project>`, `issue_iid`, `labels` — the full new
   set). The response does not contain labels by default, so verify the result via
   `get_issue` (`jmespath: {iid: iid, labels: labels}`).

On GitHub — `gh issue edit <number> -R <project> --remove-label "<old>" --add-label "<new>"`
(`--remove-label` only if the task has the old label).

Use label names exactly as in the settings. If the task is currently in
`statusLabels.blocked`, do not change the status yourself, ask the user. If the status is already
the needed one, do nothing.

---

## Important rules

- Always work on a separate branch — never commit directly to `<parent>` or to the
  default branch.
- Do not skip running tests (step 6.1), the quality check (6.2) and code review (step 7).
- Project rules (`CLAUDE.md`, the `rules` files or `.claude/taskflow.md`, `stackProfiles`) take priority over the general rules of this
  skill if they conflict.
