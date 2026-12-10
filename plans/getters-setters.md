# Plan: property-style accessors -> getXxx/setXxx

TODO.md item "go back to getters and setters". Pure rename across `yguilib/`,
`source/guidemo/` and `source/yvidtrim/`; no behavior change.

## Agreed Decisions
- All accessors move: pairs, read-only getters, lone property setters, with
  or without `@property`; `@property` is dropped from them.
- Booleans use `getXxx` too (`getDirty`, `getAudioEnabled`).
- `length`, `empty`, `front`, `capacity` stay bare `@property`; `popFront`
  and `opSlice` unchanged.

## Phases

| Phase | File | Goal | Status |
|---|---|---|---|
| 01 | [getters-setters-01.md](getters-setters-01.md) | Rules and tooling | done |
| 02 | [getters-setters-02.md](getters-setters-02.md) | render, window, video, timers, utils | done |
| 03 | [getters-setters-03.md](getters-setters-03.md) | events, controller, commands, model, core | pending |
| 04 | [getters-setters-04.md](getters-setters-04.md) | widget and controls | pending |
| 05 | [getters-setters-05.md](getters-setters-05.md) | apps, docs, TODO, final sweep | pending |

## Verification Gate (Every Phase)
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
Baseline before phase 01: build and all 11 tests pass.
