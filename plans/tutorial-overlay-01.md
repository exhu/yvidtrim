# Tutorial overlay 01: attachment components

Overview: [tutorial-overlay.md](tutorial-overlay.md).

## Phase 1: attachment components (yguilib)
**Components**, in `yguilib/source/yguilib/widgets/layout_comp.d`, as built-in
fields `attachId` and `attachedTo` of `WidgetComponents` (`widget.d`):
- `AttachId`: `string name`.
- `AttachedTo`:
  - `string target`: the `AttachId` name.
  - `PointF pivot = (0.5, 0.5)`: point of this widget, 0..1.
  - `PointF targetPoint = (0.5, 0.5)`: point of the target it is put on.
  - `bool keepInParent`: shifts the widget to stay in its parent's content
    area, so that labels are not cut off in small windows.
  - internal `isResolved`, written by the system.
- `WidgetBuilder.attachId(name)` and `.attachedTo(target, pivot, targetPoint)`
  in `builder.d`.

**System**: new `widgets/internal/attach_system.d`, registered in
`internal/uisystem_impl.d`. It runs in `SystemPhase.layout` at priority 30, after
layout (0), virtual lists (5), scrolling (10) and tooltips (20).
- Finds targets in `ctx.unclippedWidgets` (so only visible ones); the first
  match wins. Returns at once if nothing is attached.
- Computes absolute positions by summing `rect` up the parents: the `absRect`
  values in `ctx` predate this layout.
- Sets only `rect.x` and `rect.y`. Works in tree order, so a widget may attach to
  an earlier attached one (the label to its arrow).
- Target missing or hidden: `isResolved = false`, and the clipped pass of
  `collect_visible.d` skips the subtree, so it is neither painted nor hit.
  `visible` stays under the application's control.

**Out of flow**: attached widgets take no space in the parent, like `Anchor`
ones. Replace the `components.anchor is null` / `!is null` flow checks with one
helper `isOutOfFlow(w)`, in `layout_system.d` (`collectVisibleFlexChildren`),
`layout_content_size.d`, `scroll_system.d` and `virtlist_system.d`.

**Update checker**: add `attachId` and `attachedTo` to the layout groups in
`update_checker.d` (`groupNames`, `layoutGroupCount`, `autoSizeTextGroup`),
leaving `isResolved` out of the hash.

**Tests**: pivots at center and corners, `targetPoint`, nested offset parents,
scrolled target, chained attachment, hidden then shown target, `keepInParent`,
no flex space taken, target moved by a window resize.

## Rules for this phase
- Read `AGENTS.md` and `codestyle.md`, and use the `gui-widget` skill, before
  writing code. Keep existing comments.
- Verify with a timeout, on the offscreen video driver (GL tests have crashed
  the live desktop); do not write test output to files:
  `SDL_VIDEODRIVER=offscreen timeout 900 rdmd \
  .agents/skills/build-and-test/scripts/run_verify.d --checks`
- Do not commit or push. Report what was done, any deviation from this file,
  and the real result of the checks.
