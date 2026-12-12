- yvidtrim: define key bindings in a default json (make new file in
  assets/key_bindings.json embedded via string import as other assets), read via
  bindings_json.d ; bindings can be overriden by user via providing alternative
  config in the default config path (which is user and platform dependent,
  e.g. ~/.config/yvidtrim/key_bindings.json or ~/.local/... )

- styles: move `WidgetColors` (now in `render/render_types.d`) and all
  styling constants used to draw yguilib widgets (e.g. `defaultDisabledColors`,
  `ButtonStyle`/tab/scrollbar/tooltip default colors, the CGA palette enums,
  default sizes/radii/paddings) into a new styling module (e.g.
  `yguilib/style.d`) as the single source of widget look, so reskinning can
  be implemented later; update the `yguilib.common` rule in `AGENTS.md` and
  `gui-widget/SKILL.md` accordingly.

- yvidtrim: add reencoding export path, so that there's smartcut, and completely
reencoding path with container and codec selection, crop, scale etc.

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
-- combobox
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
