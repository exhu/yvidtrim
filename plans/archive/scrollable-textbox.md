# Extract ScrollableTextBox Composite Control to `yguilib`

## Goal
Extract the scrollable multiline text box used by `yvidtrim`'s Help and Media
Information overlays into a reusable Tier-2 composite widget in
`yguilib/source/yguilib/controls/scrollable_textbox.d`, add keyboard (`j`/`k`,
`Down`/`Up`, `PageDown`/`PageUp`, `Ctrl+Home`/`Ctrl+End`) and mouse wheel
scrolling, migrate `yvidtrim` to use it, update `ARCHITECTURE.md`, and remove
the completed item from `TODO.md`.

## Phases
- [x] Phase 1: [scrollable-textbox-01.md](scrollable-textbox-01.md) —
  Reusable `ScrollableTextBox` composite control in `yguilib` and Meson build
  integration.
- [x] Phase 2: [scrollable-textbox-02.md](scrollable-textbox-02.md) —
  Migrate `yvidtrim` Help/Info overlays, update `ARCHITECTURE.md` and
  `TODO.md`, and run full verification.

## Verification
Run after each phase:
```bash
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
