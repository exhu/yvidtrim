---
name: planning
description: >-
  Write and execute multi-phase plans in plans/ (overview plus phase files,
  fresh subagent per phase, status tracking) and handle TODO.md items. Use
  when asked to plan work, to run or resume a plan or one of its phases, or
  when the prompt references a TODO.md item.
---

# Planning (`planning`)

## Plan Layout
- Plans live in `plans/`: overview `plans/<name>.md` linking verifiable phase
  files `plans/<name>-01.md` ... `-NN.md`, sized to fit context.
- Phase files never use a `-ph` infix (no `-ph01`), even if archived plans
  do.
- Do not read `plans/archive/` unless the user asks for it.

## Writing a Plan
- Ask about missing or unclear info; for multiple options, recommend one.

## Executing a Plan
- Run each phase in a fresh subagent given only its phase file.
- Update the overview's status after each phase.

## TODO.md
- If the prompt references a `TODO.md` item, remove it when done; otherwise
  propose a `TODO.md` update in the plan.
