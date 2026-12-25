- AttachId (with a string, e.g. name = "PlayButton") and AttachedTo (target =
  "PlayButton", pivot: PointF (0.0 = left/top, 1.0 = right/bottom edge) widget
  components so that layout system can keep a widget from a different hierarchy positioned at exact point over
  a different widget; this may be necessary to implement tutorial layer to display hints over gui controls as
  introduction. The widget with AttachedTo is placed at coordinates relative to its parent so that the absolute coordinates will make its pivot point (declared in AttachedTo component as a 0..1, 0..1) to be at the center of the widget with AttachId component. Example: pivot point (0.5, 0.5) means that center point of the AttachedTo widget is to be at the center point of the AttachId widget. Is "pivot" a proper term here, may be origin is more appropriate?
- yvidtrim: Compose and display a tutorial layer at request (add button to help
dialog, that closes the dialog and displays modal tutorial fullscreen overlay
(removed by click/touch/any key) using AttachId on actual gui controls and
AttachedTo on overlay widgets that label the on-screen controls. The layer
displays arrows pointing at controls and text labels describing them.
- ping-pong preview loop, export: makes video loop (no sound) -- normal in-out
  video + backwards
- codec selection

- excessive helpers in registry.d, think if they are necessary, because they
just wrap a function call, e.g.

  void bindKey(in KeyBinding b) {
    bindInput(inputBindingFromKey(b));
  }

- thoroughly review components and widgets (done: button, checkbox, menu check
mark, combobox, tabs and text box keys are built from generic components).
`PopupMenuSystem` and `DialogLayerSystem` stay; the dialog Esc could move to
`KeyEvents`.

- decide on hover colours for yvidtrim buttons (`ButtonBuilder.hoverColors`).

- yguilib.render should be a separate 2d graphics library at some point, but it
must play nicely with custom opengl code, so need to design carefully later,
first it must have proper extension points to allow direct opengl, shaders
usage, then it can be extracted into a lib.

- build widget library
-- edit field: single-line `TextInputBuilder` done (clipboard shortcuts,
  optional context menu); still missing multiline edit and edit field focus
  escape support
-- yes/no dialog
-- file selection dialog

- assets management (transparent mapping to embedded import string and file
  stream data)
- extended font management (proper name, styles)
- color emoji: scale bitmap font images, draw them without the text colour

- invent a text format to construct widget trees to allow for visual editing
