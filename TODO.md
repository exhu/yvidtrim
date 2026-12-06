- move ScrollableTextBoxKeySystem from yguilib.controls.scrollable_textbox to
yguilib.widget.internal, check if there are other systems defined in
yguilib.controls, if so then move them as well, because components and systems
from yguilib must be implemented in yguilib.widget[.internal] package.

- ugly fix: yvidtrim: scrollbar is not updated in help dialog when j,k buttons are used to scroll the text
introduced by replacing Result.update which called all controllers' update method
to targetted, now there's a dirty workaround in yguilib/source/yguilib/controls/scrollable_textbox.d
bool takeScrollbarDirty(), so need to investigate, and study Effects.update ,
probably the best way is to return logic back where updates affected all controllers
by default (now it's required to call requestUpdateAll). We don't need to implement
subscribers/signal model for each event, default event handling is pull model where
all controllers check their models in update() method.

- uitree must be the single authoritative source of control for input, at least
for key shortcuts that are duplicated by ui elements (transport buttons in
yvidtrim), and UiSystem must be aware of what input state the program is: does
controller capture mouse, or widget, is it a special mode, or modal dialog? A
special mode is like allow for a widget to capture mouse and key input, e.g. a
viewport of a 3d modelling app or a game that when captured uses mouse events to
move the camera look, and keys to move around the game world, while hitting ESC
or F6 leaves captured state and allows to focus switch between other controls on
the screen. Another use-case is a strategy or third-person rpg game with rich
UI, where there are panels or windows with inventory, so there are different
modes: game, inventory, spell navigation, or spell key shortcuts that still must
work when the viewport is captured to move the player. So the problem looks like
we need a register of commands that can be triggered by keyboard shortcuts,
mouse clicks, gamepad buttons etc., that optionally may be related to a widget
(e.g. play button in yvidtrim), and different modes (captured viewport vs modal
dialog, vs when the viewport is not active/invisible/not captured).

- check serve-d false warnings on property overloads: IDE reports "cannot
  overload both property and non-property functions" at
  yguilib/source/yguilib/controller/package.d:155 (`inputUnderModal`
  getter/setter, both `@property`), while the Meson build compiles fine.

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
