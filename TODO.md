- rename yguilib/render/package.d, package_test.d to renderer.d and renderer_test.d respectively.
yguilib/commands/package.d to yguilib/commands.d, and move command_key_system.d to yguilib/internal,
delete empty yguilib/commands dir.
mov yguilib/render/canvas/package.d to yguilib/render/canvas.d, yguilib/render/canvas/package_test.d to canvas_test.d respectively, yguilib/render/canvas/types.d becomes yguilib/render/canvas_types.d,
yguilib/render/canvas/path2d.d becomes yguilib/render/path2d.d correct module declarations
respectively. Update codestyle.md to recommend refrain from 'package.d' convention: when splitting
a package into smaller or private, consider the following options: add a private module to yguilib/internal, or create a directory move module into yguilib.category_name/module_name.d , e.g. yguilib.renderer becomes yguilib.render.renderer when it needs internal modules which would go to yguilib.render.internal

- simplify yguilib further: try to keep only yguilib.some_module structure,
without long yguilib.widget.internal etc. Update codestyle.md.
I don't like package.d at all. yguilib.internal feels ok, yguilib.render.internal
also ok.

- input modes on top of the command registry: UiSystem must know the input
  state (normal, widget focus, modal dialog, captured viewport) and route
  bindings accordingly.
  -- input context stack (e.g. global, main, dialog, captured): each context
  declares whether it blocks lower ones; bindings are scoped to contexts.
  Replaces `getModalActive`/`Controller.getInputUnderModal` and the binding
  `underModal` flag (screenshot/debug draw become global bindings).
  -- captured mode: a widget (3d viewport, game view) captures mouse and keys
  persistently (relative mouse, beyond the current press-only
  `CursorCapture.lock`); Esc/F6 leave it and restore focus navigation; some
  bindings (e.g. spell shortcuts) still work while captured, others
  (inventory, spell navigation panels) are separate contexts. Needs a
  game-like guidemo page.
  -- mouse and gamepad bindings to commands (gamepad events need SDL wrapper
  support first, see `wrap-c-lib`).
  -- checkable commands: a `checkable` command attribute plus `checked`
  state in `CommandStateModel` (like `enabled`: `setChecked`/`getChecked`),
  so toggle buttons, checkboxes and checkable popup-menu items bound to
  the command reflect it and stay in sync whether it is triggered by
  shortcut, button or menu (e.g. "keep audio", loop playback).
  -- user-rebindable keys.

- yvidtrim: add options modal popup (add a gui button and a shortcut to show it) with checkbox "keep audio" (default is ON), use new OptionsModel versioned model class for options, when this setting is off export video without audio tracks (-an ffmpeg option).

- yvidtrim: add reencoding export path, so that there's smartcut, and completely reencoding path with container
and codec selection, crop, scale etc.

- build widget library
-- checkbox
-- combobox
-- edit field: single-line `TextInputBuilder` done (clipboard shortcuts,
  optional context menu); still missing multiline edit and edit field focus
  escape support
-- yes/no dialog
-- file selection dialog
- styles: move `WidgetColors` (now in `render/render_types.d`) and all
  styling constants used to draw yguilib widgets (e.g. `defaultDisabledColors`,
  `ButtonStyle`/tab/scrollbar/tooltip default colors, the CGA palette enums,
  default sizes/radii/paddings) into a new styling module (e.g.
  `yguilib/style.d`) as the single source of widget look, so reskinning can
  be implemented later; update the `yguilib.common` rule in `AGENTS.md` and
  `gui-widget/SKILL.md` accordingly.

- assets management (transparent mapping to embedded import string and file stream data)
- extended font management (proper name, styles)
- add modal dialog displayed by model on key (and closed by click)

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
