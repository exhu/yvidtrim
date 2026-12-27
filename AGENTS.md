# Agent Guidelines for yvidtrim

Video trimming tool in D; external C/C++ libraries go through private C
wrappers. Three code trees: `source/yvidtrim/` (the app), `source/guidemo/`
(GUI showcase and testbed), and `yguilib/` (GUI library).

## Build & Test
DUB + `ldc2` for all D code (`_build/`); Meson + Ninja only for C wrapper
libraries (`_clibs/`), invoked automatically by DUB `preGenerateCommands`.
```bash
dub build --compiler=ldc2                           # builds _build/yvidtrim
dub build :guidemo --compiler=ldc2                  # builds _build/guidemo
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
- Tests run via `dub test --compiler=ldc2` (D) and `meson test -C _clibs` (C),
  no ad-hoc `ldc2 -unittest`. DUB supplies `-main` automatically; never define
  `version (unittest) void main()` in any module.
- Prefer `rdmd .agents/skills/build-and-test/scripts/run_verify.d`
  (`--checks` for static checks + C/D build + all tests; `--run <target> --
  <args>` for smoke-testing built `_build/<target>` binaries) over raw
  chained build/test commands.
- Always use a timeout and never tee test output to files: an assert in
  `scope(exit)` during unwinding can loop forever (100% CPU, fills `/tmp`).
  In GL tests, put `while (r.inTarget()) r.endTarget();` in a `scope(exit)`
  declared after the `destroy()` ones.

## Architecture Rules
- **No direct C/C++ in D**: never import C headers or auto-bind. Use the
  `wrap-c-lib` skill to add or change C wrappers and their D bindings.
- **GLES**: from D only via `glad2.gles2` (`subprojects/glad2gles31[d]/`).
- **Independence**: `yguilib/` must not depend on `source/yvidtrim/`,
  `source/guidemo/`, or `yvidtrim-clibs/`.
- **Widget components & systems**: `yguilib`-provided widget components
  live in `yguilib/source/yguilib/widgets/` as built-in fields on
  `WidgetComponents`, and their `WidgetSystem`s live in
  `yguilib/source/yguilib/widgets/internal/`. They are for generic behaviors;
  a specific control (e.g. checkbox) is a composite built from them, without
  its own component or system. `yguilib/source/yguilib/controls/`
  holds high-level builders and composite controls (`yguilib.widgets` must not
  import `yguilib.controls`). `CustomDraw` and custom components
  (`WidgetComponents.set`/`get`/`has`) are for user/application extensions,
  not `yguilib`-provided widgets. Shared code needed across `yguilib`
  packages goes in `yguilib.common` (public API) or `yguilib.internal.common`
  (internal-only) rather than being duplicated. The exception is built-in
  widget look (colors, sizes, radii, paddings, `*Style` structs): it lives
  in `yguilib.style`, not in `yguilib.common` or per module. Colors are
  `ThemeColor`s (`yguilib.theme`) looked up when painted: use a `ColorRole`,
  `fromPair(dark, light)` for a one-off color (`light` serves both light
  themes), and a plain `ColorF` only for what must look the same in all themes
  (e.g. over the video). `CustomDraw`
  resolves with `ui.getTheme().colorFrom(...)`; never copy a resolved color
  into a widget. Raised and sunken faces set `Background.relief`, which only
  the painter turns into shading (`ControlLook.relief`; `flat` ignores it).
- **Observed UI state**: changing UI-related state that others monitor by
  pulling lives in a `VersionedModel` (`yguilib.model`) registered in
  `ModelStore` (`yguilib.model_store`); no hand-rolled revision counters.
  Writers hold `ModelHandle!T` and read-only views hold `ModelReader!T`.
  Setters skip `edit()`/`commit()` when the value is unchanged. Shared models
  are changed in event handlers, `Controller.onModelsChanged()`, and timers,
  never in Phase 3 view callbacks (`ModelStore` debug-asserts against
  registered model commits during presentation). `ModelStore` converges dirty
  slots in bounded passes (max 4) and selectively wakes only subscribed
  controllers, systems, and views. A view may change in its `update()` only a
  model private to it (display state that nothing else reads). One-time
  requests in a model (scroll to X, items inserted) are numbered: each view
  remembers the last one it applied and never clears them (see
  `VirtListModel`).
- **Threads**: GUI and graphics API on main thread only; cross-thread
  communication only via `sendAppEvent`.
- **Pointer motion**: never coalesce `mouseMotion` events; hit-test every
  waypoint in FIFO order. Hover-animated controls latch sub-frame
  `mouseEnter`+`mouseLeave` pulses without rendering per packet.
- **ARCHITECTURE.md** (modules, invariants, data flow): update it when
  adding modules or changing structure/data flow; keep under 300 lines.

## Code Style
Read `codestyle.md` before writing code; follow it and `.editorconfig`.
Keep existing comments and docstrings.

## Skills & Tooling
- Skill helper scripts: D + stdlib, run with `rdmd .agents/skills/.../x.d`,
  invoked directly (one script call per `run_command` — no shell `for` loops,
  `&&`/`;` chains, `echo`/`awk`/`wc`/`sed`/`grep` wrappers, raw `find`/`ls`
  instead of `inspect-tree`, raw `grep`/`rg` instead of `search-code`, or
  `rm` on scratch files); extend the script if a flag or batch mode is
  missing.
- No inline `python3 -c`/`perl -e` to edit or inspect files; use file tools
  or a D skill script.

## Docs
Markdown: ASCII diagrams, 80-col lines where possible.

## Logs
std.logger goes to SDL; enable with e.g.
`SDL_LOGGING=app=trace ./_build/yvidtrim`.

## Planning
- Use the `planning` skill to write or run plans in `plans/`, and when the
  prompt references a TODO.md item.
- Do not read `plans/archive/` unless the user asks for it.
