# Version Info, Output Dir, Mute, Fullscreen & View Modes

## Goal
Implement the top three `TODO.md` items plus a 4-state viewport UI visibility
toggle:
1. **Version info & changelog**: SemVer + git commit hash (`-dirty` when
   modified) refreshed on every Ninja build via Meson `vcs_tag()`, exposed via
   `-V`/`--version`, shown in Help/Media Info popups, and tracked in
   `CHANGELOG.md`.
2. **Output directory CLI option (`-d`/`--output-dir`)**: Target directory for
   auto-named smart-cut exports, mutually exclusive with `-o`/`--output`, and
   validated at startup (must exist and be a directory).
3. **Sound mute (`M`)**: Instant, A/V-sync-preserving mute via
   `SDL_SetAudioStreamGain` (`0.0f` / `1.0f`), with a `Mute` transport button
   and `MUTED` HUD badge.
4. **Fullscreen toggle (`F`) & `Esc` exit**: Borderless desktop fullscreen in
   `yguilib`, with a `Full` transport button and `Esc` exiting fullscreen when
   no modal overlay is open.
5. **Viewport UI visibility cycling (`V`)**: Cycles across 4 states (`full`,
   `videoOnly`, `videoTimeTopLeft`, `videoTimeBottomRight`) while keeping all
   shortcuts and Help/Info/Export overlays working identically.

## Architectural Invariants
- Follow `codestyle.md`: 80-col lines, 2-space indent, `<= 50`-line functions,
  no `out` params, no default parameter values, no overloaded functions, no
  `get`/`set` prefixes, visibility sections `public:`/`protected:`/`private:`,
  scoped heavy `std.*` imports, explicit C `NULL` docs.
- Controller isolation (`check_boundaries.d`): `*controller*.d` must never
  import `yguilib.window` or `yguilib.app`; fullscreen goes through `UiSystem`.
- `yguilib/` independence: `yguilib/` must never depend on `yvidtrim/` or
  `guidemo/`.
- `ARCHITECTURE.md` must remain strictly under 250 lines.

## Phase Status

- [Phase 01](version-outdir-mute-fullscreen-01.md) — Pending
  Version info, `vcs_tag`, `-V`/`--version`, `CHANGELOG.md`
- [Phase 02](version-outdir-mute-fullscreen-02.md) — Pending
  `-d`/`--output-dir` CLI & `OutputPathRequest`
- [Phase 03](version-outdir-mute-fullscreen-03.md) — Pending
  `yguilib` fullscreen & `yvidtrim` SDL3 audio mute
- [Phase 04](version-outdir-mute-fullscreen-04.md) — Pending
  UI controls, `M`/`F`/`V`/`Esc`, overlays, docs, `TODO.md`
