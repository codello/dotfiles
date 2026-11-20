Analyze transcripts of AI coding agent threads. Find learnings that can improve the user's global agent instructions. Do not change any files.

## Input

Thread files:

{{THREAD_FILES}}

Current global agent instructions (chezmoi templates):

{{INSTRUCTION_FILES}}

Read the instruction files first. `{{ if .work }}` and `{{ if .personal }}` blocks apply to one device type only.

## Thread file format

Each thread file is a Markdown transcript of one thread:

- `### User`: a user message, in full. File mentions show as `[@Kind: path]`.
- `### Agent`: agent text, truncated, and one line per tool call. Below a tool call:
  - `Sandbox request`: the sandbox permissions that the agent requested for a terminal command, and its reason.
  - `DENIED BY USER` or `CANCELED BY USER`: the user stopped the tool call.
  - `ERROR`: the tool call failed.
- `### [Compaction]`: a summary of the earlier part of the thread.

The header can contain `Sandbox grants for the thread`: the sandbox permissions that the user granted for the rest of the thread, as at the end of the thread.

Read the `### User` sections first. Read the agent turns around a user message only when you need context to understand the message.

## Signals

Look for these signals:

- The user corrects the agent, rejects an approach, or interrupts it ("no", "don't", "instead", "I said", "again").
- The user repeats the same instruction in different threads.
- The user states a general preference ("always", "never", "from now on", "I prefer").
- The agent repeats the same tool error or the same wrong workflow.
- The user denies or cancels the same kind of tool call again and again.
- The agent requests sandbox permissions that the command does not need, or requests them with a weak reason.
- The agent breaks a rule that is already in the global instructions.

Report a signal also when it occurs only once. Other batches can contain more evidence for the same learning.

Do not report:

- Instructions that only apply to the task of one thread.
- Facts about a codebase that an agent can find in the code.

## Scope

- `global`: the learning applies to all projects.
- `project <folder>`: the learning applies only to one project. Use the folder from the `Folders` line of the thread file.

## Output

Return a list of candidates, or `none`. Do not propose edits to the instructions. Use this format for each candidate:

```
- Learning: <one sentence, written as a general rule>
  Scope: global | project <folder>
  Kind: correction | repeated instruction | preference | repeated error | rule violation (<rule>)
  Evidence:
    - <thread title> (<date>, <file>): "<short quote>"
```

Merge signals that describe the same learning into one candidate with more evidence.
