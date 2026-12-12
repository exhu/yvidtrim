# Input Modes on Top of `CommandRegistry`

Implement input modes (`normal`, `widgetFocus`, `modalDialog`,
`capturedViewport`), an input context stack with per-context command bindings
(replacing `getModalActive`, `Controller.getInputUnderModal`, and
`KeyBinding.underModal`), persistent captured viewport mode, SDL3 gamepad
wrapper + mouse/gamepad command bindings, user-rebindable keys with JSON
override serialization, and a game-like `guidemo` showcase page.

## Phases

| Phase | File | Goal | Status |
| --- | --- | --- | --- |
| 01 | [input-modes-01.md](input-modes-01.md) | Input context stack, `InputMode`, scoped `KeyBinding`, `CommandKeySystem` | Done |
| 02 | [input-modes-02.md](input-modes-02.md) | Migrate dialogs, screenshot, debugdraw; remove legacy modal flags | Done |
| 03 | [input-modes-03.md](input-modes-03.md) | Persistent captured viewport mode (`ViewportCapture`, `InputSystem`, `FocusSystem`) | Done |
| 04 | [input-modes-04.md](input-modes-04.md) | SDL3 gamepad C wrapper, D bindings, and `AppEvent` gamepad events | Done |
| 05 | [input-modes-05.md](input-modes-05.md) | Mouse and gamepad command bindings (`InputTrigger`, `InputBinding`) | Done |
| 06 | [input-modes-06.md](input-modes-06.md) | User-rebindable keys (`CommandBindingsModel`) & JSON override serialization | Done |
| 07 | [input-modes-07.md](input-modes-07.md) | Game-like `guidemo` Page 16, `ARCHITECTURE.md`, `TODO.md` cleanup | Done |

## Verification

Every phase must pass:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
