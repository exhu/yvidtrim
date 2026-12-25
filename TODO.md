- yvidtrim: switch on scale if it's off when user changes values in scale size
  input text fields
- yvidtrim: screenshot support: write png file to export directory of the
  displayed frame, scaling and crop applied. Add visual button to transport
  toolbar, 'S' key as shortcut.
- yvidtrim: reset in/out to start/end of source video by 'R' shortcut key, add
visual button to transport toolbar to do the same.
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
