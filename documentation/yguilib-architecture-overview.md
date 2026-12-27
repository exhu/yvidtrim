# yguilib Architecture Overview

How a `yguilib` application starts, handles events, updates its models and
views, renders, and shuts down. For the module list and per-feature notes see
`ARCHITECTURE.md`; for why it works this way see
`uisystem-pipeline-simplification.md`.

## 1. The Idea in Short

```
 input, timers, frames          Phase 1 and 2: change models
        |
        v
 +-------------+  commit()   +------------+  onModelsChanged()
 | Controller  |-----------> | ModelStore |-----------------> controllers,
 | ModelHandle |             | dirty slots|                   widget systems
 +-------------+             +------------+
                                   |          Phase 3: change widgets
                                   | view callbacks
                                   v
                             +-------------+  Widget.update(scope)
                             | View        |-----------> layout, render, swap
                             | ModelReader |
                             +-------------+
```

- **Models** (`VersionedModel`) hold the state. Nobody is told *what* changed,
  only *which* model did; readers pull the values they need.
- **Controllers** react to events and time, and write models.
- **Views** read models and change widgets. They never write shared models.
- **Widget systems** implement generic widget behavior (input, focus, layout,
  painting) for the whole widget tree.
- Everything above runs on the main thread. Other threads may only call
  `sendAppEvent()`.

The main loop, `EventLoop` (`internal/event_loop.d`), repeats one step:

```
wait for input, a timer or a frame    (0% CPU when idle)
1. drain events                       handleEvent()
2. flush updates                      onModelsChanged()
3. timed work                         onTimer(), onFrame()
4. flush updates again                changes from 3 show in this step
5. present                            view callbacks, layout, render, swap
```

## 2. Initialization

A typical `main` (see `yguilib/examples/helloworld/`):

```d
auto app = App.makeAppWithTitleWh("Hello", 640, 480);
auto handle = app.getUi().getModelStore().createShared!HelloModel();
auto view = new HelloView(app.getUi(), handle.reader());
app.withRootWidget(view.rootWidget());
app.getUi().pushController(new HelloController(app.getUi(), handle, view));
app.run();
```

1. **`App` creates `UiSystemImpl`**, which creates the `ModelStore`, registers
   the system models, the event, model and command registries, and all built-in
   widget systems. The OS window does not exist yet.
2. **The app registers controls** it uses, usually all of them with
   `registerStandardControls(ui)`, before building widgets with them.
3. **The app creates models, then views, then controllers.** A view builds its
   widget tree and subscribes to its models. Registering a model or a watch
   does not trigger a callback, so a constructor shows the initial values
   itself.
4. **`pushController()`** adds a controller and calls its `onPush()`: the place
   to start initial timers.
5. **`run()`** calls `UiSystem.mainEventLoop()`, which
   - initializes SDL;
   - applies the models committed so far (`flushInitialModels`), so that the
     first frame is right;
   - creates the window and its GL context;
   - renders the first frame, then steps until quit.

## 3. One Loop Step

### Waiting

The loop sleeps in SDL until the next event, due timer or requested frame. It
does not sleep while events are queued, a model is dirty, or a system update is
pending. An event sent from another thread wakes it.

### Phase 1: Events

SDL events and `sendAppEvent()` go through one FIFO queue (`MessageBus`). Mouse
motion events are never merged. A step handles at most 256 events, and fewer if
a timer becomes due.

Each event passes three stages; consuming it ends its way:

| Stage   | Who                             | Examples                       |
|---------|---------------------------------|--------------------------------|
| Capture | systems, by capture priority    | open menu, focus keys, typing  |
| Control | controllers, newest to oldest   | app logic, composite controls  |
| Bubble  | systems, by priority            | mouse hit-tests, hover, clicks |

- `handleEvent()` returns `true` to consume.
- While a blocking input context is active (a modal dialog), keyboard, mouse
  and gamepad events skip the controllers. View events still reach them.
- Widgets do not call controllers. A click makes `InputSystem` queue a *view
  event* with an `EventId` and payload, which controllers get as
  `AppEvent.Kind.view`, normally in the same step.
- `windowClose` and `appQuit` quit unless a controller consumes them.
- `Kind.widgetSystem` events (`postSystemEvent`) go straight to their system.
  Background threads use them to wake a system.

### Phase 2: Updates and Time

**Flush** delivers model changes (`runModelConvergence`):

```
repeat while models are dirty, at most 4 passes:
  take the dirty models
  remember their view callbacks and widget systems for later
  call onModelsChanged() of their controllers, newest to oldest
then call onModelsChanged() of the remembered systems, once each
```

