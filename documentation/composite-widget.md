# Checkbox as a sample composite widget
Is built as a widget tree with ViewComponent, checkbox drawing, focus, touch area, label.
Needs model to read, user named top event. Top event must be triggered by touch area or keys.

- View (touch area, keys, focus): ViewComponent with declared events, models accepted; ViewArguments -- user passed arguments: model reference, event names
-- Container (horizontal layout)
--- check image
--- label
-- tap area (may be larger than the visible container) -- custom ontouch event
that must be translated to user event of the view root


Each Widget has a reference to parent view, so events reach the controllers that
can check if they should handle that widget's event.

# How the current yguilib compares

Based on reading the code on 2026-12-24. Paths are relative to
`yguilib/source/yguilib/`. Code marked "proposed" does not exist yet.

**Short answer.** The tree, view boundary, event renaming, parent-view links
and mouse focus already follow this design. The checkbox does not use them: it
is one widget whose behavior, drawing and size are built into the library.
`CheckboxSystem` exists because a plain widget tree could not express:

1. a *click* (press and release on the same widget, primary button only);
2. a key press delivered to the focused widget as a view event;
3. a model reference that keeps the view's children up to date.

All three now exist (steps 1, 2 and 4 of the plan), and so does an enabled
state inherited from ancestors (step 3) and a shared pressed state (step 5).
What remains is the switch itself (step 6), after which `CheckboxComponent` and
`CheckboxSystem` can go.

## The checkbox today

```
Widget "checkbox"    handleInput, Focus, Size (padding), TextLabel,
                     CheckboxComponent (style, checked, isPressed,
                                        actionEvent or command)
  no children, no ViewComponent
```

| Part               | Where                                           |
|--------------------|-------------------------------------------------|
| Construction       | `controls/checkbox.d` `CheckboxBuilder`         |
| State, command     | `widgets/checkbox_comp.d`                       |
| Mouse, keys, sync  | `widgets/internal/checkbox_system.d`            |
| Box, mark, caption | `drawCheckbox` in `internal/widget_painter.d`   |
| Box + gap size     | `calcContentSize` in                            |
|                    | `internal/layout_content_size.d`                |
| Registration       | field in `WidgetComponents`, `UiSystemImpl`     |

Box and label are not widgets, so the painter and the layout code each repeat
the "box + gap + text" arithmetic that a flex row would do.

## Design against library

| Design item            | Status  | In the library                        |
|------------------------|---------|---------------------------------------|
| Widget tree            | yes     | `Widget`, `WidgetBuilder`             |
| View root              | yes     | `ViewComponent`                       |
| Reference to parent    | yes     | `Widget.getParentView()`, cached      |
| view                   |         |                                       |
| Child event -> user    | yes     | `ViewComponent.renameIds`, applied by |
| event                  |         | `passViewEvent`                       |
| Controller checks the  | yes     | `event.view.viewWidget`, `WidgetView` |
| widget                 |         | registration                          |
| Horizontal container   | yes     | `FlexContainer`, `.flexRow()`         |
| Label                  | yes     | `TextLabel`                           |
| Check image            | yes     | `Background` + `Border` +             |
|                        |         | `IconComponent`                       |
| Focus on the root      | yes     | `Focus`; a press on a child focuses   |
|                        |         | its nearest focusable ancestor        |
| Larger tap area        | partly  | anchored child, see below             |
| Touch triggers event   | yes     | `MouseEvent.click`                    |
| Keys trigger event     | yes     | `KeyboardEvent.activate`              |
| Declared events        | yes     | `ViewComponent.declaredEvents`        |
| Declared models        | yes     | `declaredModels`, `ModelRegistry`     |
| `ViewArguments`        | yes     | checked in `WidgetBuilder.build()`    |

Existing composites are close to the design: `TabControl`, `TextInput` and
`ComboBox` have a `ViewComponent` root, a tracked model and a registered
`WidgetView` + controller pair. `ComboBox` still draws its arrow in the painter.

## What already works

**Event translation.** A child's event climbs through `getParentView()`. Each
view with a matching entry in `renameIds` replaces the id and sets `viewWidget`
to itself; a null target drops the event. The controller receives the user's
event id and the view root, as the design asks.

**Tap area.** An invisible child with `handleInput` and an `Anchor` with
negative insets can extend past the root:

