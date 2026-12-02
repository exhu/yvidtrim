- fix log priority mapping: `yguilib_sdl3_LogPriority`
  (`yguilib/yguilib-clibs/yguilib_sdl3.h`, VERBOSE=1..CRITICAL=6) is passed
  to SDL3 unchanged, but SDL3 has TRACE=1, VERBOSE=2, DEBUG=3, INFO=4..., so
  every std.logger level lands one step lower (`info` needs
  `SDL_LOGGING=app=debug`); then update README log hint to `app=info`
- extract scrollable text box from yvidtrim to reusable composite widget in
  yguilib
- extract from guidemo debug drawing toggle and screenshot saving feature into
  reusable code in yguilib

- build widget library
-- checkbox
-- combobox
-- focus system (tab/shift-tab)
-- edit field, including multiline edit, edit field focus escape support
-- ff/rewind knob for scrubbing video
-- yes/no dialog
-- file selection dialog
- styles


- assets management (transparent mapping to embedded import string and file stream data)
- extended font management (proper name, styles)
- define modal controller rules (some controllers must still handle events, when modal is active)
- add modal dialog displayed by model on key (and closed by click)
- focus
- modal dialog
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
