- make C shortcut for Crop on the main screen (enters crop edit mode, after
confirm/cancel returns to options Crop page, as if it is called from already
opened options dialog before).

- add "Scale" tab page to options dialog. Put checkbox that enables scaling
filter, two text fields for width and height; a warning and pad filter option
like with crop.  Add checkbox "Keep aspect" (enabled by default), which changes
alternative dimension value to match the original video aspect ratio when a new
value is entered into any of the dimension text fields. Near the text field
display original dimension of the source video.

- yvidtrim: grow the reencoding export path (`yvidtrim.reencode`, today
  ffmpeg defaults to .mp4/.webm): codec selection, crop, scale etc. Such
  modifications (future features) require the reencoding path; with only
  in/out points set, smart cut stays the default.

- yguilib: avoid culling zero-sized `autoSize` containers and anchored layers
  (e.g. `dialogLayer`, `popupMenuLayer`, which start hidden with
  `RectF(0, 0, 0, 0)`) before `preLayout` (`DataSystem`, `TextEditSystem`)
  runs. Run `preLayout` over `unclippedWidgets` (and account for
  `SwitcherSystem.preLayout` at priority `-50` unhiding children) so
  `WidgetArrayComponent` (e.g. `TabControl` in the Options dialog opened via
  `Ctrl+,`) populates on the first frame without needing a dummy non-zero
  `RectF` or a follow-up timer frame.

- yguilib: decouple composite control sync (e.g. `TabControl`) from
  controller stack order and event consumption—either drive `TabsModel`
  visual sync in a `WidgetSystem` (like `SwitcherSystem`) or update
  `TabsModel` on internal `buttonPress` before emitting the public `switched`
  event so app controllers can safely consume `switched`.

- yguilib: attach `SizeComponent` consistently in composite builders (e.g.
  `TabControlBuilder`, matching `buttonSize.height` on cross axis) and expose
  fluent sizing methods (`.autoSize()`, `.fixedHeight()`, `.fractionWidth()`)
  or a safe `Widget.ensureSize()` helper.

- yguilib: add a `TabbedPanelBuilder` (or shared `TabControl` + `Switcher`
  selection binding and style in `yguilib.style`) so tabbed pages do not need
  manual boilerplate for `TabsModel`, `SwitcherModel`, zero-gap wrapper,
  framed container, and controller/view sync.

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
