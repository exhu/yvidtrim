# Remove components and systems made for one control

`AGENTS.md` says that a specific control is a composite of generic components,
without a component or system of its own. The button and the checkbox follow it.
This plan removes what is left. Written against commit `236b601`; line numbers
are left out on purpose, search for the names.

| Phase                    | Result                                 | Status  |
|--------------------------|----------------------------------------|---------|
| `control-cleanup-01.md`  | `PopupMenuCheckComponent` removed      | done    |
| `control-cleanup-02.md`  | `ComboBoxComponent` removed            | done    |
| `control-cleanup-03.md`  | tabs synced by their controller and    | done    |
|                          | bound through `ViewArguments`          |         |
| `control-cleanup-04.md`  | `KeyEvents` component and system;      | done    |
|                          | `TabControlSyncSystem` removed         |         |
| `control-cleanup-05.md`  | `ScrollableTextBoxKeySystem` removed   | done    |
| `control-cleanup-06.md`  | documentation                          | done    |

## Order and stopping points

- 01, 02 and 03 do not depend on each other. 05 needs 04. 04 needs 03, because
  `TabControlSyncSystem` can only go when it no longer syncs.
- Every phase leaves the build green and can be the last one.
- 01 and 02 are low risk. 04 and 05 replace two small systems with one more
  abstract one: worth it mainly if more controls get keys of their own. Confirm
  with the user before starting 04.

## What stays, and why

| System                | Reason                                              |
|-----------------------|-----------------------------------------------------|
| `PopupMenuSystem`     | places the panel after layout, takes all keys       |
| `DialogLayerSystem`   | cleans the dialog stack up; its Esc could move to   |
|                       | `KeyEvents` later, the system would remain          |

`SwitcherSystem`, `DataSystem`, `ScrollSystem`, `VirtListSystem`,
`TextEditSystem`, `TooltipSystem` and the focus, input and video systems are
shared by several controls or need their own timing.

`PopupMenuLayerComponent` and `DialogLayerComponent` stay with their systems.

## Execution

- The `planning` skill says one fresh subagent per phase; phases are written to
  be read on their own.
- Ask for permission to commit; never push. No Claude attribution.
- Follow `codestyle.md` (no default parameters, no overloads).

## Verification of every phase

With a timeout and `SDL_VIDEODRIVER=offscreen`, never on the live desktop:
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`

Unit tests here often call `preLayout` or `handleEvent` of a system directly and
so miss mistakes in timing. Phases 03 to 05 need a test through the event loop
steps as well: see "Buttons in the event loop steps" in
`yguilib/source/yguilib/internal/uisystem_impl.d` for the pattern.
