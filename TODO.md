- yvidtrim: add crop tool. A new checkbox to options dialog ("Crop") with four text fields
for cropped frame in format x,y,w,h; the entered integer values clipped to 0,0 or max video width,
height, if the values are equivalent to the original video size, then the Crop checkbox becomes reset (if it's marked), however edit fields are never disabled, initial values for text fields are set from
the original video size. When crop is enabled it's displayed on the video rendering widget with cropped areas covered with 40% transparent colour overlay. If the cropped video does not satisfy encoder
e.g. not power of two, or unsupported size, propose ffmpeg parameters for workaround.

Interactive crop area selection: add a button to options dialog near crop text fields, that would
close the dialog and enter a crop selection mode, where user can drag a visible frame (scaled to the rendered video) to select the rectangular area of the video to keep: frame is drawn with a thick rectangle, dragging each side with mouse extends/reduces the area (like a crop tool in painting software).
Escape cancels changes, enter confirms. The popup is drawn over transport controls with a hint on how to apply or cancel changes. After crop is canceled or confirmed return to options dialog.

- yvidtrim: grow the reencoding export path (`yvidtrim.reencode`, today
  ffmpeg defaults to .mp4/.webm): codec selection, crop, scale etc. Such
  modifications (future features) require the reencoding path; with only
  in/out points set, smart cut stays the default.

- excessive helpers in registry.d, think if they are necessary, because they just wrap
a function call, e.g.

  void bindKey(in KeyBinding b) {
    bindInput(inputBindingFromKey(b));
  }

- thoroughly review components and widgets, probably there should not be Button
and Checkbox components, as they are a composite system.

- yguilib.render should be a separate 2d graphics library at some point, but it must play nicely
with custom opengl code, so need to design carefully later, first it must have proper extension points
to allow direct opengl, shaders usage, then it can be extracted into a lib.

- build widget library
-- edit field: single-line `TextInputBuilder` done (clipboard shortcuts,
  optional context menu); still missing multiline edit and edit field focus
  escape support
-- yes/no dialog
-- file selection dialog

- assets management (transparent mapping to embedded import string and file stream data)
- extended font management (proper name, styles)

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