A controller may commit other models in `onModelsChanged()`; the next pass
delivers them. This is where derived models are computed. If models are still
dirty after 4 passes, they depend on each other in a cycle, and debug builds
assert with their names.

After that, if `requestSystemUpdate()` was called, systems with
`SystemPhase.update` run. Hover and press use this: they restyle a widget
without waking any controller.

**Timed work** calls `onTimer()` for the due timers, then `onFrame()` for the
requested frames. The second flush delivers what they committed, so a timer
tick needs only one render.

### Phase 3: Presentation

1. The remembered view callbacks run, each once per step however many of its
   models changed. All models are final by now, so their order does not matter.
2. `WidgetSystemPipeline.updateAndRender()` runs if a widget is dirty or a
   system asked for a pass:

| Pass         | Runs                    | Does                               |
|--------------|-------------------------|------------------------------------|
| `preLayout`  | always                  | array widgets, tabs, command state |
| `layout`     | if the layout is dirty  | sizes and positions                |
| `postLayout` | with `layout`           | scroll feedback, visible looks     |
| `render`     | if any widget is dirty  | painting, then the buffer swap     |

A view must tell which kind of change it made with `Widget.update(scope)`:
`visuals` repaints only, `content` lays out auto-sized widgets, `layout` always
does, `all` invalidates the whole subtree. Debug builds report widgets that
changed without this call ("Missed update").

## 4. Models

### Reading and Writing

| Type            | Held by                   | Can                           |
|-----------------|---------------------------|-------------------------------|
| `ModelHandle!T` | controllers, model owners | `get`, `edit`+`commit`,       |
|                 |                           | `mutate`, `reader`            |
| `ModelReader!T` | views, observers          | `get`, `changed`; no writing, |
|                 |                           | checked at compile time       |

`commit()` increases the model's version and marks it dirty in the store.
`changed()` compares that version with the last one this reader has seen; each
reader remembers its own, and its first call returns true.

```d
fModel.mutate((m) { m.count += 1; });      // controller

void update() {                            // view callback
  if (!fReader.changed()) {
    return;
  }
  if (assignIfChanged(label.components.textLabel.caption, caption())) {
    label.update(WidgetUpdateScope.content);
  }
}
```

Rules:

- Do not commit an unchanged value: every commit wakes all watchers.
- Write shared models in `handleEvent()`, `onModelsChanged()`, `onTimer()` or
  `onFrame()`. Committing a registered model in a view callback asserts in
  debug builds.
- A one-time request in a model ("scroll to X") is numbered, not cleared. Each
  view remembers the last number it applied.

### Lifetimes

Every model in the `ModelStore` has an owner, which decides when it is
disposed:

| Created with                                    | Lives until             |
|-------------------------------------------------|-------------------------|
| `createSystem`, `registerSystem`                | the main loop ends      |
| `createShared`, `registerShared`                | `dispose()`, or the     |
|                                                 | main loop ends          |
| `createForController`, `registerForController`  | controller is removed   |
| `createForWidget`, `registerForWidget`          | widget is released      |

`create*` makes the model; `register*` takes an existing one. Composite
controls register a model they are given, if it is not registered yet, as owned
by their widget.

Using a handle or reader of a disposed model asserts, even if its slot has been
reused: slots carry a generation number. A model that was never registered works
too, but notifies nobody; this is useful for private display state and in unit
tests.

System models, one of each per `UiSystem`:

| Model                  | Holds                                         |
|------------------------|-----------------------------------------------|
| `ThemeModel`           | colors and control look                       |
| `UiSettingsModel`      | global UI behavior settings                   |
| `CommandStateModel`    | enabled and checked state of commands         |
| `CommandBindingsModel` | key, mouse and gamepad bindings               |
| `InputStateModel`      | input mode and contexts                       |
| `WindowMetricsModel`   | window size, scaling, fullscreen              |

### Watchers

A watch subscribes an observer to one model:

| Call                               | Phase | Calls                 | Owner   |
|------------------------------------|-------|-----------------------|---------|
| `watchController(slot, c)`         | 2     | `c.onModelsChanged`   | `c`     |
| `watchSystem(slot, sys)`           | 2     | `sys.onModelsChanged` | `sys`   |
| `watchWidgetView(slot, w, cb)`     | 3     | `cb`                  | `w`     |
| `watchControllerView(slot, c, cb)` | 3     | `cb`                  | `c`     |
| `watchSystemView(slot, cb)`        | 3     | `cb`                  | system  |

