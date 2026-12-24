# Phase 1. Popup menu check mark as an icon

Paths are relative to `yguilib/source/yguilib/`.

## Now

`PopupMenuCheckComponent` (`widgets/popup_menu_comp.d`) sits on the label of a
menu row. It reserves a leading column when the menu has a checkable item and
draws the mark. It has a branch in `widgets/internal/widget_painter.d`
(`drawPopupMenuCheckLabel`) and in `widgets/internal/layout_content_size.d`.

## Change

- `PopupMenuRowsProvider` (`controls/popup_menu.d`) gives the label one child: a
  check widget with `IconComponent`, a `TextLabel("", color)` that holds the
  icon colour, a fixed size and an `Anchor`.
- With a checkable item in the menu, the label gets a left padding of
  `checkColumnWidth + checkGap`. The auto size of the label then includes the
  column, as now. Without one the padding is 0 and the check widget is hidden.
- `Anchor` offsets count from the content edge, so the check widget needs
  `left = -(checkColumnWidth + checkGap)` to land in the padding.
- The row keeps its three children (label, shortcut, separator).
- `applyCheck` sets padding, visibility, icon and colour, and only invalidates
  what changed: layout for the column, visuals for mark and colour.
- Reuse the mark of the checkbox: move `checkmarkFromStyle` from
  `controls/checkbox_view.d` to `controls/internal/` as a function of side,
  border width and mark, used by both.

## Remove

- `PopupMenuCheckComponent`, its field in `WidgetComponents`, both branches.
- `drawCheckmark` in the painter and its tests: nothing else calls it.

## Check while implementing

- An anchored child must not count in the content size of the label:
  `tryCalcChildrenBoundingBox` should skip it, so the text still sizes it.
- Labels have `handleInput` off; the new child too, or hover on the row breaks.
- `applyNames` names children by index; name the check widget as well (tests
  call `verifyAllNamed`).

## Tests

- The existing tests at the end of `popup_menu.d` read `popupMenuCheck`: change
  them to the check widget (shown, icon set or empty, colour).
- Label width with and without a checkable item equals the width before.
- A row reused for another item (rows are recycled) drops the old mark.
- By hand: guidemo popup menu page; yvidtrim menus with toggles.
