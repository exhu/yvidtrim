- all popup menues must share single top backdrop layer per app window, and modal
dialogs/popups as well (their own layer which is below popup menu layer in the
tree). And only one modal dialog/popup can be visible at a time, all dialogs are
added to this single dialog layer. When there's a modal dialog active and it
needs to show another modal dialog (e.g. an export dialog wants to show file
selection dialog, then the previous dialog is hidden, and only the active modal
dialog is displayed, so that hierarchy of dialogs is not important, since only
one may be visible, when the active modal dialog closes, the one that initiated
it reappears). Add helpers to yguilib.controls that construct PopupMenuLayer and Dialoglayer, use WidgetUiRole for the respective backdrop widgets. Add methods to UiSystem that return respective layer Widgets to construct dialogs/menues. Refactor yvidtrim to use those instead of adhoc backdrop implementation there by moving reusable logic and helpers to yguilib.controls.

UX design note: since only one dialog may be displayed, it should
show context information necessary from the dialog that initiated it, which usually means
providing more text, e.g. not just "Select file...", but "Select file name to store the exported
video as..."

- add right-bottom shadows to popup menues and dialogs, update guidemo and yvidtrim, if there's duplicated menu/styling code, then extract it to yguilib.controls

- yvidtrim: add jump to timecode modal popup ('G' shortcut) which contains text input field preset with current time code (hh:mm:ss.sss), allows to enter just seconds (float or integer only value), or
minutes with format like "m:" , or "m:s.s" or "h::" for hours. Only the leftmost component can be > 60, i.e. "60:60" is illegal, because it already contains minutes, so seconds field must be in [0..60), in that case revert to previous value, and show a red-coloured label under the text field with the note.

- yvidtrim: add options modal popup (add a gui button and a shortcut to show it) with checkbox "keep audio" (default is ON), use new OptionsModel versioned model class for options, when this setting is off export video without audio tracks (-an ffmpeg option).

- yvidtrim: add reencoding export path, so that there's smartcut, and completely reencoding path with container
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
