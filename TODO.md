- extract scrollable text box (used in info, help popups) from yvidtrim to
  reusable composite widget in yguilib/source/yguilib/controls, also add
  handling of j,k and down, up arrow keys to scroll down, up; add mouse wheel handling over text box to scroll, and add page down, up to scroll by pages, ctrl+home, ctrl+end to jump to first and last page of text.
- extract from guidemo debug drawing toggle and screenshot saving feature into
  reusable code in yguilib/source/yguilib/utils/ , e.g. a controller builder which accepts
  shortcut keys to use to toggle debug draw (alt+f12 by default) and optionally multiple debug draw root widgets, e.g. like in guidemo it could toggle the whole tree, or only subtree (e.g. only pages in guidemo), and another controller builder that takes screenshot key shortcut and directory path to save images to, or builds a default controller which handles F12 for screenshots and saves to current dir. Both builders/controllers must be implemented in separate modules inside yguilib.utils package.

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
