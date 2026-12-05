- from yguilib/source/yguilib/controls/text_edit.d move TextEditComponent, TextEditModel, TextEditStyle, TextEditState, CaretOffsets, TextEditPayload to yguilib/source/yguilib/widget/text_edit_comp.d and TextEditSystem to yguilib/source/yguilib/widget/internal/text_edit_system.d

Do similar refactoring to popup_menu.d -- component and system should be moved to yguilib/source/yguilib/widget/popup_menu_comp.d and popup_menu_system.d

Add note to AGENTS.md or where appropriate about architecture that widget systems and components should be stored yguilib/widget (system in internal).

Instead of CustomDraw component (see text_edit.d, drawTextEdit), move text edit rendering to WidgetPainterSystem

- composite input text widget (put to yguilib.controls) -- reuses text component, but also adds clipboard popup menu (cut, copy, paste), and clipboard handling using uisystem clipboard api, also handles shortcuts ctrl+c,v,x,insert, shift+insert, shift+delete. Update guidemo page to include that new complex widget.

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
