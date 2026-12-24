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
`yguilib/source/yguilib/`.

**Short answer.** The checkbox is now built as this design asks (all steps of
the plan are done). Before, it was one widget whose behavior,
drawing and size were built into the library. Its `CheckboxSystem` existed
because a plain widget tree could not express:

1. a *click* (press and release on the same widget, primary button only);
2. a key press delivered to the focused widget as a view event;
3. a model reference that keeps the view's children up to date.

All three now exist (steps 1, 2 and 4 of the plan), and so does an enabled
state inherited from ancestors (step 3) and a shared pressed state (step 5).

## The checkbox before step 6

Kept as the reason for the plan; none of this code exists any more.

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

Box and label were not widgets, so the painter and the layout code each
repeated the "box + gap + text" arithmetic that a flex row does.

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
`WidgetView` + controller pair. `TabControl` also takes its models through
`ViewArguments`, as the checkbox does.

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

## Why the checkbox needed a component and a system

Each row is a job that `CheckboxSystem` or the component did because no general
mechanism did it. The table describes the state before the plan.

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

Costs of the old approach:

- `CheckboxSystem` repeated the press and key logic of `ButtonSystem`, and they
  had drifted: a button accepts Space only after keyboard focus, the checkbox
  did also after a mouse click.
- The look was fixed in the painter. A switch or radio button would have needed
  a new component, system, painter branch and size branch.
- With `action()` there was no model reference. The app had to handle the
  event, change its model and call `setCheckboxChecked` itself.

## What was missing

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

Buttons use it too, so `ButtonSystem` and its own tracking are gone (step 7).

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

### 6. Declared events and arguments (done)

Implemented; used by the checkbox view (step 4) and `TabControl`:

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

## The checkbox now

```
checkbox          ViewComponent, ViewArguments, Focus,
 |                KeyboardEvent.activate, PressState, flex row
 |- box           Background, Border, IconComponent (check mark), StateLook
 |- label         TextLabel
 `- tapArea       Anchor (negative insets), handleInput,
                  MouseEvent.click = activate, Tooltip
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

## Tabs, the second control with `ViewArguments`

`TabControlBuilder.build()` declares and passes them itself:

```
declared event   TabControlEvents.switched --> the builder's .event(id)
model "tabs"     TabsModel                  (required)
model "switcher" SwitcherModel              (optional, .switcherTracker)
```

`TabControlWidgetView.registerTabControl` reads the models from the root's
`ViewArguments`. The controller changes them and sends `switched` from the
root, so there is no system that syncs tabs. `.ctrlTabSwitch(true)` adds
`KeyEvents` bindings for Ctrl+Tab and Ctrl+Shift+Tab to the root, or to the
`.keyScope(w)` widget, and `KeyEventsSystem` sends their events.

## Plan

Input state lives on the widgets, in components written by the input systems,
as `FocusSystem` already does with `Focus.focused`.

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
  shortcuts. Enter works after any focus. The old checkbox accepted Space after
  a click too.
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
- `Background` knows nothing about it. Since step 7 the box has a `StateLook`,
  which picks the color; before, `CheckboxWidgetView` did.

Not planned:

- `UiSystem.isPressed(w)`: drawing code gets the widget, not `UiSystem`, and a
  getter does not trigger a redraw. Add it if a controller needs it.
- A `pressedChanged` event: the library pulls state.

### Step 6. Rebuild the checkbox (done)

- `CheckboxBuilder` builds the tree above. `.command(def)` works as before.
  `.checked()` and `.enabled()` are gone: without a command, pass a
  `.model(...)`, and handle the `.action(id)` event by changing that model.
- `CheckboxComponent`, `CheckboxSystem`, and the checkbox branches in the
  painter and `calcContentSize` are removed.
- `toggled` carries a `CommandPayload` (press, source `button`), so
  `ViewArguments.events` can map it straight to a command id.
- `build()` asserts that `registerCheckbox` or `registerStandardControls` was
  called.
- `yvidtrim` sets its checkboxes only through the command state
  (`MainController.syncOptionsCommandState`); `MainView` no longer writes them.
- Late sync: the apps push the standard controls before their own controllers,
  and `updateView()` runs oldest first. Change checkbox models in
  `handleEvent()` or `update()`; a commit made in an app's `updateView()` is
  shown only on the next update.
- The caption and the box can be 1 px lower than before: a flex row rounds a
  half pixel up, the old painter rounded it down.

### Step 7. `Button` without its own system (done)

`ButtonSystem` did four jobs, none specific to buttons:

| Job                             | Now                                     |
|---------------------------------|-----------------------------------------|
| Detecting presses               | `InputSystem`, `KeyActivationSystem`    |
| Colors by state, fade, sink     | `StateLook` + `StateLookSystem`         |
| Press/release trigger, repeat   | `PressAction` + `PressActionSystem`     |
| Command firing, enabled/checked | `PressAction` + `PressActionSystem`     |

- A button is still one widget, made by `ButtonBuilder`. It has no `WidgetView`
  + controller pair: there are no children to keep in sync, and every control
  that contains buttons would have to register the pair.
- `StateLookSystem` pulls `PressState`, `isEffectivelyEnabled` and `isChecked`.
  It also runs in the `update` phase: a changed `PressState` requests an update,
  and with nothing dirty that does not reach `preLayout`.
- The input systems call `PressActionSystem` directly, so a press and release
  handled in one loop step still fires.
- The sink is a paint offset (`Widget.contentOffset`), so a click needs no
  layout.
- The checkbox box uses `StateLook` too, and so fades when pressed.
- Changed behavior: auto-repeat stops when the pointer leaves the window, and
  returning with the button held and releasing over it is a click.
- Hover works the same way: `InputSystem` marks the nearest `HoverState` and
  `StateLook` fades to the hover colors. `ButtonBuilder.hoverColors()` turns it
  on. An enter and leave within one loop step still shows as a pulse.
- An application can add its own effect: guidemo's `ShimmerSystem` animates the
  hover color with `applyHoverBg()`. `StateLook` stays the only writer of the
  widget's colors.

### Effect on the code style rule

`codestyle.md` section 5 recommended component + system for per-widget
behaviors such as focus and hover. Click and key activation are built that way,
as generic features any widget can use. What went away is a component and
system for one specific control. The rule now says so:

- Generic behaviors (focus, hover, click, key activation): `WidgetComponent` +
  `WidgetSystem`.
- Specific controls (checkbox, switch, radio): composites built from them,
  without their own system.

The rule also assigns composites to a `Controller`, which fits the
`WidgetView` + controller pair of step 4.
