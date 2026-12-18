# taskflow — a Claude Code, Codex and Kimi Code plugin for the full task development cycle

[Русская версия](README.ru.md)

Skills and three subagents that take a task from the issue tracker to a merge request in
any repository:

issue from GitLab/GitHub → branch from the parent branch → plan with three self-review
rounds (and an independent review for non-trivial tasks) → plan approval (configurable) →
implementation → tests → linters → agent code review, repeated until it is clean →
commits → push and merge request → issue status labels.

The instructions are written in English; the skill talks to the user in the user's language,
and project rules may be written in any language.

## Workflow

![develop skill workflow](docs/develop-workflow.svg)

On the left are the steps of the `develop` skill, performed by the main agent; on the right,
in blue, are the subagents. The arrows show what the main agent passes to a subagent and what
it gets back.

## Contents

| Component | Claude Code | Codex | Kimi Code | Purpose |
|---|---|---|---|---|
| `skills/develop` | `/taskflow:develop` | `$taskflow:develop` | `/skill:taskflow:develop` | the full task cycle |
| `skills/init` | `/taskflow:init` | `$taskflow:init` | `/skill:taskflow:init` | creates the project settings |
| `skills/plan` | `/taskflow:plan` | `$taskflow:plan` | `/skill:taskflow:plan` | quick start of `plan-architect`: draft, review, revise, fix-up |
| `skills/review-code` | `/taskflow:review-code` | `$taskflow:review-code` | `/skill:taskflow:review-code` | quick start of `code-reviewer` on the current changes |
| `skills/write-tests` | `/taskflow:write-tests` | `$taskflow:write-tests` | `/skill:taskflow:write-tests` | quick start of `test-writer` on the current changes |
| `agents/plan-architect.md` | `taskflow:plan-architect` | role file for a subagent | plugin agent | plan: draft, review, revision, fix-up |
| `agents/code-reviewer.md` | `taskflow:code-reviewer` | role file for a subagent | plugin agent | diff review, full or compact report |
| `agents/test-writer.md` | `taskflow:test-writer` | role file for a subagent | plugin agent | unit and integration tests |
| `hooks/` | — | — | — | linters after each edit, before each reply, and on demand |
| `references/config.md` | — | — | — | project settings schema |
| `references/stacks/drupal.md` | — | — | — | Drupal rules for planning, implementation, review and tests |
| `examples/drupal/` | — | — | — | example settings for a Drupal project |

## How the plugin learns about a project

The plugin itself knows nothing about any project. Everything project-specific comes from
files in the repository (see [references/config.md](references/config.md)):

- `.claude/taskflow.json` — tracker and status labels, parent branch, branch/commit/MR
  formats, plan approval mode, test and linter commands, and where the rules are;
- project rule files by role, listed in `rules` (for example `.claude/taskflow/*.md`):
  what the plan must consider, how to write the code, extra review checks, test
  conventions, reminders after the MR; see "Extending the rules" below.

The agents also read the project's `CLAUDE.md` and the stack profiles: the project's own
(`stackProfiles`) and the plugin's from `references/stacks/`.

Without these files the skill falls back to auto-detection (tracker and project from
`origin`, parent branch from `origin/HEAD`, stacks from `composer.json`, `package.json` and
the like), does not change
issue statuses, and the lint checks are off. Run `/taskflow:init` in a project to create
the files.

## Extending the rules

### Layers and priority

Rules come in four layers; on a conflict the higher one wins:

1. the project's `CLAUDE.md` and the documents it imports;
2. project rules — the files of `rules` in `.claude/taskflow.json`;
3. project stack profiles — the files of `stackProfiles`;
4. the plugin stack profiles `references/stacks/<stack>.md`, chosen by `stack`; with several
   stacks the earlier one wins.

### Keys of `.claude/taskflow.json`

| Key | What it is | Example |
|---|---|---|
| `rules` | project rules by role: "role → list of files"; each file belongs to its role as a whole | `"code-reviewer": [".claude/taskflow/code-reviewer.md"]` |
| `stackProfiles` | the project's own stack profiles: one file with the sections General, Plan, Implementation, Review, Tests | `[".claude/stacks/drupal.md"]` |
| `stack` | the profiles in the plugin: one name or a list for several stacks; cannot point to a project file | `"drupal"` or `["drupal", "js"]` → `references/stacks/drupal.md`, `references/stacks/js.md` |
| `docs` | a map "topic → document": `tests`, `quality`, `workflow` and custom topics | `"tests": "docs/phpunit-test.md"` |

Paths are relative to the repository root, a missing file is skipped.

### Who reads what

