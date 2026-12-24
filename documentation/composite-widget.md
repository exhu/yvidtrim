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
