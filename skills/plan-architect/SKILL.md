---
name: "plan-architect"
description: "Quick start of the plan-architect agent outside the full cycle: draft an implementation plan for a task (issue number, URL or text), or review, revise or fix up an existing plan file. Does not create branches or change code."
---

# Plan: quick start of `plan-architect`

Talk to the user in the user's language. This skill only runs the agent and relays its
result: it does not create branches, does not write code, does not change the tracker.

## Environment

`<root>` is the plugin root: `${CLAUDE_PLUGIN_ROOT}`. If the previous sentence shows a literal
`${CLAUDE_PLUGIN_ROOT}`, `<root>` is the directory two levels above this file
(`<root>/skills/plan-architect/SKILL.md`); in Kimi that is `${KIMI_SKILL_DIR}/../..`.

"Start the role agent", "lighter model" and "continue the same agent" mean the same as in the
"Environment" table of `<root>/skills/develop/SKILL.md`: read that table (only it) before
the first start.

## Step 1: Arguments

The arguments are `$ARGUMENTS` (in Codex and Kimi — the text after the skill name). Determine the mode:

- starts with `review <plan path>` → **review**; the rest of the text, an issue number or URL
  is the task (if there is no task, take it from the plan's own task section);
- starts with `revise <plan path>` → **revise**; the rest is the reviewer's findings (if
  there are none, take them from the last review in this conversation; if there is none
  either, ask the user);
- starts with `fix-up <plan path>` → **fix-up**; the rest is the list of what is missing
  (if empty, check the plan yourself as in stage 2 of step 3.1 of the develop skill);
- otherwise → **draft**; the arguments are the task: an issue number, an issue URL or a
  text description. Empty arguments → ask what to plan.

## Step 2: Context

1. Find the repository and read the settings as in step 0 of `<root>/skills/develop/SKILL.md`
   (items 0–2): `<tracker>`, `<project>`, `<stack>`, `<plansDir>`.
2. For draft and review with an issue number or URL, load the task as in step 1 of the
   develop skill. Do not change its status.
3. Draft only: the branch. If the current branch is not the parent branch (`git.parentBranch`
   or the default) — pass it to the agent; otherwise pass nothing, the agent proposes a name.

## Step 3: Start the agent

Start the role agent `plan-architect`. The first line of the prompt is `Mode: <mode>`.
Pass the stack and, by mode:

- **draft** — the task description, the issue number (if any), `<plansDir>`, the branch (if any);
- **review** — on the **lighter model**: the task description and the plan path, nothing else
  (no opinion of the plan's author);
- **revise** — the plan path, the review round number (1 if unknown) and the findings;
- **fix-up** — the plan path and the list of what is missing.

## Step 4: Result

Relay to the user what the agent returned, without retelling the whole plan:

- draft — the plan path, the summary, the status (`Final`/`Draft`), open questions with the
  recommended options, the first step. Check that the plan file has a round log with three
  rounds; if not, say so;
- review — the findings 🔴/🟡/🔵 and the `Summary` line; if there are 🔴/🟡, offer
  `/taskflow:plan-architect revise <path>`;
- revise / fix-up — what was fixed, what was rejected and why, remaining questions.

Mention in one line that the whole cycle (branch, implementation, tests, review, MR) is
`/taskflow:develop`.