- Hit-testing uses the child's own rect, so the parent does not limit it.
- Anchored children do not affect the root's automatic size.
- Limits: an ancestor with `clipChildren` cuts it off, a widget drawn later
  wins where they overlap, and it is not drawn or hit if the root is culled.

It does not work with today's checkbox: `CheckboxSystem` needs the hit widget
itself to carry `CheckboxComponent`, so a child would swallow the press.

## Why the checkbox needs a component and a system

Each row is a job `CheckboxSystem` or the component does because no general
mechanism does it.

| Job                       | Why a tree with `ViewComponent` cannot      |
|---------------------------|---------------------------------------------|
| Click                     | `mouseUp` is sent even when released        |
|                           | outside (`inside` = false), and for any     |
|                           | button. Renaming cannot test the payload.   |
| Enter/Space               | Nothing turns a key into a view event for   |
|                           | the focused widget. `ButtonSystem`,         |
|                           | `CheckboxSystem` and the text systems each  |
|                           | ask for the focused widget themselves.      |
| Pressed look, drag-off    | No shared pressed state; `PressTracker` is  |
|                           | a private field of each system.             |
| `checked` from a command  | A view cannot name a model to watch, so     |
|                           | the system polls `commandTracker`.          |
| Disabled look             | Was: `inputEnabled` not inherited for the   |
|                           | pointer. Now it is (step 3).                |
| Where to keep `checked`   | Without a model it needs a field somewhere, |
|                           | hence the component.                        |

So the component mostly makes up for missing general features. The parts that
really belong to a checkbox are its style and "show the mark when checked".

`WidgetView` + controller is the existing way to add such logic, as `ComboBox`
does. It needs a name, startup registration and a widget-to-state map, but no
second mechanism, so the new checkbox uses it (step 4).

Costs of the current approach:

- `CheckboxSystem` repeats the press and key logic of `ButtonSystem`, and they
  have drifted: a button accepts Space only after keyboard focus, a checkbox
  also after a mouse click.
- The look is fixed in the painter. A switch or radio button needs a new
  component, system, painter branch and size branch.
- With `action()` there is no model reference. The app handles the event,
  changes its model and calls `setCheckboxChecked` itself.

## What is missing

### 1. Click event (done)

Add `EventId click` to `MouseEvent`, sent by `InputSystem` when the primary
button is released over the widget that was pressed. `InputSystem` already
remembers the pressed widget (`pressedWidgets`), but `inside` is not enough: it
checks only the widget's own rect and clip, not whether another widget covers
it. `click` must require the pressed widget to be the topmost hit on release,
as `CheckboxSystem` does now.

No separate "mouse up away" or "drag away" events are needed:

| Event         | Already available as                                    |
|---------------|---------------------------------------------------------|
| Released away | `mouseUp` with `inside` = false                         |
| Dragged away  | `mouseDrag` with `inside` = false, or `mouseLeave`,     |
|               | which is also sent while the button is held             |

With them, each control would still have to combine down, away, back and up
into a press by itself. That is what `click` and the pressed state (3) avoid.

### 2. Keys as view events (done)

Give `KeyboardEvent` an `activate` id and one system that, for the focused
widget, turns Enter/Space into that event. Tap area and keys can then use the
same id, and the root renames it once. This also gives all controls one Space
rule, the one buttons use (see step 2 of the plan).

### 3. Pressed state (done)

Needed only for the pressed look; `click` and `activate` are enough to toggle.
Visuals must know that the view is pressed, by mouse or key. Keep it in one
place, an optional `PressState` component on the view root (see step 5 of the
plan), set by the systems above:

- True while the pointer is held over the pressed widget, or an activation key
  is held down.
- Cleared on drag-off (set again on return), release, disable and hide.
- The view's sync code reads it and picks the box color.

Mouse events alone cannot replace it. If a widget is disabled or hidden while
pressed, `InputSystem` drops the press without sending `mouseUp`, so a control
that relies on events would stay in its pressed look. A key press sends no
mouse events at all.

This also lets `ButtonSystem` drop its own tracking later.

### 4. Model reference (done)

A small model that the view pulls (`controls/checkbox_model.d`):

```d
abstract class CheckboxModel : VersionedModel {
  bool getChecked() const;
  bool getEnabled() const;
}
```

- `CheckboxStateModel` owns its values.
- `CommandCheckboxModel` reads one command of `CommandStateModel`.