| Reader | `rules` | Stack profiles (sections) | `docs` |
|---|---|---|---|
| `develop`, implementation (step 4) | `general`, `implementation` | General, Implementation | `tests`, `quality`, `workflow` |
| `develop`, plan step | `plan-review` | — | — |
| `develop`, after the MR | `after-mr` | — | — |
| `plan-architect` | `general`, `plan-architect` | General, Plan | every topic, custom ones too |
| `code-reviewer` | `general`, `code-reviewer` | General, Review | `tests` (when the diff has tests) |
| `test-writer` | `general`, `test-writer` | General, Tests | `tests` (read in full) |

A rule nobody reads is silently ignored, so choose the key by who must follow the rule.
`docs` is no way to give a rule to the reviewer or the test writer: a custom topic is seen by
`plan-architect` only.

### Where to put a rule

| The rule | Put it |
|---|---|
| for this project, every role | `rules.general` |
| how to write the code | `rules.implementation`; to have the reviewer check it, also a line in `rules.code-reviewer` or the rule in `general` |
| what the plan must consider | `rules.plan-architect` |
| a project checklist item for review | `rules.code-reviewer` |
| project test specifics | `rules.test-writer`; how to write and run tests in general — `docs.tests` |
| when the plan needs an independent review | `rules.plan-review` |
| a reminder after the merge request | `rules.after-mr` |
| stack rules specific to this project | a section of a file in `stackProfiles` |
| for every project on the stack | a section of `references/stacks/<stack>.md` in the plugin |

Example:

```json
{
  "stack": ["drupal", "js"],
  "stackProfiles": [".claude/stacks/drupal.md", ".claude/stacks/js.md"],
  "rules": {
    "general": [".claude/taskflow/general.md"],
    "plan-architect": [".claude/taskflow/plan-architect.md"],
    "implementation": [".claude/taskflow/implementation.md"],
    "code-reviewer": [".claude/taskflow/code-reviewer.md"],
    "test-writer": [".claude/taskflow/test-writer.md"],
    "plan-review": [".claude/taskflow/plan-review.md"],
    "after-mr": [".claude/taskflow/after-mr.md"]
  }
}
```

### `.claude/taskflow.md` (single file)

Without `rules` the plugin reads the older single file `.claude/taskflow.md`, sectioned
"General", "Plan", "Plan review is needed if", "Review", "Tests", "After MR" (names may be
in another language). When `rules` is set, the file is not read. `/taskflow:init` offers
to split it into role files.

### Several stacks

A project often has more than one stack, for example Drupal for the back end and JS for
the front end. List them all, the main one first: `"stack": ["drupal", "js"]`. Every reader
takes its sections from each profile, and a name without a profile in the plugin is
skipped. Auto-detection (when `stack` is not set) also collects every stack it recognizes.
The project's own rules for each stack go to `stackProfiles`, one file per stack.

### A new stack

A new stack for the plugin is a new file `references/stacks/<stack>.md` with the sections
General, Plan, Implementation, Review and Tests, and its name in `stack` in the project
(or auto-detection in `skills/init` and the `develop` skill, if the stack can be
recognized by a file in the repository).

## Installation

```bash
claude plugin marketplace add <path to this repository>
claude plugin install taskflow@yenyasinn --scope user
```

The marketplace is a local directory, so edits to this repository take effect without
reinstalling: in a new session or after `/reload-plugins`.

GitLab requires the `gitlab` MCP server; GitHub requires the `gh` CLI.

## Usage

```
/taskflow:init                  # once per project
/taskflow:develop 1234          # issue number
/taskflow:develop https://gitlab.example.com/group/project/-/issues/1234
/taskflow:develop <task description in plain text>
```

Each agent can also be started on its own, without the full cycle:

```
/taskflow:plan 1234                       # draft a plan (issue, URL or text)
/taskflow:plan review .claude/plans/x.md  # independent review of a plan
/taskflow:plan revise .claude/plans/x.md  # apply the review findings
/taskflow:review-code                     # branch vs parent + uncommitted + new files
/taskflow:review-code light src/Foo.php   # lighter model, only these paths
/taskflow:review-code main..HEAD 1234     # a commit range, against an issue
/taskflow:write-tests                     # tests for the current changes
/taskflow:write-tests src/Service/Export.php mock the HTTP client
```

## Codex (experimental)

The same repository also works as a Codex plugin: Codex reads the Claude-compatible
marketplace in `.claude-plugin/`.

```bash
codex plugin marketplace add <path to this repository>   # or: yenyasinn/taskflow
codex plugin add taskflow@yenyasinn
```