- `slot` is `getSlotId()` of the model, handle or reader. All watches also end
  when the model is disposed.
- A watch ends when its owner goes away; nothing has to be unsubscribed by hand.
- A controller gets `onModelsChanged()` only while it is pushed.
- Watching the same model twice with the same observer has no effect.
- `onModelsChanged()` does not say which model changed. An observer of several
  models checks `changed()` of its readers.
- To update widgets, watch with a view callback. To compute other models, watch
  with a controller.

## 5. Timers and Frames

Both are owned by a controller or widget system and stop when it is removed.

|                 | Timer                         | Frame request             |
|-----------------|-------------------------------|---------------------------|
| Start           | `startTimer(ms, mode)`        | `requestFrame(maxFps)`    |
| Callback        | `onTimer(id, dt)`             | `onFrame(FrameTime)`      |
| Repeats         | with `TimerMode.repeat`       | only if requested again   |
| Several at once | independent, each with its id | merged into one per owner |
| Paced by        | the clock                     | the display (vsync)       |
| Use for         | deadlines, caret blink, slow  | short smooth animations   |
|                 | or endless changes            |                           |

- **Timers** fire at most once per step. A late repeating timer does not fire
  again to catch up; use `dt`, the seconds since its last call. `stopTimer(id)`
  is safe with an id that is no longer active.
- **Frames**: call `requestFrame()` again from `onFrame()` while the animation
  runs. When nobody requests a frame, the loop sleeps again. All animations of a
  frame share one time and one render. `displayFps` follows the display rate.
  In a hidden window frames run at 10 Hz, just enough to finish.
- `dt` is limited after a stall, so animations do not jump.
- The callbacks change models, or widgets directly if the state is only visual
  (then with `Widget.update(scope)`).

## 6. Other Requests

| Call                    | Effect                                             |
|-------------------------|----------------------------------------------------|
| `sendAppEvent(ev)`      | queues an event, from any thread                   |
| `requestSystemUpdate()` | runs `SystemPhase.update` systems only             |
| `Widget.update(scope)`  | lays out and/or repaints in Phase 3                |
| `requestPipelinePass`   | (in a system's event result) runs the widget       |
|                         | pipeline although no widget is dirty yet           |
| `requestQuit()`         | ends the loop after the current callback; the rest |
|                         | of the step is skipped                             |

There is no "update everything" request: committing a model wakes exactly its
watchers.

## 7. Teardown

**Releasing a widget** (`ui.releaseWidget(w)`): children first, then views,
controllers and systems are told (`onWidgetReleased`), then the models and
watches owned by the widget go.

**Removing a controller** (`removeController(c)`, or `popController()` for the
newest): its timers stop, `onPop()` runs, then its frame request, models and
watches go. In `onPop()` its models can still be used.

**Quitting**, in this order:

1. All controllers are popped, newest first.
2. The window and GL context are destroyed.
3. All models are disposed.
4. SDL shuts down.

After `App.run()` returns, handles and readers are dead. Copy anything needed
later in `onPop()`.

## 8. Example: One Click

```
mouse button down
  1. InputSystem hit-tests, queues the view event `cycleColor`
     HelloController.handleEvent(cycleColor): fHandle.mutate(...)
     -> HelloModel is dirty
  2. flush: no controller watches it; HelloView.update is remembered
  3. no timers or frames are due
  4. nothing new to flush
  5. HelloView.update(): new label color, label.update(visuals)
     -> no layout; render and swap
the loop sleeps
```

## 9. Testing

`makeHeadlessUiSystem()` creates a `UiSystem` without a window.
`runQueuedEvents(ui)` (unit tests only) then runs up to two loop steps without
waiting: queued events, model updates, due timers and view callbacks, but no
rendering.

## 10. Where to Look

| Topic                               | File (`yguilib/source/yguilib/`)      |
|-------------------------------------|---------------------------------------|
| Loop steps                          | `internal/event_loop.d`               |
| Startup, teardown, `UiSystem`       | `internal/uisystem_impl.d`            |
| Models, ownership, watches          | `model.d`, `model_store.d`            |
| Controller interface                | `controller.d`                        |
| Timers, frame pacing                | `internal/timer_service.d`,           |
|                                     | `internal/frame_clock.d`              |
| Widget system interface and phases  | `widgets/system.d`                    |
| Layout and render passes            | `widgets/internal/system_pipeline.d`  |
| Event queue                         | `events/internal/message_bus.d`       |
