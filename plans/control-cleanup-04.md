# Phase 4. `KeyEvents`: keys of a control

Paths are relative to `yguilib/source/yguilib/`. Confirm with the user that this
phase is still wanted.

## Why

`TabControlKeySystem` (Ctrl+Tab) and `ScrollableTextBoxKeySystem` do the same:
find the control that a key belongs to, inside the current modal scope, and act.

| Step                | Tabs                    | Scrollable text box        |
|---------------------|-------------------------|----------------------------|
| Focus inside it     | bubble pass             | capture pass, before app   |
|                     |                         | shortcuts such as `j`      |
| No focus inside     | bubble pass             | bubble pass                |
| Then prefer         | topmost visible, last   | last used, topmost         |
|                     | registered              | visible, last registered   |
| Key repeat          | consumed, does nothing  | acts                       |
| Viewport captured   | ignored                 | not checked                |

`CommandKeySystem` is no replacement: a command has one global handler, while
these keys go to one of several controls.

## Component (`widgets/input_comp.d`)

```d
/// Turns keys into view events for a control.
final class KeyEvents : WidgetComponent {
  /// Key and the view event it sends, without payload.
  static struct Binding {
    KeyChord chord;
    EventId event;
    /// False: a repeated key is consumed without an event.
    bool repeats;
  }
  Binding[] bindings;
  /// Takes the keys before controllers while the focus is inside.
  bool capturesFocused;
  /// Gets the keys while no other control claims them.
  bool worksUnfocused;
  /// Preferred over other unfocused controls; kept by the view.
  bool isPreferred;
  /// False: ignored, keys are not consumed.
  bool isActive = true;
  /// Widget that sends the event (null = the owner of the component).
  Widget target;
}
```

`target` exists for tabs: the keys work with the focus anywhere in `keyScope`
(the whole `TabbedPanel`), but the event must come from the tab control root.

## System (`widgets/internal/key_events_system.d`, `KeyEventsSystem`)

- Capture pass: from the focused widget upwards within the scope root, the first
  `KeyEvents` with `capturesFocused` and a matching key.
- Bubble pass: the same walk without `capturesFocused`, then unfocused ones:
  preferred, then topmost visible.
- Scope: `scopeRootFromRoot(ctx.root)`; nothing with a hidden root.
- Skip a widget that is released, hidden or disabled, and one with `isActive`
  false. Do nothing while a viewport is captured (new for the text box).
- Send with `passViewEvent` and consume the key.
- Capture order matters: after the open popup menu (-200) and Tab focus keys
  (-100), before `CommandKeySystem` (100), like the systems it replaces.
- Both old systems end with "any registered control, visible or not in
  `visibleWidgets`". That covers controls scrolled out of view. Drop it unless a
  test shows that it is needed, and tell the user.

## Tabs

- `TabControlBuilder` puts `KeyEvents` on `keyScope`, or on the root without
  one, with Ctrl+Tab and Ctrl+Shift+Tab. If the widget already has a
  `KeyEvents`, append: assert that all bindings have the same `target`.
- `isActive` = more than one tab, kept by the view in `syncTabsCount`.
- The controller handles the two events: `cycleTab`, then the tab-switch event.
- Delete `TabControlKeySystem`, `tabControlSyncSystem`, `findCtrlTabTarget`,
  `findCtrlTabByFocus`, `isCtrlTabEligible`.

## A change in timing

The key now queues a view event; before, the tab switched inside `handleEvent`.
It is still handled in the same loop run, but tests that check the model right
after `handleEvent` need to deliver the event first. Affected:
`source/guidemo/controller.d`, `source/yvidtrim/controller.d` (options dialog),
`controls/tabbed_panel.d`, `controls/tabcontrol.d`.

## Tests

- System: focus inside, nested controls, modal scope, hidden, disabled,
  inactive, repeat, captured viewport, unfocused preference, no match.
- Loop: Ctrl+Tab switches the page once and sends one event.
- Closed options dialog does not take Ctrl+Tab (existing yvidtrim test).
- By hand: header tabs of guidemo, tabs in a dialog, options of yvidtrim.