`CheckboxWidgetView` (`controls/checkbox_view.d`), named in
`ViewComponent.widgetViewName`, owns the trackers and updates the children. A
per-instance `Behavior` object (`gui-arc-review.md`, section 4) was not added:
it would be a second mechanism beside `WidgetView`.

### 5. Enabled state for a whole view (done)

One rule for pointer, keys, focus and look: a widget is enabled only if it and
all its ancestors are (`isEffectivelyEnabled`). `Widget.inputEnabled` is the
widget's own flag. Disabling the checkbox root therefore also disables its tap
area, which still blocks the pointer.

### 6. Declared events and arguments

Implemented; used by the new checkbox view (step 4):

| Declared by the composite          | Passed by the user                    |
|------------------------------------|---------------------------------------|
| `ViewComponent.declaredEvents`     | `ViewArguments.events`                |
| (`EventId[]`)                      | (`EventIdMap`, declared -> user)      |
| `ViewComponent.declaredModels`     | `ViewArguments.models`                |
| (parameter name -> `ModelId`)      | (parameter name -> model instance)    |

- `ModelId` names a model *type*. `UiSystem.getModels()` returns the
  `ModelRegistry` that maps types to string names and checks instances.
- Ids are resolved by builder methods. Building a tree from text (JSON), which
  resolves names to ids, is a future feature.
- `renameIds` stays for events that only mirror an inner control: it turns the
  inner event into a declared one, then `ViewArguments.events` turns that into
  the user's. An unmapped event keeps its declared id, a null target drops it.
- `WidgetBuilder`: `declareEvent`, `declareModel`, `argEvent`, `argModel`.
  `build()` asserts that mapped events are declared, and that every declared
  model is passed with a matching type.

A composite's controller must send its declared events with `passViewEvent`
from the view root. `UiSystem.sendAppEvent` skips the mapping.

### 7. Which instance sent the event

`viewWidget` holds only the *last* view that renamed the event. If a dialog
renames the checkbox event again, `viewWidget` is the dialog and `widget` is
the tap area, so the checkbox root is lost.

This does not happen when the composite's controller sends a new declared event
from the view root: `widget` is then the root, and outer views change only
`viewWidget`. Events that only mirror an inner control still have the problem.

## The checkbox after these changes (proposed)

```
checkbox          ViewComponent, ViewArguments, Focus,
 |                KeyboardEvent.activate, PressState, flex row
 |- box           Background, Border, IconComponent (check mark)
 |- label         TextLabel
 `- tapArea       Anchor (negative insets), handleInput,
                  MouseEvent.click = activate
```

```
click on tapArea ----+
                     +-- activate --> root renames --> press
Enter/Space on root -+                                   |
                                          CheckboxWidgetViewController
                                                         | toggled, from root
                                                         v
                                          args.events --> user event
                                                         |
                                                   app controller
