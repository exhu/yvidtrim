- align code with the architecture: controllers read and write models, views
  only read them. Debug builds should assert when a model is committed during
  `updateView()`, first for app controllers, then for composite controls once
  they are fixed. Known writes during `updateView()`:
  - `tabcontrol.d` `syncLinkedSwitcher`: the linked switcher model
  - `virtlist.d`: takes pending changes and scroll index from its model
  - `scrollable_textbox.d`: takes the pending scroll request; writes the
    scrollbar metrics
  - `tabbed_panel.d` `selectTab` explicitly supports calls from `updateView()`
  Caveat: VersionedModel may be used not only for domain data that is written by controllers,
  but a broader feature -- it just makes changes trackable, so it actually may be used by views to track some display state logic that is not shared with controllers. However as a rule model changes usually must be accompanied by controller update message if other controllers may depend on that data (e.g. a composite widget's controller may depend on data that is updated by some app controller), or update view message if the known direct view is to be updated.
  So inserting assert may be not possible here, may be just instructions to AGENTS.md and ARCHITECTURE.md?

- display vector X icon instead of "Close" caption on buttons that close dialogs drawn in upper (title) part of the dialogs (e.g. MessageBox one in yguilib displayed via guidemo), also fix yvidtrim.
- support dialog/controls shortcuts revealed when holding ALT key (buttons/checkboxes trigger on that shortcuts,
text fields activated, and labels near text fields reveal (underline, or depending on theme just colour the letter), e.g. Alt+Y for "Yes" (propose variant on how to mark those shortcut keys: as part of the original label, or as additional input component property?)
- implement file and directory only selection dialogs in yguilib (add demo tab to guidemo):
select file to open/save with suffix filter (e.g. "All (*)", "Video containers (*.mov;*.webm;*.mkv)"),
select directory dialog (shows files of the selected directory, but only directory is selectable). Support optional display of vector icons defining the known type of file (e.g. a symbolic video icon), or generic file/folder icon. A dialogs may have optional "new directory" creation button. Design code so that open dialog can have a preview pane.
- yvidtrim: file open dialog (and a button on the main screen, CTRL+O key? which
  key shortcut would be ok to not clash with trimming functions?), present file
  selection dialog when launched without a file, save recently open directory in
  settings to use when launched without a file, allow file filter on common video container suffixes, add output directory setting to settings dialog,
  add a on/off setting to always use specified path for output (overriden by cli option) saved in settings.
  Ask confirmation before showing file open dialog if in/out marks are edited.
- ping-pong preview loop, export: makes video loop (no sound) -- normal in-out
  video + backwards
- codec selection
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
-- file selection dialog

- assets management (transparent mapping to embedded import string and file
  stream data)
- extended font management (proper name, styles)
- color emoji: scale bitmap font images, draw them without the text colour

- invent a text format to construct widget trees to allow for visual editing
