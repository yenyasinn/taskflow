# Project settings for taskflow

The plugin knows nothing about a specific project. Everything project-specific it takes
from optional files in the repository:

| File | Used by | Contents |
|---|---|---|
| `.claude/taskflow.json` | skill, agents and hooks | tracker, branches, commit and MR formats, test and linter commands, where the rules are |
| rule files from `rules` (for example `.claude/taskflow/*.md`) | skill and agents | project rules by role, in natural language |
| project stack profiles from `stackProfiles` | skill and agents | the project's own stack rules, sectioned like a plugin profile |
| `.claude/taskflow.md` | skill and agents | the older single-file form of the project rules, read only without `rules` |

The files can be generated with the `/taskflow:init` skill. If the files are missing,
the skill works with defaults and autodetection (below), and the code quality hooks are
turned off.

Besides these files, agents always read the project's `CLAUDE.md` and the documents it
links to.

## `.claude/taskflow.json`

All keys are optional.

```json
{
  "stack": ["drupal", "js"],
  "tracker": {
    "type": "gitlab",
    "project": "group/project",
    "statusLabels": {
      "prefix": "Status: ",
      "progress": "Status: Progress",
      "review": "Status: Review",
      "blocked": "Status: Blocked"
    }
  },
  "git": {
    "parentBranch": "master",
    "branchFormat": "{issue}-{slug}",
    "commitFormat": "#{issue}: {summary}",
    "mrTitleFormat": "#{issue}: {summary}",
    "mrDescription": "Changes\n\n{changes}"
  },
  "plansDir": ".claude/plans",
  "planApproval": "always",
  "rules": {
    "general": [".claude/taskflow/general.md"],
    "plan-architect": [".claude/taskflow/plan-architect.md"],
    "implementation": [".claude/taskflow/implementation.md"],
    "code-reviewer": [".claude/taskflow/code-reviewer.md"],
    "test-writer": [".claude/taskflow/test-writer.md"],
    "plan-review": [".claude/taskflow/plan-review.md"],
    "after-mr": [".claude/taskflow/after-mr.md"]
  },
  "stackProfiles": [".claude/stacks/drupal.md"],
  "docs": {
    "tests": "docs/phpunit-test.md",
    "quality": "docs/code-quality.md",
    "workflow": "docs/task-workflow.md"
  },
  "tests": {
    "command": "ddev exec ./vendor/bin/phpunit --configuration=./config/phpunit.xml"
  },
  "quality": {
    "runner": "auto",
    "include": ["modules/custom/*", "themes/custom/*"],
    "exclude": ["*/node_modules/*"],
    "extensions": ["php", "module", "inc", "install", "theme"],
    "fix": ["./vendor/bin/phpcbf", "--standard=./config/phpcs.xml", "--no-colors"],
    "lint": ["./vendor/bin/phpcs", "--standard=./config/phpcs.xml", "--no-colors"],
    "analyze": ["./vendor/bin/phpstan", "analyze", "--configuration=config/phpstan.neon", "--no-progress", "--no-ansi"],
    "checks": [
      {"name": "spelling", "command": "node_modules/.bin/cspell --no-progress --no-summary --no-must-find-files",
       "include": ["web/modules/custom/*", "docs/*"]},
      {"name": "translations", "command": ["php", "scripts/translations-validate.php"],
       "include": ["web/modules/custom/*", "translations/*"], "files": false}
    ]
  }
}
```

### Keys

- **`stack`** — stack profiles from the plugin's `references/stacks/<name>.md` (currently
  `drupal` exists): one name (`"drupal"`) or a list for a project on several stacks
  (`["drupal", "js"]`). Each reader takes its sections from every listed profile; on a
  conflict the earlier one wins. A name without a profile is skipped. Detected
  automatically by default: every stack the repository shows that has a profile
  (`drupal/core` or `drupal/core-recommended` in `composer.json` → `drupal`, and so on).
  If there is no profile, agents follow the general rules.
- **`stackProfiles`** — the project's own stack profiles: paths from the repository root.
  A file is sectioned like a plugin profile (`General`, `Plan`, `Implementation`,
  `Review`, `Tests`), and each reader takes "General" and its own section. Project profiles
  add to the plugin profiles from `stack` and take priority over them on a conflict. A missing
  file is skipped.
- **`rules`** — project rules by role (see "Project rules" below): a map "role → list of
  files", paths from the repository root. When the key is set, `.claude/taskflow.md` is not
  read.
