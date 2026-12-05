# Plan: PopupMenu control + guidemo page

TODO.md item 1. Module `yguilib/source/yguilib/controls/popup_menu.d`.
The next TODO item (composite text input) reuses it for a Cut/Copy/Paste
context menu, so the menu must not steal keyboard focus from (and so end) a
running text-edit session.

User decisions:
- API: the client controller opens it explicitly: `menu.open(PointF)`.
- Items: label, optional shortcut hint text (right column), disabled
  items, separators. No submenus or check items.
- Keyboard: Up/Down (skip disabled/separators, wrap), Home/End, Enter
  activates, Esc closes. Click outside closes. Modal while open.
- Rows reuse `WidgetArrayComponent`.
- Demo: new guidemo "Popup Menu" page.

## Design
```
parent (full-window widget, e.g. page root / app root)
 └─ <name>         layer: anchored 0 on 4 sides, hidden when closed,
    │              .onMouseDown(internal "outside") => hittable catcher,
    │              PopupMenuLayerComponent marker (holds the panel)
    └─ <name>Panel anchored left/top, autoSize, flexColumn, bg+border,
       │           WidgetArrayComponent(PopupMenuRowsProvider, itemsCount)
       ├─ <name>Row_0  flexRow: <name>Row_0Label | <name>Row_0Shortcut
       │               | <name>Row_0Sep (line; shown only for separators)
       └─ ...          (rows created/reused/hidden by DataSystem)
```
- Rows reuse `WidgetArrayComponent` + `WidgetArrayProvider`
  (`widget/data_components.d`, driven by built-in `DataSystem` in
  preLayout, `widget/internal/data_system.d`), like `TabButtonsProvider`
  (`controls/tabcontrol.d:130-200`). Every row has the same shape;
  `updateWidgetAt(row, i)` configures it from `items[i]`: separator rows
  hide label/shortcut, show the line and use the separator height; item
  rows set captions, text colors (enabled/disabled) and the highlight bg.
  Rows are renamed `<name>Row_<i>` (as `tabButton_<i>`). The row index for
  internal events = the row's position in `panel.children`.
- Item list, enabled flags and highlight live in the `PopupMenu` handle;
  every change sets `itemsCount`/`modelChanged` on the panel's component
  and marks the panel dirty, so `DataSystem` resyncs rows on the next
  frame (no per-motion render). `PopupMenu.items(PopupMenuItem[])`
  replaces the list at runtime (rows are reused; surplus rows hidden), so
  the text-input composite can rebuild its menu before each open.
- Rows exist only after the first preLayout with the layer visible
  (DataSystem only visits visible widgets); `open()` makes the layer
  visible first, so rows exist before LayoutSystem and the clamp run.
  Headless tests must run a pipeline pass before inspecting rows (see
  `widget/internal/system_pipeline.d:635+`).
- `PopupMenuItem` struct: `string id`, `string label`, `string shortcut`,
  `bool enabled = true`, `bool separator`; factories `item(id, label,
  shortcut)` and `separator()`.
- `PopupMenuStyle`: colors (bg, border, text, disabled text, shortcut text,
  highlight bg), font size, row height, paddings, separator height,
  min width, corner radius, edge margin, cursor offset (1, 1).
- `PopupMenuBuilder` (fluent, `ref ... return`): `name`, `style`, `item`,
  `separator`, `items`, `actionEvent` (default `popupMenuAction`),
  `closedEvent` (default `popupMenuClosed`); `PopupMenu build(UiSystem ui,
  Widget parent)` (no default params).
- `final class PopupMenu` handle: `open(PointF windowPos)`, `close()`,
  `isOpen()`, `items(PopupMenuItem[])`, `itemEnabled(size_t)` /
  `itemEnabled(size_t, bool)` accessor pair, `itemId(size_t)`,
  `itemCount()`, `highlighted()`, `rootWidget()`.
- Open = layer visible + panel anchor at point (+offset) + highlight none +
  `ui.pushController(menuController)`. Close = hide, pop the controller
  (asserts it is on top), send `closedEvent`.
- `PopupMenuController` (internal, one per menu, on the stack only while
  open, so it sees events before every other controller):
  - keyDown/keyUp/textInput/textEditing: consumed (keys reach no other
    controller or widget system; Esc never reaches guidemo's quit).
  - Up/Down/Home/End/Enter/Esc as above.
  - internal view events from its own widgets (consumed): item
    enter/leave => highlight (hit-test every motion waypoint via the normal
    InputSystem enter/leave; only marks visuals dirty, no per-packet
    render); item press/release => activate enabled item; layer "outside"
    press => close.
  - activation: close, then `emitViewValueEvent(ui, actionEvent, layer,
    index)` (`controls/common.d:181`); client reads `value[0]` and
    `menu.itemId(i)`.
  - raw mouse events are NOT consumed (InputSystem must see them).
- `PopupMenuSystem` (built into `UiSystemImpl` like `ButtonSystem`,
  `internal/uisystem_impl.d:65`; layout phase, priority after LayoutSystem,
  as `TooltipSystem` at `controls/tooltip.d:423-457`): for each visible
  layer, flip the panel left/up of the point when it would overflow, then
  clamp into the layer by `edgeMargin`; write `panel.rect.x/y`.
  `onWidgetReleased` drops cached references (`tooltip.d:355-375`).

## Phases
| # | File            | Scope                                           | Status  |
|---|-----------------|-------------------------------------------------|---------|
| 1 | popupmenu-01.md | Types, builder, tree, open/close, clamp system  | done    |
| 2 | popupmenu-02.md | Controller: mouse/keyboard, events, focus rules | done    |
| 3 | popupmenu-03.md | guidemo page, ARCHITECTURE.md, TODO.md          | done    |

## Phase 1 notes (for later phases)
- `placePopup(PointF at, PointF panel, PointF layer, in PopupMenuStyle)`
  (no `SizeF` type); flips only when the flipped side fits, else clamps.
- Label is `autoSize`; rows are `spaceBetween` flex rows stretched by the
  panel column. `PopupMenuItem.isSeparator` (not `separator`).
- Internal events (module-private, not suppressed; the controller must
  consume them; `view.viewWidget` = layer, `view.widget` = row):
  `popupMenuItemEnter/Leave/Down/Up` on rows, `popupMenuOutside` on the
  layer's mouse down. Panel is hittable with no events (padding clicks do
  not close).
- Hooks: `// PHASE 2 HOOK (open)` / `(close)` in `PopupMenu`. Helpers:
  `isActivatable`, `highlightIndex(Nullable!size_t)`, `markRowsChanged`.
- No focus/modal flags set on the layer yet.

## Phase 2 notes (for phase 3)
- Open from a right-press view event: `menu.open(PointF(windowX,
  windowY))`; that click's release never activates. Re-open only moves.
- Action event: `view.viewWidget` = `menu.rootWidget()`, `value[0]` =
  index (`menu.itemId(i)`); then the closed event after every close
  (Esc, outside click, activation). Both are sent after the menu
  controller is popped.
- While open the menu controller must stay on top (`close()` asserts);
  keys, text and wheel are consumed (the keyUp of the closing key is not).
- A hidden page keeps an open menu's controller on the stack: the page
  controller must call `menu.close()` when the page is deactivated.
- Internal events are suppressed while closed; the menu never changes
  focus (a focused TextEdit keeps its session).

## Verification (every phase)
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
- `rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit`

When done, remove TODO.md item 1 (phase 3).
