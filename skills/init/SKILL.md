---
name: "init"
description: "Set up a project for taskflow: study the repository and create .claude/taskflow.json (tracker, branches, test and linter commands, where the rules are) and the project rule files by role in .claude/taskflow/ (rules for planning, implementation, review and tests)."
---

# Setting up a project for taskflow

Talk to the user in the user's language.

`<root>` is the plugin root: `${CLAUDE_PLUGIN_ROOT}`. If a literal
`${CLAUDE_PLUGIN_ROOT}` is visible here (Codex and Kimi do not substitute the variable), `<root>` is the directory two levels
above this file (`<root>/skills/init/SKILL.md`).

The goal is to create `.claude/taskflow.json` in the repository root and, if there is something to say,
project rule files by role in `.claude/taskflow/` (`general.md`, `plan-architect.md`,
`implementation.md`, `code-reviewer.md`, `test-writer.md`, `plan-review.md`, `after-mr.md`),
named like their keys and listed in the
`rules` key. Create only the files that have rules. The schema and meaning of the keys are in
`<root>/references/config.md` (sections "Keys" and "Project rules"); read it first. An example of filled-in files for a Drupal project is
`<root>/examples/drupal/`.

If the files already exist, do not overwrite them: show what you propose to change and edit
surgically after the user agrees. If the project has the single-file `.claude/taskflow.md`
and no `rules`, offer to split it into role files (its sections map to the `rules` keys as in
`config.md`) and delete it after the split. If `rules` has keys of taskflow 0.4–0.5 (`plan`,
`review`, `tests`, `planReview`, `afterMr`), offer to rename them and their files
(`plan-architect`, `code-reviewer`, `test-writer`, `plan-review`, `after-mr`): the old keys
are no longer read. While studying the project, change nothing in it.

## Step 1: Study the project

Gather facts, inventing nothing:
- `git remote get-url origin` → `tracker.type` and `tracker.project`;
- the default branch: `git symbolic-ref --short refs/remotes/origin/HEAD` or
  `git ls-remote --symref origin HEAD`. In `git.parentBranch` write the name **without** the
  `origin/` prefix (`master`, not `origin/master`);
- the last 30 commits (`git log --format=%s -30`) and branches
  (`git branch -r --sort=-committerdate | head -30`) → commit and branch formats;
- the stacks: `composer.json`, `package.json`, `pyproject.toml`, `go.mod` and the like;
  `drupal/core*` → `drupal`. A project often has several (`drupal` and `js`): write all of
  them that have a profile in `<root>/references/stacks/`, the main one first —
  `"stack": "drupal"` for one, `"stack": ["drupal", "js"]` for several. If the project already keeps its own stack rules in a file
  sectioned like a profile (`General`, `Plan`, `Implementation`, `Review`, `Tests`), list it
  in `stackProfiles`;
- `CLAUDE.md`, `AGENTS.md`, `README.md`, `docs/` → documents about tests, code quality,
  the task process (`docs.*`);
- linter and test configs (`phpcs.xml*`, `phpstan.neon*`, `phpunit.xml*`, `.eslintrc*`,
  `eslint.config.*`, `pyproject.toml`, `Makefile`, `Taskfile*`, `.gitlab-ci.yml`) →
  the `quality.*` and `tests.command` commands; CI shows which checks are mandatory. CI
  checks that are not PHP/JS linters — a spell checker, a translation or schema
  validator — go to `quality.checks` with their own file filters (`files: false` for a
  whole-project check), so the agent sees their failures before the MR;
- where the project's own code lives and where third-party code does (`vendor`, `node_modules`, core, contrib) →
  `quality.include` and `quality.exclude`. Remember that `*` in patterns also matches `/`;
- `.ddev/` → `quality.runner: "auto"` and `ddev exec` in `tests.command`;
- status labels in the tracker. GitLab: `mcp__gitlab__list_labels` (`project_id`,
  `include_ancestor_groups: true`, `search: "Status"`, `per_page: 100`) — status labels
  are often defined at the group level. GitHub: `gh label list -R <project> --search Status`;
- existing project agents and skills in `.claude/agents/` and `.claude/skills/`: their
  project rules are candidates for the rule files;
- the project's own linter hooks in `.claude/settings.json` (see step 3).

## Step 2: Propose settings

Draft both files:
- in the JSON include only keys that differ from the defaults or were determined from
  facts; do not include `quality` if you found neither real linter commands nor checks for
  `quality.checks`;
- in the rule files write only rules that are not in `CLAUDE.md` and the project
  documentation, each in the file of the role that must follow it (table in `config.md`).
  If there are no rules, create no files and leave `rules` out.

Check that the commands run, **without changing the project or touching data**:
- `quality.lint` and `quality.analyze` — on one existing file from `include` (they
  only read);
- `quality.fix` — on a copy of a file in a temporary directory (`mktemp -d`), not on a project
  file: auto-fix rewrites the file. If the tool does not accept files outside the
  project, limit yourself to a version check (`--version`);
- `quality.checks` — a check with files on one existing file from its `include`; a
  whole-project check (`files: false`) only if the command only reads (a validator, a
  spell checker), otherwise limit yourself to a version check;
- `tests.command` — only on a single unit (Unit) test or with a test list without
  running (for example, `--list-tests` in PHPUnit). Do not run tests that work with
  a database or a live site (Kernel/Functional/ExistingSite and the like): they may
  create and delete data.

Do not include a broken command, mention it in the report instead. Run commands through `ddev exec` if the
project uses DDEV.

Show the user both drafts and **in one go ask multiple-choice questions**
(in Claude Code — `AskUserQuestion`, up to four questions; in Kimi — `AskUserQuestion`; in
Codex — `request_user_input` if available, otherwise as text, waiting for the answer): ask whether everything is correct, putting into a question whatever could not be determined unambiguously
(for example, which status labels to use or whether the plan needs to be approved —
`planApproval`).

## Step 3: Write the files

After the user agrees, write the files. Validate the JSON: `jq . .claude/taskflow.json`.

If the project already has its own linter hooks in `.claude/settings.json`, warn that when
`quality` is set the plugin hooks will duplicate them — keep only one.

Suggest adding to `.gitignore` the plans directory (`plansDir`, default `.claude/plans`)
and the agent memory (`.claude/agent-memory-local/`), if they are not there, and ask whether to commit
`.claude/taskflow.json`, the rule files and the project stack profiles to the repository
(usually yes: the settings are shared by the team).