box, label <-- CheckboxWidgetView <-- CheckboxModel <-- commit
```

The root needs `handleInput` only if it must block the pointer without a tap
area. `tapArea` is last, so it lies above the box and label. It must also carry
the `Tooltip`: tooltips look only at the topmost hit widget, not its ancestors.

Costs: four widgets instead of one, and automatic size now depends on children.
That is fine for dialogs; rows in long lists should be measured first.

## Plan

Input state lives on the widgets, in components written by the input systems,
as `FocusSystem` already does with `Focus.focused`. Steps not marked "done" are
proposals.
Each step can be built and tested alone; steps 1-3 are useful without the rest.

### Step 1. `MouseEvent.click` (done)

```d
// MouseEvent; WidgetBuilder.onClick(id)
EventId click;
```

- `InputSystem` sends it after `mouseUp`, for the primary button only, if the
  pressed widget is still the topmost hit.
- Named `click` to match `mouseDown` and `mouseUp`; `on` belongs to the builder.
- Tests: release inside, outside, after returning, over a covering widget, with
  another button, after disable or hide.

### Step 2. `KeyboardEvent.activate` (done)

```d
// KeyboardEvent, replacing the unused Params; WidgetBuilder.onActivate(id)
EventId activate;
```

- `KeyActivationSystem` handles it in the capture pass, so Enter/Space reach the
  focused widget before app shortcuts. `InputSystem` runs after controllers,
  which is too late.
- Sent on key release if the widget is still focused, as buttons do now.
- Space follows the button rule: it activates only after keyboard or API focus
  (`getFocusVisible()`). After a mouse click it is not consumed and reaches app
  shortcuts. Enter works after any focus. This changes today's checkbox, which
  accepts Space after a click too.
- Has no payload, unlike `click`: a handler of both must not read it.
- Tests: both keys, Space after mouse focus, key repeat, focus lost while held,
  disabled widget.

### Step 3. Inherited enabled state (done)

```d
// widgets/widget.d
bool isEffectivelyEnabled(const Widget w);
```

- Input, focus, key activation and text systems use it instead of the
  widget's own `inputEnabled`; so do the button and checkbox disabled looks.
- A disabled widget removes its whole subtree from the focus loop, not only
  when it is a group root.
- A wheel or pinch over a disabled child still goes to the nearest enabled
  ancestor that handles it.
- Existing screens are not affected: they disable only widgets without
  children.

### Step 4. Model, view and controller (done)

- `CheckboxModel`, `CheckboxStateModel` and the command adapter
  `CommandCheckboxModel` (4). The type is registered as `"yguilib.checkbox"`.
- `CheckboxWidgetView` keeps one entry per checkbox root and sets the colors
  and the check mark of `box` and `label`. `bindCheckbox` adds an entry.
- `CheckboxWidgetViewController` answers `press` with `toggled`, sent from the
  root, so `widget` identifies the checkbox (7). It does not change the model.
- `registerCheckbox`, also called by `registerStandardControls`.
- `CheckboxBuilder` does not use any of this until step 6.

### Step 5. `PressState` (done)

```d
/// Optional: on the view root when it needs a pressed look.
final class PressState : WidgetComponent {
  bool byMouse;   // written only by InputSystem
  bool byKey;     // written only by the key activation system
  bool isPressed() const { return byMouse || byKey; }
}
```

- The mouse presses `tapArea`, keys act on the root. Each system sets its flag
  on the nearest ancestor-or-self with `PressState`, so both reach the root.
- `CheckboxWidgetView.update()` runs only after an update request, so the
  systems request one when a flag changes.
- Disable, hide and focus loss while pressed are noticed in `preLayout`. A press
  and release handled in one loop step show no pressed look.
- `Background` knows nothing about it, so `CheckboxWidgetView` picks the color,
  and calls `update(WidgetUpdateScope.visuals)` when it changes:

```d
box.components.background.color =
  press.isPressed() ? style.pressedBoxBg : colorFromChecked(model.checked);
```

Not planned:

- `UiSystem.isPressed(w)`: drawing code gets the widget, not `UiSystem`, and a
  getter does not trigger a redraw. Add it if a controller needs it.
- A `pressedChanged` event: the library pulls state.

### Step 6. Rebuild the checkbox

- Build the tree above behind the same `CheckboxBuilder`, so app code stays
  almost unchanged. Replace uses of `components.checkbox` in `yvidtrim`.
- Remove `CheckboxComponent`, `CheckboxSystem`, and the checkbox branches in
  the painter and `calcContentSize`.
- Fix late sync. The apps push the standard controls before their own
  controllers, and `updateView()` runs oldest first. A model commit or a
  disabled ancestor set in an app's `updateView()` is therefore shown only on
  the next update. `MainView.update()` sets its checkboxes there today: move
  that to `handleEvent()`/`update()`, or request another update.
- Fire commands. `toggled` has no `CommandPayload`, so mapping it to a command
  id is not enough; `CommandCheckboxModel` covers only the state.
- Apps and tests that build checkboxes will need `registerCheckbox` or
  `registerStandardControls`.
- Update `ARCHITECTURE.md`.

### Step 7. Decide on `Button`

It has press animation and auto-repeat, so it may keep a system even if its
click and key handling become shared.

### Effect on the code style rule

These steps mostly fit `codestyle.md` section 5, which recommends component +
system for per-widget behaviors such as focus and hover. Click and key
activation stay that way, but as generic features any widget can use. What goes
away is a component and system for one specific control. If the rebuilt checkbox
is simpler, clarify the rule:

- Generic behaviors (focus, hover, click, key activation): `WidgetComponent` +
  `WidgetSystem`.
- Specific controls (checkbox, switch, radio): composites built from them,
  without their own system.

The rule also assigns composites to a `Controller`, which fits the
`WidgetView` + controller pair of step 4.
