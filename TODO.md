- Propose default uitree architecture see yguilib.controls.ui_layers:
	RootWidget
	 - Content -- this is where all user code adds widgets, so that is does not need to raiseToTop after default layers construction,
	 currently guidemo and yvidtrim add to RootWidget, but it needs to use new Content "layer" instead to keep the top tree clean.

	 - DialogLayer
	 - PopupMenuLayer
	 - TooltipLayer
	 Update ui_layers.UiLayers, UiLayersBuilder and guidemo, yvidtrim, hello app to use the new Content widget instead of custom root. So the root parameter is removed from the method
  UiLayers build(UiSystem ui, Widget root) and the UiLayersBuilder returns new Root, Content instead.

  MainViewWidgets widgets;
  widgets.root = WidgetBuilder.make(ui)
    .name("mainRoot") -- this is replaced with what UiLayersBuilder makes.

- Switcher WidgetComponent that displays one child Widget at a time, can replace code that switches
visible page in guidemo, also replaces dialogs or menues visiblity switching logic.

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
