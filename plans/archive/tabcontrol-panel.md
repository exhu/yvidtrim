# TabControl Sync Decoupling & TabbedPanelBuilder

Decouple `TabControl` event handling and `TabsModel` synchronization from
controller stack order and event consumption, add optional `SwitcherModel`
selection binding, introduce `TabbedPanelStyle` and `TabbedPanelBuilder`,
and migrate `yvidtrim` and `guidemo` callers.

## Phases

| Phase | File | Status |
|-------|------|--------|
| 01 | [tabcontrol-panel-01.md](tabcontrol-panel-01.md) | done |
| 02 | [tabcontrol-panel-02.md](tabcontrol-panel-02.md) | done |
| 03 | [tabcontrol-panel-03.md](tabcontrol-panel-03.md) | done |

## Verification
```bash
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/check/scripts/check_line_length.d -f --max-lines 249 ARCHITECTURE.md
```
