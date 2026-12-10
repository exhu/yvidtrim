# Phase 01: rules and tooling

Context: the project is reversing its accessor naming rule. New rule:
accessors are `getXxx()` / `setXxx(v)` (booleans too: `getDirty()`); no
`@property`, except on `length`, `empty`, `front`, `capacity` (array/range
mimicry). Source code is renamed in later phases; do NOT rename it now.

Read `AGENTS.md` and `codestyle.md` first.

## Tasks
- `codestyle.md` section 2: rewrite "Getters, setters" per the rule above.
  Existing predicates (`isXxx`, `hasXxx`), actions, factories, fluent
  `with...` builders and public fields are not affected. Remove the accessor
  pair exception from "No overloaded functions". Keep the `f` prefix rule for
  backing fields, reworded if it refers to accessor method names.
- `.agents/skills/check/scripts/check_style.d`: delete `AccessorKind`,
  `accessorKindFromDecl`, `completesAccessorPair`, `FuncDecl.kind`/`paired`,
  `hasGetSetPrefix` and their unittests. Add a warning for `@property` on any
  function other than the four names above (handle `@property` on its own
  line preceding the declaration, and `override @property`). Add unittests,
  and run the script's unittests if the skill documents how.
- `.agents/skills/check/SKILL.md`: update items 8 and 15.
- `.agents/skills/gui-widget/scripts/widget_scaffold.d`: leave the emitted
  `phases()` override for phase 04 (the base method is not renamed yet).

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
