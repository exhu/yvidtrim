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
`CheckboxSystem` exists because a plain widget tree cannot yet express:

1. a *click* (press and release on the same widget, primary button only);
2. a key press delivered to the focused widget as a view event;
3. a model reference that keeps the view's children up to date.

With these three added, `CheckboxComponent` and `CheckboxSystem` can go.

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
| Touch triggers event   | partly  | `mouseDown`/`mouseUp`, no click       |
| Keys trigger event     | no      | `KeyboardEvent` is an empty stub      |
| Declared events        | no      | only the rename map                   |
| Declared models        | no      | TODO in `ViewComponent`               |
| `ViewArguments`        | no      | each builder has its own setters      |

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
| Disabled look             | `inputEnabled` is not inherited for the     |
|                           | pointer, so children need it set too.       |
| Where to keep `checked`   | Without a model it needs a field somewhere, |
|                           | hence the component.                        |

So the component mostly makes up for missing general features. The parts that
really belong to a checkbox are its style and "show the mark when checked".

`WidgetView` + controller is the existing way to add such logic, as `ComboBox`
does, but it needs a name, startup registration and a widget-to-state map. That
is a lot for a checkbox.

Costs of the current approach:

- `CheckboxSystem` repeats the press and key logic of `ButtonSystem`, and they
  have drifted: a button accepts Space only after keyboard focus, a checkbox
  also after a mouse click.
- The look is fixed in the painter. A switch or radio button needs a new
  component, system, painter branch and size branch.
- With `action()` there is no model reference. The app handles the event,
  changes its model and calls `setCheckboxChecked` itself.

## What is missing

### 1. Click event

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

### 2. Keys as view events

Give `KeyboardEvent` an `activate` id and one system that, for the focused
widget, turns Enter/Space into that event. Tap area and keys can then use the
same id, and the root renames it once. This is also the one place to decide the
Space rule.

### 3. Pressed state

Visuals need to know that the view is pressed, by mouse or key. Keep it in one
place, for example a `pressed` flag on the view root set by the systems above:

- True while the pointer is held over the pressed widget, or an activation key
  is held down.
- Cleared on drag-off (set again on return), release, disable and hide.
- A change marks the widget for redraw; the box only reads the flag.

Mouse events alone cannot replace it. If a widget is disabled or hidden while
pressed, `InputSystem` drops the press without sending `mouseUp`, so a control
that relies on events would stay in its pressed look. A key press sends no
mouse events at all.

This also lets `ButtonSystem` drop its own tracking later.

### 4. Model reference

Add a small model and let the view pull it (proposed):

```d
final class CheckboxModel : VersionedModel {
  bool checked;
  bool enabled = true;
}
```

Something must own the tracker and update the children. `ViewComponent` has
only a `widgetViewName` string for this. A per-instance object is simpler; see
`Behavior` in `gui-arc-review.md`, section 4. Commands need an adapter, since
their state is in `CommandStateModel`, keyed by command id.

### 5. Enabled state for a whole view

Pointer code checks only the hit widget's `inputEnabled`, while focus treats a
disabled group root as disabling its subtree. Use one rule: a widget is enabled
only if its ancestors are too. Otherwise a disabled checkbox still reacts
through its tap area.

### 6. Declared events and arguments

`renameIds` maps ids but does not say which events and models a view offers, so
a missing one is not reported. In D, a typed struct is enough (proposed):

```d
struct CheckboxArgs {
  ModelTracker!CheckboxModel model;
  EventId toggled;
}
```

`build()` can assert that required fields are set. A general `ViewArguments`
with names and a type registry is needed only for the text format in `TODO.md`.

### 7. Which instance sent the event

`viewWidget` holds only the *last* view that renamed the event. If a dialog
renames the checkbox event again, `viewWidget` is the dialog and `widget` is
the tap area, so the checkbox root is lost. Either do not rename twice, or put
the instance in the payload.

## The checkbox after these changes (proposed)

```
checkbox          ViewComponent (activate -> args.toggled), Focus,
 |                KeyboardEvent.activate, flex row
 |- box           Background, Border, IconComponent (check mark)
 |- label         TextLabel
 `- tapArea       Anchor (negative insets), handleInput,
                  MouseEvent.click = activate
```

```
click on tapArea ----+
                     +-- activate --> root renames --> args.toggled
Enter/Space on root -+                                      |
                                                       controller
box, label <-- view sync <-- CheckboxModel <-- commit ------+
```

The root needs `handleInput` only if it must block the pointer without a tap
area. `tapArea` is last, so it lies above the box and label. It must also carry
the `Tooltip`: tooltips look only at the topmost hit widget, not its ancestors.

Costs: four widgets instead of one, and automatic size now depends on children.
That is fine for dialogs; rows in long lists should be measured first.

## Suggested order

1. Click event and keyboard activation (1, 2). Useful without the rest.
2. Inherited enabled state and shared pressed state (3, 5).
3. `CheckboxModel`, per-instance sync and `CheckboxArgs` (4, 6), with a rule
   for identifying the instance (7). Then rebuild the checkbox behind the same
   `CheckboxBuilder`, so the app code stays almost unchanged.
4. Remove `CheckboxComponent`, `CheckboxSystem`, and the checkbox branches in
   the painter and `calcContentSize`.
5. Decide on `Button`. It has press animation and auto-repeat, so it may keep a
   system even if its click and key handling become shared.

These steps mostly fit `codestyle.md` section 5, which recommends component +
system for per-widget behaviors such as focus and hover. Click and key
activation stay that way, but as generic features any widget can use. What goes
away is a component and system for one specific control. If the rebuilt checkbox
is simpler, clarify the rule:

- Generic behaviors (focus, hover, click, key activation): `WidgetComponent` +
  `WidgetSystem`.
- Specific controls (checkbox, switch, radio): composites built from them,
  without their own system.

The rule also assigns composites to a `Controller`. Adjust that part if model
sync moves to a per-instance object (see 4 above).
