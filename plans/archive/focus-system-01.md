# Phase 01: core FocusSystem + explicit focus API (yguilib)

Overview: [focus-system.md](focus-system.md). Read `AGENTS.md` and
`codestyle.md` first.

## Background
- `yguilib/source/yguilib/widget/internal/focus_system.d`: a `FocusSystem`
  stub (event phase, `focusSystemPriority = -100`, before InputSystem).
- `yguilib/source/yguilib/widget/input_components.d`: the `Focus` component
  (`focused`, `skip`, `focusRoot`, `modalRoot`, `focusGroupName`).
- `yguilib/source/yguilib/widget/builder.d`: `focus(bool)`,
  `focusSkip(bool)`, `focusRoot(bool)`, `ensureFocus()`.
- `yguilib/source/yguilib/uisystem.d`: `FocusControl { popFocusRoot;
  pushFocusRoot }`, mixed into `UiSystem`. `WidgetSystemHost`
  (`widget/system.d`) is `EventControl, TimerControl, UiRegistry`.
- `yguilib/source/yguilib/internal/uisystem_impl.d`: registers
  `FocusSystem`; push/pop are TODO stubs.
- Mock hosts that implement these interfaces: `controls/testing.d` and
  `source/guidemo/hover_button.d` (around line 688). Find any others with
  the `search-code` skill.
- Event order: user controllers handle events first, then
  `UiSystemController` → `WidgetSystemPipeline` (FocusSystem -100, then
  InputSystem 0, then ButtonSystem). `KeyShortcut.matches` is in
  `events/keyboard.d` (ignores repeats, so Tab repeat needs its own check
  on `keyData.key/scancode/mod`).
- `InputSystem` (`widget/internal/input_system.d`) sends `MouseEvent` names
  as view events through `ViewComponent` rename → `sendAppEvent`. Use the
  same mechanism for focusIn/focusOut.
- `VisibleWidgets` (`widget/visible.d`): pre-order list with `absRect`,
  `clipRect`, `containsPoint`.

## Semantics to implement
- **Focusable**: has `Focus`, `!skip`, not released, effectively visible
  (self and all ancestors visible), `inputEnabled`.
- **Scope**: the last active `modalRoot` widget in pre-order (active means
  effectively visible and `inputEnabled`); else the window root. Only
  widgets inside the scope count. Showing or hiding a modal widget switches
  the scope. There is no imperative stack.
- **Groups**: the scope root is an implicit group. Each `focusRoot` widget
  starts a group. A widget belongs to its nearest `focusRoot`
  ancestor-or-self within the scope. Members are in pre-order. Empty groups
  are skipped. If a group root is hidden or disabled, its whole subtree is
  skipped, including nested groups (`inputEnabled` does not propagate to
  children by itself).
- **Tab / Shift+Tab** (key repeats allowed, no other modifiers): next/prev
  member of the current group, wrapping. With no focus: the widget marked
  `Focus.focused` in scope, else the first member of the first group.
  Consumed.
- **F6 / Shift+F6**: next/prev non-empty group, wrapping. The target group
  gets its last focused member back (remembered per group root widget),
  else its first member. Consumed.
- **Mouse**: on `mouseButtonDown`, take the topmost hit widget in
  `ctx.visibleWidgets` (handleInput widgets, same rule as InputSystem).
  Focus its nearest focusable ancestor-or-self in scope. If there is none,
  keep the current focus. Not consumed. Ignore `mouseMotion` entirely.
- **Invalidation**: on events and in `preLayout` (add the phase), if the
  focused widget is no longer focusable or out of scope, clear focus (send
  focusOut). `onWidgetReleased` clears focus and group memory for that
  widget.
- **Notification**: keep `Focus.focused` flags in sync. Send the new
  `Focus.focusIn` / `Focus.focusOut` view event names (empty = none). Call
  `update(WidgetUpdateScope.visuals)` on the old and new widgets.
- **Focus-visible flag**: `bool focusVisible()` on FocusSystem. True after
  keyboard or API focus, false after mouse focus. Phase 02 draws the ring
  from it.

## Tasks
1. `input_components.d`: add `string focusIn; string focusOut;` to `Focus`
   and document the group/scope semantics on the fields.
2. `uisystem.d`: in `FocusControl`, remove `pushFocusRoot`/`popFocusRoot`
   and add:
   - `void focusWidget(Widget w)` (w must be focusable; otherwise no-op
     with a trace log);
   - `bool focusGroupWithName(string name)` (focuses that group's remembered
     or first member; false if not found or empty);
   - `Widget focusedWidget()` (documented: null when none);
   - `void clearFocus()`.

   Make `WidgetSystemHost` also extend `FocusControl` (check the import
   cycle; move `FocusControl` into `widget/system.d` if needed, keeping
   `UiSystem` extending it). Remove the push/pop stubs everywhere and
   implement the new methods in all mock hosts.
3. `focus_system.d`:
   - Pure traversal helpers that are testable without a UiSystem: scope
     root, group list, members of a group, next/prev.
   - Handlers for events and API, kept small (functions under ~50 lines).
   - Store the last `ctx.root` so the API can work outside events.
4. `uisystem_impl.d`: keep a reference to the registered `FocusSystem` and
   delegate the `FocusControl` methods to it.
5. `builder.d`: add `focusGroupName(string)`, `focusModalRoot(bool)`,
   `onFocusIn(string)`, `onFocusOut(string)` (fill the `Focus` fields via
   `ensureFocus()`), and extend the builder unittest.
6. Tests in `focus_system.d` (already part of `yguilib_test`; use a headless
   UiSystem or `widget/test_fixture.d` `WidgetFixture`):
   - nested groups;
   - skip, hidden and disabled widgets;
   - wrap in both directions;
   - F6 with memory;
   - initial `focused`;
   - modal scope (showing or hiding a `modalRoot` switches the scope; a
     disabled `modalRoot` is inactive);
   - a hidden or disabled group root skips its subtree;
   - mouse focus via an ancestor, and a click on nothing focusable keeps
     focus;
   - `focusGroupWithName` with a known and an unknown name;
   - release and disable clearing focus;
   - focusIn/focusOut events sent;
   - focusVisible after keyboard vs mouse.

## Constraints
- `codestyle.md`:
  - no overloads, no default params, no out params;
  - documented nulls, `invariant` blocks;
  - 80 columns;
  - public, then protected, then private.
- Internal modules use `package(yguilib):`. No `public import`.
- Hot event path: no per-event GC allocations. Reuse buffers
  (`yguilib.allochelpers`) for the group and member lists.

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
