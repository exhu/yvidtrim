# Phase 02: render, window, video, timers, utils

## Scope
Accessors declared in `yguilib/source/yguilib/render/` (canvas, font, ...),
`window.d`, `video/`, `timers.d`, `utils/`. Interfaces elsewhere that
forward the same names (e.g. `fullscreen`, `clipboardText` on `UiSystem`)
move together with them.

## Rules (all rename phases)
Read `AGENTS.md` and `codestyle.md` (section 2) first.
- New rule: accessors are `getXxx()` / `setXxx(v)`, booleans too
  (`getDirty`). Drop `@property` from them. `length`, `empty`, `front`,
  `capacity` stay bare `@property`; `popFront`, `opSlice` unchanged.
- Getter: no arguments, returns state or a derived value, no side effects
  (marked `@property` or not). Setter: `void`, one argument, assigns the
  named state (lone setters too, e.g. `fullscreen(bool)`).
- Not renamed: `isXxx`/`hasXxx` predicates, actions and factories (`build`,
  `scale(factor)`, `rotate`, `clip`, `fill`, `push`, `selectIndex`),
  `...From...`/`...With...`, fluent `with...` builders, operators, public
  fields. `f`-prefixed backing fields keep their names.
- Pure rename, no behavior change. Keep comments and docstrings (update names
  mentioned in them). Lines <= 80 columns.

## Method
- First list the accessors in scope as an old -> new table; unmarked getters
  cannot be found by grepping `@property` alone.
- Rename declarations AND all call sites tree-wide (`yguilib/`, `source/`,
  tests, benchmarks).
- `rdmd .agents/skills/rename/scripts/rename.d symbol` (dry run first) only
  for distinctive names: it matches text, not semantics, and does not add
  `()` or turn `x.name = v` into `x.setName(v)`. For common names (`size`,
  `window`, `parent`, `model`, `rate`) rename the declaration and fix call
  sites from compiler errors.
- Watch for silent cases: a bare name now resolving to another symbol,
  `__traits(compiles)`/template checks, `&obj.name` delegates.
- Do not commit.

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes and
the benchmarks still compile (see the `build-and-test` skill, `--bench`).
Report the old -> new table and anything left unrenamed on purpose.
