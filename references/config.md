# Project settings for taskflow

The plugin knows nothing about a specific project. Everything project-specific it takes
from two optional files in the repository root:

| File | Used by | Contents |
|---|---|---|
| `.claude/taskflow.json` | skill and hooks | tracker, branches, commit and MR formats, test and linter commands |
| `.claude/taskflow.md` | agents | project rules for planning, review and tests, in natural language |

Both files can be generated with the `/taskflow:init` skill. If the files are missing,
the skill works with defaults and autodetection (below), and the code quality hooks are
turned off.

Besides these files, agents always read the project's `CLAUDE.md` and the documents it
links to.

## `.claude/taskflow.json`

All keys are optional.

```json
{
  "stack": "drupal",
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
    "analyze": ["./vendor/bin/phpstan", "analyze", "--configuration=config/phpstan.neon", "--no-progress", "--no-ansi"]
  }
}
```

### Keys

- **`stack`** — stack profile from the plugin's `references/stacks/<stack>.md` (currently
  `drupal` exists). Detected automatically by default: `drupal/core` or
  `drupal/core-recommended` in `composer.json` → `drupal`. If there is no profile, agents
  follow the general rules.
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
  - `analyze` — static analysis, before the reply and in the script.

  Commands, `include`, `exclude` and `extensions` are arrays of strings; a wrong type, an
  unknown `runner`/`fixScope` value or invalid JSON is a configuration error: the checks are
  disabled, the hook reports it and the manual script exits with code 3. File paths are
  appended at the end of the commands. Any of the three commands can be omitted.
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

## `.claude/taskflow.md`

Free text. Agents read it in full, so keep it short and write only what is not in the
project's `CLAUDE.md` and documentation. A project may write this file in its own language
and use equivalent section names in that language. Recommended sections (any can be
omitted):

- `## General` — rules that matter for any task (for example, "several sites on one
  codebase: check every change for all of them").
- `## Plan` — what the planning agent must take into account.
- `## Plan review is needed if` — additional signs of a non-trivial task.
- `## Review` — project items for the reviewer's checklist (log format, cache
  conventions…).
- `## Tests` — project test specifics, if they are not in `docs.tests`.
- `## After MR` — what to remind the user of after the MR is created.

An example for a Drupal project is `examples/drupal/` in the plugin repository.
