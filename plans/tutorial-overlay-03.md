# Tutorial overlay 03: tutorial overlay

Overview: [tutorial-overlay.md](tutorial-overlay.md).

## Phase 3: tutorial overlay (yvidtrim)
**Attach ids**, in `uitree/mainview.d` and `uitree/timeline.d`: set in
`makeTransportButton` (id = `spec.name`), and on the timeline, `timecodeLabel`,
`statusZoomLabel` and `videoViewport`.

**Overlay tree**: new `uitree/tutorial.d`, built from `buildOverlays` as a child
of the dialog layer, which already gives the dimmed backdrop, modality and Esc.
- `tutorialCard`: transparent, anchored to all four edges, mouse down sends
  `overlayClose`. Touch arrives as a mouse press; confirm this in the check.
- A table of callouts: target id, text, command, arrow length, label side.
  Each one is an arrow widget (`CustomDraw`, attached to the control's edge) and
  a label attached to the arrow's end with `keepInParent`. Arrows are added
  before labels, so labels draw on top.
- `tutorialCloseHint`: "Press any key or click to close", centered at the top. It
  has the focus and the `KeyEvents.anyKey` sending `overlayClose`, so the focus
  ring surrounds this small label and not the whole window.
- Colors are `ThemeColor` roles; the arrows must be readable on the dimmed
  backdrop in all three themes.

**Callouts**: play, next frame, In, Out, loop, export, options, help, timeline,
timecode, zoom. Shortcuts come from `ui.getCommands().shortcutText(id)`, so user
key bindings are shown. Arrow lengths form a pyramid (longest in the middle,
labels extending outwards), so arrows do not cross labels at 1280 x 720. The
zoom label sits left in the status bar with a horizontal arrow.

**Help button**: optional extra header button in `DialogHeaderBuilder` and
`TextDialogBuilder` (`yguilib/controls/dialog.d`), used by `buildHelpOverlay` as
"Show tutorial" with a new `MainEvents.tutorialStart` event.

**State**: `OverlayKind.tutorial` in `model.d`.
- `controller.d`: `tutorialStart` calls `openOverlay(OverlayKind.tutorial)`; add
  the kind to `handleOverlayCancel` and to the close branch of
  `handleOverlayViewEvent`.
- `view.d`: `cardForOverlay`, the card list and focus in `syncDialogs`;
  `syncViewportUiMode` shows the bars while the tutorial is open even if `V` hid
  them. The mode itself does not change, so closing restores it.

**Tests**: Help button closes Help and opens the tutorial; key, click and Esc
each close it without running a command; every callout target exists and
resolves; hidden bars appear and hide again; all widgets are named.

## Docs
- `TODO.md`: remove both items. `CHANGELOG.md`: entries under `[Unreleased]`.
- `ARCHITECTURE.md`: mention `AttachSystem`, `anyKey` and `tutorial.d` inside
  existing lines; it has 248 of at most 250 lines.
- Mention the tutorial in `helpShortcutsText` (`uitree/overlays.d`).

## Verification
1. After each phase, with a timeout and `SDL_VIDEODRIVER=offscreen` (GL tests
   have crashed KWin on the live desktop):
   `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
2. Phase 3: run yvidtrim offscreen on a sample video and inspect screenshots at
   1280 x 720 and 800 x 480 (the transport bar wraps there), in the dark, light
   and high contrast themes. Tune arrow lengths and texts from these.
3. The user tries it on the desktop: Help, "Show tutorial", close by key, click
   and touch, and resize while it is open.

No commits without asking; never push.

Phases 1 and 2 are done: `AttachId`, `AttachedTo` and `KeyEvents.anyKey`
exist in yguilib.

## Rules for this phase
- Read `AGENTS.md` and `codestyle.md`, and use the `gui-widget` skill, before
  writing code. Keep existing comments.
- Verify with a timeout, on the offscreen video driver (GL tests have crashed
  the live desktop); do not write test output to files:
  `SDL_VIDEODRIVER=offscreen timeout 900 rdmd \
  .agents/skills/build-and-test/scripts/run_verify.d --checks`
- Do not commit or push. Report what was done, any deviation from this file,
  and the real result of the checks.
