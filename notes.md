- future UI evolution: maintain two copies of the GUI: one that main thread
sees, and the other that layout thread uses. Do layout updates in a separate
thread, then after all updates are done, commit to the main, while the layout is
not finished the main thread has its copy.

- UX design note: since only one dialog may be displayed, it should
show context information necessary from the dialog that initiated it, which usually means
providing more text, e.g. not just "Select file...", but "Select file name to store the exported
video as..."

- need to siplify architecture

- update architecture: pull model; any Effects.update / requestUpdate()
  broadcasts Phase 2a update() to all controllers, each pulls its models.

- systems, controllers, registered views, and fixed widget hierarchy (root, content, dialog layer, menu layer...)

- widgets creation is quite cumbersome

- llm generated a mixin to construct builders, need to investigate, looks like
each builder repeat the same component helper methods, need to find out better
way, because mixins mean generated code duplication

- the initial design where dependent updates are postponed to next frame is
constantly circumvented by llm: it moves composite control logic to systems and
updates visible widgets multiple times as system phases change to make a
finished layout in one frame, instead of postponing via update events through
the queue. The same case for tabcontrol logic -- it adds a system to coordinate
model updates of tab and page switcher.

- switch back to dub as primary build tool -- now it builds faster than meson + ninja,
probably because there were 400+ targets that were created for each test before.

- look what keyScope means in the code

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
