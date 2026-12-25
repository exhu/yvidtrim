- tutorial overlay: add animation, and multiple pages that present different
functionality by groups, point that scale, crop, encode features are behind
settings button, should mention scaling and appearance options/themes, allow
switch tutorial pages (display "1/3" and arrow buttons to continue), --tutorial
cli switch to open with tutorial overlay, also display tutorial on first
successful run (store that fact along other settings in json).
- file open dialog (and a button on the main screen, CTRL+O key?), present file
  selection dialog when launched without a file, save recently open directory in
  settings, allow file filter on common video container suffixes.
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