Then call the skill with `$taskflow:develop 1234` (or `$taskflow:init`, `$taskflow:plan`, `$taskflow:review-code`, `$taskflow:write-tests`).

Differences from Claude Code:

- Codex copies the plugin into its cache, so run `codex plugin add taskflow@yenyasinn`
  again after changing the repository;
- plugin hooks run only after you review and trust them in `/hooks`;
- Codex does not load plugin agents. The skill starts a plain subagent (`spawn_agent`) and
  tells it to follow the role file `agents/<role>.md`. The agents have no memory there;
- multiple-choice questions use `request_user_input` when available, otherwise plain text.

Not yet tested end to end in a live Codex session.

## Kimi Code (experimental)

The plugin manifest for Kimi Code is `kimi.plugin.json` in the repository root: it
declares the skills, the agents and the hooks.

```
/plugins install https://github.com/yenyasinn/taskflow
```

Then call the skill with `/skill:taskflow:develop 1234` (or `/skill:taskflow:init`).

Differences from Claude Code:

- Kimi's `PostToolUse` hook only observes: lint results after an edit do not reach the
  agent, so the manual check and the Stop hook do the gating;
- Kimi ignores the agents' `model` field, so the "lighter model" review is not available;
- Kimi's Stop input has no `stop_hook_active`, so a `UserPromptSubmit` hook resets the
  loop-guard counter;
- the agents have no memory there.

Written from the documentation; not yet tested in a live Kimi session (agent names and
file-edit tool names may need adjusting).

## Plan approval

`planApproval` in `.claude/taskflow.json` controls whether the skill asks the user to
approve the plan:

- `always` (default) — always ask;
- `on-questions` — ask only if the plan has open questions or the review left issues;
- `never` — do not ask; open questions are resolved with the option the planning agent
  recommends, and the decisions are recorded in the plan and the MR description. The skill
  still stops if the review left critical issues or a question has no recommended option.

## Code quality checks

Checks are enabled only in repositories whose `.claude/taskflow.json` has a `quality`
section; elsewhere the hooks do nothing. Three commands and a list of further checks can
be configured:

- `fix` — auto-fixer (e.g. phpcbf), runs after each edit of a file;
- `lint` — style check (e.g. PHPCS), runs after each edit, before each reply, and in the
  manual check;
- `analyze` — static analysis (e.g. PHPStan), runs before each reply and in the manual
  check.

Further checks go to `quality.checks`, each with its own file filters, for example a spell
checker over code and docs or a translation validator over the whole project:

```json
"checks": [
  {"name": "spelling", "command": "node_modules/.bin/cspell --no-progress --no-summary",
   "include": ["app/*", "docs/*"]},
  {"name": "translations", "command": "php scripts/translations-validate.php",
   "include": ["app/*", "translations/*"], "files": false}
]
```

A check with files (the default) gets the matching files appended and also runs after
each edit; a whole-project check (`files: false`) runs once before each reply and in the
manual check when one of its files changed; it sees the whole working tree, so its
failure is reported but never blocks. A command is an array of strings or one string run
through `bash -c`, with the files where it names `"$@"` (or at its end). Details:
[references/config.md](references/config.md).

How they run:

- the `develop` skill calls `hooks/quality-check.sh` with the task's files before review
  and before committing. This is the real gate: the Stop hook fires only when a turn ends,
  which can be after the push;
- the Stop hook checks only the files the session edited, never a developer's unrelated
  local changes (a whole-project check from `checks` is the exception: it only reports);
- each file is checked against the settings of the git repository it belongs to, so a
  workspace with several repositories works;
- a tool that cannot run (missing binary, DDEV stopped) is reported but never blocks work;
- after three failed fix attempts in one turn, the Stop hook lets the agent stop.

If the project already has its own lint hooks in `.claude/settings.json`, keep only one of
the two.

**Security:** the hooks run the commands from `.claude/taskflow.json` of the repository you
work in, without asking. Before working on someone else's branch (e.g. an external merge
request) or in a repository you do not trust, check that file.

If the agent cannot fix the violations and makes no further changes, the Stop hook does not
block again; you get a one-time message instead. In legacy code with many old violations,
set `quality.fixScope` to `new` so the fixer does not reformat whole existing files.

Requirements: `jq` and `git`. Compatible with bash 3.2 (macOS). Tests:
`tests/hooks-test.sh`.

## Agent memory

In Claude Code the agents use `memory: local`: each developer's notes about the project are
kept in `.claude/agent-memory-local/` and are not meant to be committed (Codex and Kimi
subagents have no memory). Add it to `.gitignore` together with the plans directory
(`.claude/plans` by default).

## License

[MIT](LICENSE)
