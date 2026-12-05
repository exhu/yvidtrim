# Phase 1: PopupMenu types, builder, widget tree, open/close, clamping

Overview: `plans/popupmenu.md` (read its Design section). Read `AGENTS.md`,
`codestyle.md`, `ARCHITECTURE.md` and the `gui-widget` skill first. Use
skill scripts (`search-code`, `inspect-tree`), not raw grep/find.

References:
- Overlay layer + clamping: `controls/tooltip.d` (`TooltipLayerBuilder`
  :127-204, `TooltipSystem` layout :423-457, `resolveLayerSize` :811-840,
  `onWidgetReleased` :355-375).
- Full-window click catcher: `source/yvidtrim/uitree/overlays.d:324-346`.
- Helpers: `controls/common.d` (`WidgetColors`, `applyColors`, `orDefault`,
  `emitViewValueEvent`), `controls/testing.d` (`verifyAllNamed`).
- Anchors: `widget/builder.d:358-386`; visibility scopes: SKILL.md rule 4.

Deliverables (in `yguilib/source/yguilib/controls/popup_menu.d`):
1. `PopupMenuItem`, `PopupMenuStyle`, `PopupMenuBuilder`, `PopupMenu`
   handle and `PopupMenuLayerComponent` marker per the overview. Names
   derive from the root name; every widget named.
   Rows come from `PopupMenuRowsProvider : WidgetArrayProvider` on the
   panel (`WidgetBuilder.widgetArray`/`itemsCount`, `widget/builder.d:671`;
   pattern: `TabButtonsProvider`, `controls/tabcontrol.d:130-200`).
   `addWidget` builds one generic row (flex row: label `fractionWidth`,
   gap, shortcut auto size, plus a hidden separator line child);
   `updateWidgetAt` configures it from the handle's items, enabled flags
   and highlight, guarding every write with `!=` and the right
   `WidgetUpdateScope` (separator toggles = `layout`). Disabled rows use
   the disabled text color; `inputEnabled = false` is NOT used (rows must
   stay hittable so hover/clicks on them do not fall to the catcher).
   Rows and the layer use `.onMouseEnter/.onMouseLeave/.onMouseDown/
   .onMouseUp` with internal event names and a `.viewEvents` map that
   keeps them internal (phase 2 consumes them). Read
   `widget/internal/data_system.d` first: if `DataSystem` cannot handle a
   need (e.g. shrinking `itemsCount` then growing), fix it there with a
   test rather than working around it.
2. `open`/`close`/`isOpen`/`items`/`itemEnabled` pair/`itemId`/
   `itemCount`/`highlighted`/`rootWidget`. In this phase open/close only
   toggle visibility, set the anchor and the highlight; leave a clearly
   marked hook where phase 2 pushes/pops the controller. Highlight,
   enabled and `items(...)` changes only update handle state and set
   `itemsCount`/`modelChanged` on the panel's `WidgetArrayComponent`, then
   mark the panel dirty; the provider applies them in preLayout.
3. `PopupMenuSystem` (layout phase, flip + clamp), registered in
   `internal/uisystem_impl.d` next to `ButtonSystem`.
4. Add the module to `yguilib_src` in `yguilib/meson.build`.
5. Headless unittests (`makeHeadlessUiSystem`, `WidgetFixture` where
   useful; run a pipeline pass so `DataSystem` creates rows): tree shape
   and names (`verifyAllNamed`), separators not counted as activatable,
   `itemEnabled` toggling updates colors, `items(...)` replacing a longer
   list with a shorter one and back (rows reused, surplus hidden),
   open/close visibility, clamp/flip math (factor it into a pure function
   `placePopup(PointF at, SizeF panel, SizeF layer, in PopupMenuStyle)`
   and test edges: fits, overflow right, overflow bottom, larger than
   layer).

Verify: both commands from the overview must pass. Report files changed.
