# Plan: reusable debug-draw toggle and screenshot controllers (TODO.md item 1)

## Context
guidemo has its own debug-draw cycling (F1) and screenshot saving (F12). Both
live in `DemoController` (`source/guidemo/controller.d`), plus code in
`DemoView.updateDebugDraw` (`view.d`) and `syncPageDebugDraw` (`common.d`, which
every page controller calls). The yvidtrim app has neither feature. The first
TODO.md item asks to move both into two separate `yguilib.utils` modules, each
built through a controller builder:
- Debug draw: Alt+F12 by default, with optional multiple root targets.
- Screenshot: F12 by default, saved to the current directory by default.

Decisions so far:
- guidemo switches to the library default, Alt+F12.
- The yvidtrim app gets both controllers with their defaults.

## Phases
| # | File | Scope | Status |
|---|------|-------|--------|
| 01 | [debugdraw-screenshot-01.md](debugdraw-screenshot-01.md) | KeyShortcut + ScreenshotController | done |
| 02 | [debugdraw-screenshot-02.md](debugdraw-screenshot-02.md) | DebugDrawController | done |
| 03 | [debugdraw-screenshot-03.md](debugdraw-screenshot-03.md) | guidemo migration, yvidtrim wiring, docs, TODO | done |

## Constraints to respect
- Follow `codestyle.md`:
  - No default params and no overloads.
  - Use `@disable this()` with a ctor that takes the builder by `ref`.
  - Add a null-asserting `invariant`.
  - Max 80 columns.
  - Order sections public, then protected, then private.
- Do not add `package.d` for `utils` and do not use `public import`.
- The utils modules must not import `yguilib.app` or `yguilib.window`. They
  only reach the window through `UiSystem.mainWindow`.
- In GL tests, add the `scope(exit)` that ends render targets.

## Verification
- After each phase, run
  `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`. It must
  pass the static checks and the build, and all meson tests with a timeout.
- Smoke test guidemo: `run_verify.d --run guidemo` with
  `SDL_LOGGING=app=trace`.
  - Alt+F12 should cycle off, all, all+hidden, page, page+hidden.
  - The footer label should update.
  - The page overlay should follow page switches (Tab).
  - F12 should write `screenshot-*.png` to the current directory.
  - Plain F12 must not toggle debug draw.
- Smoke test yvidtrim: `run_verify.d --run yvidtrim -- <video>`. Check that
  Alt+F12 shows the overlays and that F12 saves a PNG.
