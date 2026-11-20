---
name: revise-agents-md
description: Analyze recent Zed Agent threads and suggest updates to the user's global agent instructions.
disable-model-invocation: true
---

# Revise Global Agent Instructions

Read the user's recent Zed Agent threads. Find learnings that help all future agent sessions. Propose edits to the global agent instructions. Apply only the edits that the user approves.

The input can set a time range (default: the last 7 days), a project filter, or specific thread IDs.

## 1. Export the threads

Run the export script in the `scripts` directory of this skill from the repository root:

```sh
rm -rf .agents/threads
.agents/skills/revise-agents-md/scripts/export-threads.sh [--since YYYY-MM-DD] [--until YYYY-MM-DD] [--project SUBSTRING] .agents/threads
```

Use `.agents/threads` as the output directory. Agents can read files only in the project, and Git ignores this directory.

The script writes one Markdown file per thread and prints an index to stdout (TSV: updated date, thread ID, project folders, title, size in bytes, file). Run `scripts/export-threads.sh --help` for all options.

`references/subagent-prompt.md` describes the format of the thread files.

Do not read the thread files yourself. Subagents analyze them in step 3.

## 2. Read the current instructions

The global instructions are chezmoi templates in this repository:

- `.chezmoitemplates/agents/`: shared templates for all agents.
- `private_dot_config/zed/AGENTS.md.tmpl`: Zed Agent.
- `dot_claude/CLAUDE.md.tmpl`: Claude Code.

Read all of them. Respect the `.work` and `.personal` conditions in the templates.

## 3. Analyze the threads with subagents

Split the threads into batches of about 300 KB in total. A thread that is larger than this limit is a batch of its own. Start one subagent per batch. Run the subagents in parallel.

The prompt for each subagent is the template in `references/subagent-prompt.md`. Replace the placeholders with absolute paths, one per line:

- `{{THREAD_FILES}}`: the thread files of the batch.
- `{{INSTRUCTION_FILES}}`: the instruction templates from step 2.

Do not change other parts of the template.

If you cannot start subagents, stop and report to the user.

## 4. Merge and filter the candidates

Merge candidates from different batches that describe the same learning. Combine their evidence.

Keep a candidate only if all of these are true:

- **Global.** It applies to all projects. A learning that applies to one project belongs in that project's `AGENTS.md`. List these separately in the report. Do not edit project files.
- **Supported.** It occurs in more than one thread, or the user states it explicitly as a general rule.
- **Actionable.** It is a concrete instruction, not a vague principle.
- **New.** The current instructions do not already cover it.

When the instructions already cover a candidate and the agent breaks the rule again and again, do not add a duplicate. Propose a clearer wording of the existing rule, or move it to a more prominent position.

Do not propose rules for one-time mistakes, for problems of one model, or for facts that the agent can find in the code.

When the evidence for a candidate is not clear, read the relevant part of the thread file yourself.

## 5. Choose the target

- Rules for all agents go into the shared templates in `.chezmoitemplates/agents/`.
- Rules that refer to the tools of one agent (tool names, tool parameters) go into that agent's template.
- Rules for one device type go into a `.work` or `.personal` block.

## 6. Propose the edits

Present each proposal with:

1. The target file and section.
2. A short summary of the change: what rule to add, change, or move, and why.
3. The evidence: thread titles, dates, and short quotes.

Do not show the new text or a diff. The user reads the exact change after you apply it.

After the proposals, list the project-specific learnings with the project they belong to.

Then stop and ask the user which proposals to apply. If the user approves no proposal, delete `.agents/threads`.

## 7. Apply the approved edits

Apply only the approved edits to the templates in this repository. Prefer an edit to an existing section to a new section. Prefer a short rule to a long rule. Do not run `chezmoi apply`. To show the result, run `chezmoi diff` on the changed target files.

Then delete `.agents/threads`.