- **`tracker.type`** — `gitlab` (via the `gitlab` MCP), `github` (via `gh`) or `none`.
  Default: `github` if `origin` points to github.com; otherwise `gitlab` if the `gitlab`
  MCP is available in the session and points to the same host as `origin`; otherwise
  `none`. If `origin` uses an SSH host alias from `~/.ssh/config`
  (`git@work-gitlab:group/project.git`), the hosts will not match — set `tracker.type`
  explicitly. With `none`, the task comes from the request, the number (if given) is used
  only in branch and commit names, statuses are not changed, no MR is created — the branch
  is only pushed.
- **`tracker.project`** — project path in the tracker (`group/project`). By default it is
  taken from the `origin` URL without `.git`.
- **`tracker.statusLabels`** — status labels. Without this key the task status is not
  changed. `prefix` is the common beginning of all status labels: it is used to find the
  current label that has to be replaced. The `blocked` key is a status in which the skill
  does not change the label itself but asks the user.
- **`git.parentBranch`** — the branch task branches are created from (name without
  `origin/`). By default it is the default branch in `origin`
  (`git symbolic-ref refs/remotes/origin/HEAD` or `git ls-remote --symref origin HEAD`),
  otherwise `main` or `master`, whichever exists.
- **`git.branchFormat`**, **`commitFormat`**, **`mrTitleFormat`** — templates.
  Substitutions: `{issue}` — task number, `{slug}` — short description in English in
  kebab-case, `{summary}` — description in English without a trailing period. If there is
  no task number, `{issue}` is removed together with adjacent separators (`#`, `-`, `: `).
- **`git.mrDescription`** — MR description template, `{changes}` is the list of changes.
- **`plansDir`** — where the planning agent saves plans. Default `.claude/plans`.
  It is worth adding this directory to `.gitignore`. In Claude Code the plugin's agents keep
  their per-user project memory in `.claude/agent-memory-local/` (`memory: local`); it is
  not meant to be committed either.
- **`planApproval`** — whether the plan must be approved by the user before implementation:
  - `always` (default) — always;
  - `on-questions` — only if the plan has open questions or the review left 🔴/🟡;
    otherwise the skill shows a plan summary and continues immediately;
  - `never` — do not ask: for open questions the variant recommended by the agent is
    chosen, and the choice is recorded in the plan and the MR description. The skill still
    stops if the review left a 🔴 or a question has no recommended variant.

  With `on-questions` and `never`, a task from the tracker goes all the way to an MR
  without a single question to the user. A request by the user in the prompt itself
  ("approve the plan with me", "don't ask") takes precedence over the setting.
- **`docs`** — a map "topic → path to a document". Agents read the document for their
  topic: `tests` — the test agent and the test reviewer, `quality` — linter commands for
  manual runs, `workflow` — the task and status process. You can add your own topics; the
  planning agent will see them.
- **`tests.command`** — base command for running tests; paths are appended to it.
  If not set, the command is taken from `docs.tests`.
