# yvidtrim 7-Phase Implementation Plan

Implements `yvidtrim`, a frame-accurate, keyboard-driven video/audio
trimmer in D targeting lossless smart cuts, per
[yvidtrim-detailed-plan.md](../documentation/yvidtrim-detailed-plan.md).

## Phase Status

| Phase | Scope | Status | File |
| :--- | :--- | :--- | :--- |
| 1 | `yguilib` Extensions | pending | [01](yvidtrim-impl-01.md) |
| 2 | Private C Wrappers & D Bindings | pending | [02](yvidtrim-impl-02.md) |
| 3 | Media Probe & Audio Master Clock | pending | [03](yvidtrim-impl-03.md) |
| 4 | Threaded Player & J-K-L Shuttle | pending | [04](yvidtrim-impl-04.md) |
| 5 | Smart Cut Planner & Async Runner | pending | [05](yvidtrim-impl-05.md) |
| 6 | Main UI, Timeline & Shortcuts | pending | [06](yvidtrim-impl-06.md) |
| 7 | Overlays, Docs & Verification | pending | [07](yvidtrim-impl-07.md) |

## Verification Gate (Per Phase)

Every phase must pass:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
(Add `--reconfigure` on `meson.build` edits, `--audit-widgets` on UI phases.)
