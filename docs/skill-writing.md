# Writing a senior-mode skill

The house style of every v2 skill and agent (ADR 0035 point 12). It borrows from Matt Pocock's skills
(principles with their why, completion criteria, progressive disclosure) and from Superpowers (a few
iron laws, held without exception). It copies neither. The worked example is
[`src/senior-mode/skills/verify/SKILL.md`](../src/senior-mode/skills/verify/SKILL.md).

## Trust the model

A skill gives a strong model what it cannot know: this team's bar, the reasons behind it, and the
traps. Then it gets out of the way.

- **Explain why.** A rule with its reason survives the case it did not foresee; a bare rule gets
  followed to the letter or argued around.
- **Leave the judgment.** Say what good looks like and what it costs to get wrong. Do not script every
  branch.
- **No MUST, ALWAYS or NEVER in capitals**, except for the three iron laws below. Shouting everything
  makes nothing stand out.
- **Free answers.** Never impose a reply template, a table or a verdict block. Fix a format only where a
  program reads it (the commit message).

## The three iron laws

These hold in every skill that touches them, worded the same way, with no exception and no "unless":

1. **No fix without a root cause.** Reproduce, explain why it happens, then change the code.
2. **No "done" without proof.** The checks ran in this session and their output says they pass.
3. **No secret committed.** Credentials live in the environment or a secret store.

The git hooks hold the third mechanically; the first two are judgment, so the skills hold them.

## Shape

- **Frontmatter:** `name`, `description`, `invocation`.
  - `description` is the pointer the model reads every turn. Lead with the action, list each distinct
    case that should trigger it once, and cut what the body already says.
  - `invocation: explicit` for anything heavy (framing, specs, ADRs, review, debugging, design): the user
    or a command calls it. `invocation: auto` only for the short guards that protect every change
    (`commit`, `verify`).
- **Steps end on a completion criterion** the model can check: "every acceptance criterion has a test
  that was seen failing", not "understand the code". The more exhaustive the criterion, the more
  thorough the work.
- **Under about 100 lines.** Push reference material (examples, catalogues, edge cases) into sibling
  files the body points to, with the condition for reading them.
- **Harness-neutral words.** "A subagent in a fresh context", not a tool name; "the tracker", not GitHub
  Projects; `senior-mode <command>` for the CLI. The build adapts the package to each harness.

## Fresh context

Review and security need eyes that did not write the code. A skill asks for a subagent with a fresh
context where the harness has one. Otherwise it runs the same agent in a new headless session
(`senior-mode review` does that). It never reviews its own diff in the same context and calls it
independent.

## Before merging a skill

- It reads well to someone who has never seen v1.
- Its description triggers on the cases it handles and on nothing else.
- Every step has a completion criterion.
- `bin/senior-mode build` ran, and the generated packages are committed with it.
