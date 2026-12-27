- documentation/archive/cut-boilerplate-tips.md
- main loop step of app:
onEvent (can request update, or render e.g. for window resize events)
[onUpdate if requested by onEvent, or any other handler, e.g. onTimer, onFrame]
[onTimer if subscribed and due]
[onFrame if requested in any methods above]
[viewUpdate if requested as return from methods above, can request render]

- UiSystem, WidgetSystem and Controller
They are called directly by UiSystem (through WidgetSystemPipeline), not from inside controllers. Controllers and widget systems
  are separate, peer layers orchestrated by the same event loop.

  How they interleave in one loop step

    1. Discrete event dispatch (dispatchDiscreteEvent)
       a. WidgetSystem capture pass   (SystemPhase.capture)  -- if consumed, stops here
       b. Controller handleEvent      (newest -> oldest)     -- if consumed, stops here
       c. WidgetSystem event pass     (SystemPhase.event)

       (AppEvent.Kind.widgetSystem skips controllers and goes straight to its target system)

    2. Phase 2a: model sync (only if updateRequested)
       a. Controller.update()         (newest -> oldest)
       b. WidgetSystem.update()       (SystemPhase.update)

    3. Phase 2b: timers & frames
       - Controller.onTimer / WidgetSystem.onTimer
       - Controller.onFrame / WidgetSystem.onFrame

    4. Phase 3: view sync & render
       a. Controller.updateView()     (oldest -> newest, only for dirtyViews)
       b. syncTheme()
       c. WidgetSystemPipeline.updateAndRender() (if needRender || treeNeedsRender):
            preLayout -> layout -> postLayout -> render -> swapBuffers

  How they interact

  • Widget systems -> Controllers: a widget system cannot call a controller directly. Instead, it sends events through host.
  sendAppEvent(...) (e.g., AppEvent.Kind.view for composite controls, or AppEvent.makeNoRepeatUpdate() to trigger Phase 2a update()
  on all controllers).
  • Controllers -> Widget systems: controllers normally don't call widget systems either; they update widgets/models (marking them
  dirty via Widget.update(...)), and the widget systems react in update, preLayout, layout, postLayout, and render.
  • Ownership: WidgetSystems are registered on UiSystem (registerWidgetSystem), and timers/frames they own are cancelled when
  unregistered; controllers are pushed/popped on UiSystem (pushController/popController).

  Source references: dispatchDiscreteEvent, runPhase2Updates, renderIfNeeded, and updateAndRenderTree.

- model is read and written by controllers, only read by views,
if model is shared between controllers, then controller that changed it must post
controller update, not only view update. Do we need this split?

Also the case: model shared by multiple views, how do they know when to update?
e.g. Position(VersionedModel) is updated by scrollbar controller, and also by text input,
how scrollbar controller will know when to update if new value is set in text input controller?

event -> controller.handleEvent -> updateView? -> controller.updateView? -> render
update view is necessary only to figure out if need to rerender via uisystem and swap buffer

 Why the separate updateView() phase exists

  In UiSystemImpl, a single event loop step runs:

    drainMessageBus (handleEvent) -> Phase 2a (update) -> Phase 2b (onTimer / onFrame) -> Phase 3 (updateView) -> pipeline
    (preLayout / layout / render)

  Having updateView() at the end gives you three real guarantees that handleEvent + update alone wouldn't:

  1. All model writes settle before any view reads.
  update() (newest to oldest) and onTimer()/onFrame() can all mutate shared models. Running updateView() afterward ensures widgets
  only copy the final state of the step instead of showing stale values from an earlier controller. (This invariant is documented
  in yguilib/source/yguilib/model.d:9-15.)
  2. Coalescing to once per step.
  Multiple events, update(), timers, and onFrame() ticks in the same step all record into dirtyViews.addUnique(c), so each
  controller syncs its widgets at most once right before rendering.
  3. Local fast path (Effects.view without Effects.update).
  When an event or timer only changes state for one controller's own view (e.g. a local animation or hover state), returning
  Effects.view updates just that controller's view without broadcasting update() to every active controller on the stack.

  What is actually redundant

  • The bool return value of updateView() is mostly vestigial. Returning true only forces preLayout to run — layout and render are
  still gated by the widget tree's dirty flags set by Widget.update(...). In practice, most controllers just return true
  unconditionally (e.g., DefaultController.updateView and source/yvidtrim/controller.d:406-409).

  Bottom line

  • If you removed the phase and put widget syncing into update(), you'd lose the post-timer/post-frame batching and risk views
  reading half-updated shared models (or forcing a second update() pass).
  • If you changed the signature to void updateView() and relied solely on Widget.update(...) dirty flags (plus window redraw
  events and WidgetSystem requests), you'd simplify the API without losing the real benefits of the phase.

Every composite widget controller extending WidgetViewControllerBase always returns Effects.withView() from update() — even
  the one control that overrides it (yguilib/source/yguilib/controls/tabcontrol.d:1085-1099) ends with return super.update();.

  So on any Phase 2a update() broadcast:

  1. Every WidgetViewControllerBase schedules its updateView() for Phase 3.
  2. Each WidgetView.update() checks its own ModelTrackers and returns early (without calling Widget.update(...)) if nothing
  changed.
  3. Because no widget is marked dirty for unchanged views, render / layout are skipped unless something actually changed.

  The cost of that unconditional Effects.withView() is just a ModelTracker.update() version integer comparison per view (and, when
  a view returns true, a preLayout pass).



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