- **`quality`** — enables code quality checks: the plugin hooks and the
  `hooks/quality-check.sh` script that the `develop` skill calls before review and commit.
  Without this key the checks do nothing.
  - `runner` — `auto` (via `ddev exec` if the repository has `.ddev/` and the project is
    running, otherwise directly), `ddev` (only via DDEV; if it is stopped, the check is
    considered unavailable) or `local`;
  - `include` — path patterns relative to the repository root that are checked; by
    default all. These are shell `case` patterns: `*` also matches `/`, so `modules/*`
    covers all nested directories, including `modules/contrib/…`;
  - `exclude` — path patterns that are not checked, in the same syntax. By default
    `vendor/*`, `*/vendor/*`, `node_modules/*`, `*/node_modules/*`. Your own list replaces
    the default. The `.claude/` directory is never checked;
  - `extensions` — endings of checked file names without the dot (`php`, `html.twig`); by
    default any;
  - `fix` — auto-fix, after each file edit;
  - `fixScope` — which files the fixer may rewrite: `all` (default) or `new` (only files
    that are not in `HEAD` yet). Use `new` in legacy code with many old violations, so
    that a one-line edit does not reformat the whole file;
  - `lint` — style check, after each file edit, before the reply and in the script;
  - `analyze` — static analysis, before the reply and in the script;
  - `checks` — further checks, each with its own files: a spell checker over code and
    docs, a translation validator over the whole project, and the like. Each entry:
    - `name` — a label for reports (required);
    - `command` — an array of strings, like the commands above, or one string that runs
      through `bash -c`, so `&&`, `|` and variables work. The files are its positional
      arguments: put `"$@"` where they go (`set -o pipefail; cspell "$@" | grep -v
      Warning`); a string without `"$@"` gets it appended at the end, and a string that
      chains commands (`|`, `;`, `&`, `#`) without `"$@"` is a configuration error, so the
      files never reach the wrong command. In a pipeline the exit code is the last
      command's unless the string sets `pipefail`. The command runs through `runner` like
      the other commands, so do not prefix `ddev exec`;
    - `include`, `exclude`, `extensions` — its own filters with the same syntax and
      defaults as above (they do not inherit the `quality` ones);
    - `files` — `true` (default): the command gets the matching files;
      `false`: the command checks the whole project and runs without file arguments,
      once, when at least one matching file is among the checked ones. A whole-project
      check sees the whole working tree, including old violations and the developer's
      unrelated changes, so its failure never blocks: the hooks report it, and the
      script exits with code 4 when nothing else failed;
    - `onEdit` — whether the check also runs after each file edit; by default `true`
      for `files: true` and `false` for `files: false` (a whole-project check is usually
      too slow for every edit). Every check runs before the reply and in the script.

    Exit code 0 means passed, 125–127 means the tool could not run (never blocks), any
    other code means violations. The hooks run with the runtime's limits (Claude Code:
    60 s after an edit, 300 s before the reply), so keep `onEdit` for fast checks.

  Commands, `include`, `exclude` and `extensions` are arrays of strings (a `checks` command
  may also be one string); a wrong type, an unknown `runner`/`fixScope` value, a malformed
  `checks` entry or invalid JSON is a configuration error: the checks are disabled, the hook
  reports it and the manual script exits with code 3. File paths are appended at the end of
  the commands. Any of the three commands and `checks` can be omitted.
  At the end of a reply the hook checks only the files that the session edited (Claude Code
  Edit/Write/MultiEdit, Codex `apply_patch`, Kimi file tools): the developer's permanent
  uncommitted files are not checked. It blocks again only after the files changed: if the
  agent made no changes since the last report, the user gets a one-time message instead,
  so old violations do not cause a loop. Changes to `.claude/taskflow.json` and to the
  tools' rule files (files named in the command arguments, e.g. `--standard=phpcs.xml`,
  and well-known ones like `phpstan.neon`) trigger a re-check. If a tool fails
  to start (no binary, DDEV stopped), the check does not block the work but reports that
  the files were not checked. The tools do not receive standard input.
  In a linked worktree that has no `.claude/taskflow.json` of its own (the file is not
  committed), the file from the main working tree is used. DDEV mounts the main tree, so in
  a worktree `runner: "auto"` runs the tools directly, and `runner: "ddev"` considers the
  check unavailable.

**Security.** The hooks run the commands from `.claude/taskflow.json` of the repository
you work in, without asking. Before working on a branch from someone else (for example, an
external merge request) or in a repository you do not trust, check its
`.claude/taskflow.json`.

## Project rules

Free text in natural language, in any language. Agents read the files in full, so keep
them short and write only what is not in the project's `CLAUDE.md` and documentation.

### `rules` in `.claude/taskflow.json`

Each key is a role, the value is a list of files. A file belongs to its role as a whole and
has no required sections. Any key can be omitted. Name a file after its key
(`.claude/taskflow/<key>.md`), so the key, the file and the agent that reads it match.

| Key | Read by | Contents |
|---|---|---|
| `general` | everyone: the skill and all agents | rules that matter for any task (for example, "several sites on one codebase: check every change for all of them") |
| `plan-architect` | `plan-architect` | what the plan must take into account |
| `implementation` | the `develop` skill, implementation step | how to write the code |
| `code-reviewer` | `code-reviewer` | project items for the reviewer's checklist (log format, cache conventions…) |
| `test-writer` | `test-writer` | project test specifics, if they are not in `docs.tests` |
| `plan-review` | the `develop` skill | additional signs of a non-trivial task that needs an independent plan review |
| `after-mr` | the `develop` skill | what to remind the user of after the MR is created |

A rule the implementer follows and the reviewer checks goes in `implementation` and is
named in `code-reviewer` ("check the `implementation` rules in the diff"), or goes in `general`.

In taskflow 0.4–0.5 the keys `plan-architect`, `code-reviewer`, `test-writer`,
`plan-review` and `after-mr` were called `plan`, `review`, `tests`, `planReview` and
`afterMr`. Rename them (and, for consistency, the files); the `develop` skill and `init`
point out the old keys.

Priority on a conflict: `CLAUDE.md` → `rules` → `stackProfiles` → the plugin profiles (in
the order of `stack`).

### `.claude/taskflow.md` (single file)

Read only when `rules` is not set: older projects keep working unchanged. One file with
sections; each reader takes "General" and its own section. A project may use equivalent
section names in its own language. Sections (any can be omitted):

- `## General` — for everyone;
- `## Plan` — `plan-architect`;
- `## Plan review is needed if` — the `develop` skill;
- `## Review` — `code-reviewer`;
- `## Tests` — `test-writer`;
- `## After MR` — the `develop` skill.

At the implementation step the skill reads the whole file.

An example for a Drupal project is `examples/drupal/` in the plugin repository.
