# Shared popup-menu and dialog layers

Source: TODO.md item 1 (popup menus / modal dialogs share per-window layers,
`WidgetUiRole`, `UiSystem` layer accessors, yvidtrim refactor).

## Context
Every `PopupMenu` builds its own full-window backdrop
(`yguilib/controls/popup_menu.d` `PopupMenuBuilder.build`). yvidtrim builds a
dimmed backdrop per overlay (`source/yvidtrim/uitree/overlays.d`
`makeBackdrop`; Help, Info, Export). `WidgetUiRole`
(`yguilib/widget/package.d`) and `Widget.role` are declared but never read.

Decisions (agreed with the user):
- At most one popup menu is open at a time; opening one closes the other.
- Add a guidemo "Dialogs" page demonstrating nested dialogs.

## Target tree order (root children, last = topmost)
```
 ...app content... | dialogLayer | popupMenuLayer | tooltipLayer
```

## Phases
| #  | File                 | Scope                                      | Status  |
|----|----------------------|--------------------------------------------|---------|
| 01 | ui-layers-01.md      | Layer roles, builders, UiSystem accessors  | done    |
| 02 | ui-layers-02.md      | Popup menus on the shared layer            | done    |
| 03 | ui-layers-03.md      | Dialog stack + reusable dialog parts       | done    |
| 04 | ui-layers-04.md      | yvidtrim refactor                          | done    |
| 05 | ui-layers-05.md      | guidemo Dialogs page, docs, TODO           | done    |

Run each phase in a fresh subagent given only its phase file; update the
status column after each phase.

## Verification (every phase)
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
