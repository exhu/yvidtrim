- text single line edit control to enter timecode or file names, any text: a new
  widget input component which hold a VersionedModel instance as text source,
  which allows to filter accepted text after input is complete: digits only,
  accepts all symbols etc. The input field text is sourced from attached
  VersionedModel, basically it displays entered text, then sends event with the
  new text for controller to review and optionally update the model and filter
  unwanted text (e.g. receives "text edited" event with the new text which
  contains letters, but the field is meant to accept only digitals, so it
  discards the text, and does not update the model). If it's too complex to
  introduce into InputSystem, could be a new TextInputSystem be implemented to
  handle that component.

  Input text control behaviour: start text editing, accept user input and display cursor, what is entered. Text editing finished (focus lost, or sdl event notification that text is finished/virtual keyboard hidden etc.) -> send app (view) event to controller with new text. Controller receives event, updates model text, or discards, and marks text input as dirty, uisystem redraws edit field control with the model text.

  Component must support text selection display via model fields (selection start, end, cursor position). Handles text selection via mouse (drag, double click) and sends text selection events; replace selected text (sends the same text input event that is sent when user finished edit). Clipboard handling is postponed for composite input text widget implementation, however cursor moving by keys, text input, selection overwrite must be supported.

- add text clipboard support (using what SDL3 provides) to UiSystem: send text to clipboard, get text from clipboard (or null).

- composite input text widget -- reuses text component, but also adds clipboard popup menu (cut, copy, paste), and clipboard handling using uisystem clipboard api, also handles shortcuts ctrl+c,v,x,insert, shift+insert, shift+delete.


- add reencoding path, so that there's smartcut, and completely reencoding path with container
and codec selection, crop, scale etc.

- modal dialog

- build widget library
-- checkbox
-- combobox
-- edit field, including multiline edit, edit field focus escape support
-- ff/rewind knob for scrubbing video
-- yes/no dialog
-- file selection dialog
- styles


- assets management (transparent mapping to embedded import string and file stream data)
- extended font management (proper name, styles)
- define modal controller rules (some controllers must still handle events, when modal is active)
- add modal dialog displayed by model on key (and closed by click)
- text input

- invent a text format to construct widget trees to allow for visual editing

------------
Noted for future, discarded for now:
looks like does not fit the proper paradigm, it should be a system rather than
a controller for multiple controls like hover effect, however can be used
to accept data model name and resolve field names to controls:
	- WidgetViewController to support controllers that only need Widget as a view and
	registered via registry. --
	- addView method may support multiple Views or error if already added view

- add named controller registry and wiring logic, so that View.addToController is used
instead of manually adding views to controllers for HoverButton
- check if it's ergonomically better
- the controller stack is still manipulated manually by the code (View components do not push/pop them),
however named controllers should be created in advance and live in the runtime registry.

- discarded for now:
	- composite controller? e.g. a modal dialog owns several controllers so that the stack can skip
	all events when a modal controller is active?
	- add to View component controller name, so user registers a map of controllers and then
	views and controllers are automatically pushed -- can be problematic if the widget should be
	visible but change behaviour? Modal component?

	if view requests controller push, and controller can hide view, then there's cycle.
