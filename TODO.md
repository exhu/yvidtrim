- implement phases 2-3 of @documentation/uisystem-pipeline-simplification.md
  (phase 1 done)
- reevaluate after pipeline simplification: remove boilerplate (@documentation/cut-boilerplate-tips.md)
partially done: updateView returns void. Other points are debatable.

measure performance before and after boilerplate changes,
e.g. changing updateView to return void.

- ping-pong preview loop, export: makes video loop (no sound) -- normal in-out
  video + backwards
- playback speed filter (slowmotion/quick play, no sound)
- preview video files in file open dialog
- RTL layout and text support to yguilib and yvidtrim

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

- assets management (transparent mapping to embedded import string and file
  stream data)
- extended font management (proper name, styles)
- color emoji: scale bitmap font images, draw them without the text colour

- invent a text format to construct widget trees to allow for visual editing
