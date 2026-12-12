# Phase 2: move control and dialog styles to `yguilib.style`

## Goal
`yguilib/source/yguilib/style.d` (module `yguilib.style`, created in phase 1)
is the single source of built-in widget look. Move the control styles there.
Pure refactor: every value stays identical; do not merge near-duplicates.

## Move
| From (under `yguilib/source/yguilib/controls/`) | Symbols              |
|-------------------------------------------------|----------------------|
| `scrollbars.d`                                  | `ScrollbarStyle`     |
| `tabcontrol.d`                                  | `TabButtonStyle`,    |
|                                                 | `TabControlStyle`,   |
|                                                 | `tab*` color enums,  |
|                                                 | `defaultTabButton*`  |
| `virtlist.d`                                    | `VirtListStyle`      |
| `scrollable_textbox.d`                          | `ScrollableTextBox-` |
|                                                 | `Style`              |

The line / wheel step constants and default item main size constant used by
those structs' field defaults move too.

## New structs in `style.d`
- `ButtonShapeStyle { cornerRadius, borderWidth, fontSize, padding }` with
  today's `ButtonConfig` values. `ButtonConfig` (`button.d`) keeps its fields
  but takes their defaults from `ButtonShapeStyle.init`, and its
  `normalBg` / `borderColor` / `textColor` defaults from
  `ButtonStyle.init.normal`.
- `DialogStyle`, replacing the `dialog*` / `defaultDialog*` enums in
  `dialog.d`: card padding, gap, radius, bg, border, shadow, header height,
  title color and font size (16), header close button size (76x28), radius
  (4), padding (4, 10) and font size (12.5), plus any default card size the
  dialog builders declare (check `dialog.d` around `cardWidth`). Keep the
  field doc comments from the enums. Update users, including
  `source/yvidtrim/uitree/overlays.d` (`dialogCardPadding`) and tests.
- The dialog, popup menu and content layer default colors in `ui_layers.d`
  (`defaultDialogBackdropColor`, `defaultPopupMenuBackdropColor`,
  `defaultContentBgColor`) move too; the dialog backdrop belongs in
  `DialogStyle`, the two transparent ones stay as enums in `style.d`.

## Rules
- Read `codestyle.md` first. Keep existing doc comments with moved code.
- `style.d` must never import `yguilib.controls`. It may import `render` and
  `widgets` value types (`Insets`, `TextLabel.Alignment`, `ButtonRepeat`).
- No `public import`: update every importer in `yguilib/`, `source/guidemo/`
  and `source/yvidtrim/`, and module header comments that list moved
  symbols. Check the `rename` skill; use `search-code` to find importers.
- Do not edit ARCHITECTURE.md, AGENTS.md or TODO.md (phase 3). Do not commit.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
Always use a timeout; do not tee test output to files.
