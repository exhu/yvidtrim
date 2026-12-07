# Plan: `yguilib` Simplification, Structure & Deduplication

Source review: `documentation/yguilib-simplification-review.md`.

## Agreed Decisions
- Move `controls/hover_button_system.d` into `source/guidemo/` as a
  custom-system showcase; promote `ButtonComponent` to a built-in
  `WidgetComponents` field.
- Keep explicit `yguilib.widget.*_comp` imports (no `public import`, no
  `alias` re-exports in `controls/`).
- Unify `controls/text_edit.d` and `controls/text_input.d` into one
  `TextInputBuilder` (clipboard shortcuts in `TextEditSystem`,
  `.contextMenu(bool)`, delete `controls/text_edit.d` and
  `widget/internal/text_input_key_system.d`).
- Standardize `widget/*_components.d` filenames to `widget/*_comp.d` (keep
  `controls/` filenames as-is).
- Include `UiSystem`/`WidgetSystemHost` sub-interface collapse,
  `CommandRegistry` `final class`, `WidgetBuilder.component!C`, and `KeyChord`
  unification; keep `Canvas.drawImage*` as-is (`codestyle.md` forbids default
  params and overloads, and `(srcPx, dest)` follows HTML Canvas).
- Remove verified dead symbols, but **keep** `VideoFrame` DMA-BUF fields and
  `VideoTransport`.

## Review Notes (2026-12-07)
- `VideoTransport` moved to `source/guidemo/pages/video_transport.d` after
  this plan was written; phase 02 adjusted accordingly.
- Line numbers in phase files may have drifted: locate symbols by name and
  re-verify "dead" symbols with `search-code` before deleting them.

## Phases

| Phase | File | Goal | Status |
|---|---|---|---|
| 01 | [yguilib-simplify-01.md](yguilib-simplify-01.md) | Dead code, visibility, render internal dedup, test host & build cleanup | done |
| 02 | [yguilib-simplify-02.md](yguilib-simplify-02.md) | Tiny module merges & internal module relocation | pending |
| 03 | [yguilib-simplify-03.md](yguilib-simplify-03.md) | Standardize `widget/*_comp.d` names & axis geometry dedup | pending |
| 04 | [yguilib-simplify-04.md](yguilib-simplify-04.md) | Core API cleanup (`UiSystem`, `CommandRegistry`, `Controller`, `KeyChord`) | pending |
| 05 | [yguilib-simplify-05.md](yguilib-simplify-05.md) | Button stack refactor & `hover_button_system.d` to `guidemo` | pending |
| 06 | [yguilib-simplify-06.md](yguilib-simplify-06.md) | Unify `TextEdit`/`TextInput`, `WidgetBuilder` & control registration | pending |
| 07 | [yguilib-simplify-07.md](yguilib-simplify-07.md) | Update `ARCHITECTURE.md`, skills, `TODO.md` & full verification | pending |

## Verification Gate (Every Phase)
Run at the end of every phase:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
