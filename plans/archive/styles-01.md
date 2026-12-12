# Phase 1: create `yguilib.style`, move component styles

## Goal
Create `yguilib/source/yguilib/style.d` (module `yguilib.style`), the single
source of built-in widget look. Pure refactor: every value stays identical.
Later phases move control styles; do not touch those now.

## Move
| From (under `yguilib/source/yguilib/`) | Symbols                  |
|----------------------------------------|--------------------------|
| `render/render_types.d`                | `WidgetColors`           |
| `widgets/drawing_comp.d`               | `defaultDisabledColors`  |
| `widgets/button_comp.d`                | `ButtonStyle`            |
| `widgets/checkbox_comp.d`              | `CheckboxStyle`          |
| `widgets/tooltip_comp.d`               | `TooltipStyle`           |
| `widgets/popup_menu_comp.d`            | `PopupMenuStyle`         |
| `widgets/text_edit_comp.d`             | `TextEditStyle`          |

Also move `BoxShadow` and its unittest from `widgets/drawing_comp.d` to
`render/render_types.d`.

`applyColors` / `applyBgAndBorderColors`, `ButtonRepeat`, `ButtonTrigger` and
`TooltipTiming` stay where they are (behaviour, not look).

## Rules
- Read `codestyle.md` first. Keep existing doc comments with moved code.
- Give `style.d` a module doc comment saying it holds the look of all
  built-in widgets.
- `style.d` must never import `yguilib.controls` (`widgets` imports `style`
  and must not reach `controls`). Import cycles between `style` and
  `widgets` modules are fine.
- No `public import`: update every importer in `yguilib/` (including
  unittest blocks, examples, benchmarks), `source/guidemo/` and
  `source/yvidtrim/`. Check the `rename` skill for moving symbols; use the
  `search-code` skill to find importers.
- Do not edit docs, AGENTS.md or TODO.md (phase 3). Do not commit.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
Always use a timeout; do not tee test output to files.
