# yvidtrim Architecture
## System Overview
`yvidtrim` is a frame-accurate, keyboard-driven video trimmer in D targeting
lossless cuts (re-encoding only GOP boundaries). Packages: `yvidtrim` (app,
domain logic, playback, export); `yguilib` (independent retained-mode GUI:
ECS widget tree, flexbox/anchor layout, OpenGL ES 2/3.1 rendering, loops,
video presentation); `guidemo` (interactive GUI testbed); `*-clibs` (minimal
C static libraries isolating external C/C++ dependencies).

## Directory & Package Topology
```
yvidtrim/
├── source/
│   ├── yvidtrim/          # Video trimmer app, media, smartcut, UI
│   │   ├── app, commands, controller, crop_selection, model, preview, view (.d)
│   │   ├── zoom, assets, cli, user_config, version_info, screenshot, timecode_*
│   │   ├── media/         # probe, geometry (turn/SAR), audio_clock, player, …
│   │   ├── smartcut/, reencode.d # planner (GOP), runner; full re-encode
│   │   ├── uitree/        # mainview, timeline, overlays, tutorial, callouts, …
│   │   └── clibs/         # extern(C) D bindings: sdl3.d, ffmpeg.d
│   └── guidemo/           # Interactive GUI showcase and verification app
│       ├── guidemoapp.d, demo_ui.d, controller.d # entry; builds UI; keys
│       ├── common.d       # PageControllerParams, section cards, page sync
│       ├── model.d, view.d, demo_model_helpers.d, hover_button.d
│       ├── shimmer_system.d # user-extension WidgetSystem showcase
│       └── pages/         # Showcase views/controllers (knob: lock; canvas:
│           # Canvas/images/patterns/text; gamepad: Path2d; virtlist_*; video_*:
│           # VideoSurface; textedit_*; popupmenu_*; dialogs_*; messagebox_*;
│           # filedialog_*: FileDialogBuilder, a FilePreview)
├── yguilib/               # Independent GUI library (no yvidtrim dependency)
│   ├── source/yguilib/
│   │   ├── app.d, window.d, controller.d # App; Window (GL); Controllers
│   │   ├── uisystem.d, model.d, model_store.d, model_registry.d, settings.d
│   │   ├── timers.d, style.d, theme.d, common.d # Theme; formatByteSize
│   │   ├── clibs/         # extern(C) D bindings for yguilib-clibs
│   │   ├── commands/      # registry, context, bindings_json; internal/
│   │   ├── controls/      # Reusable UI controls
│   │   │   ├── button.d, checkbox*.d, combobox.d, options.d # builders,
│   │   │   │                         # Size/Control/ActivationOptions
│   │   │   ├── internal/    # builders, composite_view, control_*, *_icons,
│   │   │   │                # file_dialog_{model,view} (rows, sort, tree)
│   │   │   ├── scrollable_textbox.d  # ScrollableTextBox (TextViewComponent)
│   │   │   ├── scrollbars.d          # Scrollbar; trackClick page/jump (scrub)
│   │   │   ├── tooltip.d, selectable_text.d # Tooltip; SelectableTextBuilder
│   │   │   ├── popup_menu.d, text_input.d # Menus; TextInputBuilder (+menu)
│   │   │   ├── ui_layers.d, dialog.d, message_box.d # Layers; dialogs
│   │   │   ├── resize_grip.d         # Draggable corner resize grip
│   │   │   ├── register.d            # registerStandardControls(ui)
│   │   │   ├── file_dialog.d, file_dialog_controller.d # FileDialogBuilder
│   │   │   └── tabcontrol.d, tabbed_panel.d, virtlist.d # Tabs; VirtList
│   │   ├── events/        # app_event, event_id, keyboard, mouse, gamepad, ...
│   │   ├── render/        # renderer; render_types (ColorF, palette, ...)
│   │   │   ├── canvas.d, canvas_types.d, path2d.d # Canvas; *_test.d (GL)
│   │   │   ├── image.d, texture.d, render_target.d # Image/Texture/RenderTarget
│   │   │   ├── video_texture.d # VideoTexture (plane textures); video_test.d
│   │   │   └── internal/  # *pipeline*, path_*, svg_path_parser, gl_*util,
│   │   │                  # stencil_ops, offscreen, clip_stack, glyph_atlas,
│   │   │                  # text_{batch,cache}, font_manager, system_fonts
│   │   ├── widgets/       # widget (+components), widget_sync, builder, fixture
│   │   │   ├── *_comp.d   # components (layout, drawing, input, state_look, …)
│   │   │   └── internal/  # layout_axis (Axis), *_system, virtlist, video,
│   │   │                  # text_edit_state, graphemes, focus*, key_events
│   │   ├── video/         # frame (+VideoEos), frame_queue, clock, producer
│   │   └── utils/, internal/  # debugdraw, screenshot, uiscale; UiSystemImpl,
│   │                          # event_loop, controller_stack, frame_clock,
│   │                          # common, dir_reader (daemon threads), user_dirs
│   ├── yguilib-clibs/     # Private C wrappers: SDL3{,_ttf,_image}, fontconfig
│   └── examples/, benchmarks/, assets/ # helloworld; textbench; import("")
├── yvidtrim-clibs/        # SDL3 audio, FFmpeg decode (VAAPI w/ sw fallback)
└── subprojects/           # glad2gles31 (C/Meson), glad2gles31d (D/DUB)
```

## Architectural Invariants & Boundaries
- `yguilib` Independence: `yguilib/` (D source & C wrappers) must never import
  or link `source/yvidtrim/` or `yvidtrim-clibs/` (see `check_boundaries.d`).
- Private C Wrappers: Never import third-party C headers directly in D. Wrap
  dependencies in private static C libs (`<proj>-clibs/<proj>_<libname>.[c|h]`)
  using opaque handles, explicit NULL docs, and matching D bindings in `clibs/`.
- Threads: GUI changes, widget mutations and GLES calls (`glad2.gles2`) are
  main-thread only. Background threads (decode, export, `dir_reader`)
  reach the GUI only via `UiSystem.sendAppEvent(AppEvent)` (video producers
  also push frames into the thread-safe `VideoFrameQueue`).
  `MessageBus.send()`: synchronized ring buffer; wakes the main thread, keeps
  `mouseMotion` unmerged.
- Memory & Safety Enforcements:
  - Hot paths use `yguilib.internal.allochelpers` (`SmallBuffer`,
    `RingBuffer`, `ReusableArray`) in event, timer and layout loops; render
    code reuses `Appender`s and inline fixed-capacity structs (Canvas state
    is copied).
  - GC is permitted for widget graph construction, models, and UI event strings.
  - SDL windows/GL contexts: `destroy()`/`~this()`; GL objects and TTF fonts
    (`Texture`, `RenderTarget`, `VideoTexture`, `Font`): main-thread destroy.
- Encapsulation: no `public import`; no `package.d` files (fixed hierarchy:
  `lib.category[.internal].mod`, `lib.internal.mod`, `lib.mod`); `internal/`
  uses `package(<root_pkg>):`/`private:`; scoped imports defer heavy stdlib.

## Primary Data Flows
Introduction: documentation/yguilib-architecture-overview.md.
### 1. Phased Main Event Loop & Input Dispatch
```
[SDL3 Event / Background Thread Wake]
  ▼ (wait_event if idle, then drain SDL via poll_event -> MessageBus)
Phase 1: EventLoop.drainEventsPhase()  (pointer input: logical units)
  ├─► Kind.widgetSystem (any thread) ──► target.handleSystemEvent, no ctrls
  └─► dispatchDiscreteEvent: each pass stops on consume, ends the event
        1. capture: pipeline.handleCaptureEvent() (by capturePriority)
           ├─► AccessKeySystem (-300) ──► Alt+key of a control; Alt shows hints
           ├─► PopupMenuSystem (-200): open menu eats keys/text/wheel
           ├─► FocusSystem (-100) ──► Tab/Shift+Tab/F6/Shift+F6; Esc/F6 exit cap
           ├─► TextEdit/TextViewSystem (0) ──► text/IME, commit, copy
           ├─► KeyEvents (1; bubble -60; typed|any), KeyActivation (2: Enter)
           └─► CommandKeySystem (100) ──► key/mouse/gamepad ctx bindings
        2. controllers newest-to-oldest: handleEvent() ──► model commits
        3. bubble: pipeline.handleEvent() (mouse, hover, click focus)
           ├─► InputSystem (0) ──► MouseEvent (incl. wheel) via View renameIds
           │     └─► PressActionSystem (also from keys) ──► event/command
           ├─► DialogLayerSystem ──► Esc ──► top dialog `dialogCancelEvent`
           └─► TextEditSystem, TextViewSystem ──► mouse edits/selects text
        unconsumed windowClose/appQuit ──► quit (consume to intercept)
```

**Controls**: a button is one widget with `PressAction` (event or command;
`PressRepeat`) and `StateLook` (state colours and fades). Checkboxes and tabs
are trees shown by a `WidgetView` from `ViewArguments` models (`CheckboxModel`;
`TabsModel`, optional `SwitcherModel`). A framed `TabbedPanel` joins the active
tab to its page. `ActivationOptions.fromCommand` makes a button or checkbox fire
and mirror a command (`CommandStateModel`; `PopupMenu`). **Input flags**:
`Widget.handleInput` (default false) makes a widget hittable (hit-tests; blocks
click/hover-through; `onMouse*`/`cursorCapture` set it). `Widget.inputEnabled` =
false disables a subtree (`isEffectivelyEnabled`): disabled look, no mouse view
events, drag, capture, keys or focus; hittable widgets in it swallow clicks.
`PressState`/`HoverState`: for looks. **Focus** (`FocusSystem`): scope = last
visible enabled `modalRoot`, else root; a `focusRoot` starts a group (a member
unless `skip`). Tab/Shift+Tab cycle it, F6/Shift+F6 jump groups (memory); clicks
focus without the `FocusRingSystem` ring (priority 50). `FocusControl` focuses
widgets/groups. Enter (Space only after keyboard focus: `getFocusVisible`)
presses a focused `ButtonBuilder` (if `focusable`); scroll boxes get keys.
**Access keys**: `AccessKey` on the captioned widget (`accessKey('c')` of the
button and checkbox builders; `AccessKey.focusing` for field labels). Alt+key
presses or focuses the control in the focus scope; duplicates cycle the focus.
**Commands & input modes**: `UiSystem` tracks `InputMode` (`normal`,
`widgetFocus`, `modalDialog`, `capturedViewport`) and an `InputContextStack`
(`main`, optional blocking contexts e.g. `dialog`/`captured`, plus always-on
`global`). `CommandKeySystem` fires key, mouse, and SDL3 gamepad bindings
matching active contexts as `CommandPayload` (`CommandSource`, `phase`,
`repeat`); JSON defaults + user overrides; `CommandBindingsModel` notifies.
**Text edit**: focus starts an SDL text input session and a draft from the
`TextEditModel`; keys/text/IME/mouse edit the draft (`textSelection`: caret).
Enter or focus loss sends `TextEditEvents.edited` (`TextEditPayload` payload):
the controller validates and commits the model, or not (field reverts); Esc
reverts. In a session only a model text change resets the draft.
**UI layers** (`ui_layers.d`: `createUiLayers`/`UiLayersBuilder`): builds
`root` with anchored `content | dialog | popupMenu | tooltip` children;
overlays carry `{DialogLayer,PopupMenuLayer,TooltipLayer}Component` (registered
by type; `UiSystem.{dialog,popupMenu,tooltip}Layer()`). **Popup menu** (1 open):
`open()` shows it (flipped/clamped), outside press closes, eats keys/text/wheel.
**Dialogs** (`dialog.d`): `showDialog` stack pushes blocking `dialog` context
(`global` bindings still fire); Esc cancels; Enter presses its `DefaultButton`
unless another button has focus. **File dialogs** (`file_dialog.d`):
`showFileDialog` starts a `dir_reader` daemon thread per directory; it posts one
numbered `Kind.user` event and is never joined. The controller, the only writer
of `FileDialogModel`, drops old numbers, calls the app's `FilePreview` on
selection and sends `FileDialogEvents.result` once closed.
**Mouse capture**: `MouseEvent.cursorCapture`
(`none`/`capture`/`lock`) while pressed; persistent `ViewportCapture`
(`enter`/`leaveCapturedMode`, `"captured"` context); Esc/F6 restores focus.

### 2. Phase 2 Sync, Timers & Model-View-Controller Loop
```
EventLoop.runStep() (internal/event_loop.d; LoopStep state, uniform quit):
  ├─► 1. drainEventsPhase(): capture -> ctrls (bool handleEvent) -> bubble;
  │        unconsumed windowClose/appQuit -> requestQuit();
  │        requestSystemUpdate() wakes SystemPhase.update only (no ctrls)
  ├─► 2. flushUpdatesPhase(): ModelStore bounded convergence (<= 4 passes)
  │        draining dirty slots (ModelHandle/ModelReader, removeController
  │        cleanup) -> onModelsChanged() on subscribed ctrls & systems;
  │        SystemPhase.update only when requestSystemUpdate() is pending
  ├─► 3. runTimedPhase(): TimerService.onTimer, FrameClock.onFrame
  ├─► 4. flushUpdatesPhase(): guarded same-step sync for timed mutations
  ▼
  5. presentPhase(): ModelStore dirty view callbacks (fInPresentViews assert
       blocks registered commits) -> pipeline.updateAndRender()
```
System models in `ModelStore`: `ThemeModel`, `UiSettingsModel`,
`CommandStateModel`, `CommandBindingsModel`, `InputStateModel`
(`ui.getInputState()`), and `WindowMetricsModel` (`ui.getWindowMetrics()`).

### 3. Layout & Render Pipeline Pass
```
Phase 3 (if dirty): UiSystemImpl ──► WidgetSystemPipeline.updateAndRender()
  ├─► 1. PreLayout Phase: preLayoutSystems.preLayout(ctx)
  ├─► 2. Layout Phase (if rootWidget.isTreeLayoutDirty()):
  │     ├─► VisibleWidgetsCollector collects unclipped visible widgets
  │     ├─► LayoutSystem resolves flexbox, axes, auto text size, anchors
  │     ├─► ScrollSystem (scroll offset); AttachSystem (AttachedTo@AttachId)
  │     ├─► VisibleWidgetsCollector collects clipped visible widgets
  │     └─► postLayoutSystems.postLayout(ctx) (ScrollSystem feedback)
  ├─► 3. Render Phase (if rootWidget.isTreeDirty()):
  │     ├─► WidgetPainterSystem draws bg, border, text, textEdit, customDraw
  │     ├─► FocusRingSystem (50) strokes the focused rect if focus-visible
  │     └─► DebugDrawSystem (debug only) draws unclipped outlines & labels
  ├─► 4. Screenshot (UiSystem.requestScreenshot(path) pending, root dirty):
  │     Renderer.captureFrame() (readPixels, flip) ──► Image.savePng(path)
  └─► 5. Buffer Swap: Window.swapBuffers() (at most once per frame tick)
```

**Canvas** (`Renderer.getCanvas()`): HTML-canvas-like API over `Path2d`.
`path_flatten` (curves, CPU transform), `path_stroker` (caps/joins/dashes),
`stencil_ops` (stencil-then-cover, exact `nonZero`/`evenOdd`; one convex
contour without clip skips the stencil) feed shared color/gradient/`Pattern`
pipelines. Stencil bit 7 = `clip()`, bits 0..6 = per-call work; Window asks
MSAA 4x + 8-bit stencil. Stencil test is on only inside Canvas calls: Renderer
`draw*` ignore Canvas clip/transform, `pushClipRect` limits both, `clearFrame`
resets Canvas state. Clips: append-only `fClips` + stored fan triangles,
`State` keeps `clipCount`; `restore()` truncates and replays (no re-flatten).
Shadows: paint-alpha mask in non-MSAA `OffscreenTarget`s (sigma clamped, 1/2-1/4
res), `BlurPipeline` H+V, tinted composite; widgets: `Background.shadow`.
**CustomDraw** (`onDraw(dg(Renderer, in Widget))`) runs after the text label
in `clipContents`, in canvas `save`/`translate(content origin)`/`restore`:
Canvas draws content-local, Renderer stays absolute (`getTransform()` e/f).
**Images**: `Image` (CPU RGBA8, straight alpha, top-down, no GL) ──►
`Renderer.createTexture` ──► `Texture` ──► Renderer `drawImage[Region]`
(`TexturePipeline`, tint) or `Canvas.drawImage*` (CPU-transformed triangles:
st.xf, clip bit, tint, shadow masked by texture alpha). **Offscreen**:
`createRenderTarget(logicW, logicH, msaa)`; `resizeRenderTarget` reallocs on a
pixel change. Nested `beginTarget`/`endTarget` save+restore FBO, viewport,
scissor, clip stack, Canvas state (buffers swapped with a per-depth slot,
never copied); end resolves MSAA. Separate alpha blend (ONE, 1-SRC_ALPHA)
keeps targets premultiplied (`rt.getTexture()` bottom-up; `rt.toImage()`
un-premultiplies). **GL state**: Renderer tracks FBO/viewport/clear color,
`ClipStack` the scissor, `ProgramTracker` program + uniform epoch: no GL
queries (debug-checked by `getTargetState()`); new GL code must use them.
**Text**: `TextRunCache` lays out runs at `fontAtScale` via SDL_ttf into
reused `fQuads` (outlines shifted by outlinePx), pooling `RunGlyph` spans
with in-place compaction (LRU 2048, `beginFrame()` 2x hard cap). `GlyphAtlas`:
one RGBA8 page (512..min(4096, max), generation counter), firing
`onBeforeReset` (`Renderer.flush()`) before clear. Solid text queues quads
into `TextBatch` (`TextPipeline` indexed quads, per-vertex RGBA), flushing
on state/target/scissor change, 2048 quads, or `Renderer.flush()`
(swap/readback); gradient/pattern fills still mask per label.
**Zoom**: `yvidtrim.zoom` (pure) maps fit/scale/center to `VideoSurface`,
crop overlay, scrollbars (100% = physical pixels). Pinch: SDL or `TouchPinch`
──► `MouseEvent.pinch`. Preview: `yvidtrim.preview` ──► `VideoTransform`.
**Video**: `VideoProducer` (thread) pulls frames from a client `FrameSource`
into a `VideoFrameQueue` (wake via `sendAppEvent`); its consumer `VideoStream`
is driven by `VideoSystem` (pop due at `MediaClock` on timers, one upload) for
N views per `VideoStream.orientation`; `guidemo`'s `VideoTransport` runs
play/seek/EOS. See documentation/video_playback_architecture.md.
## Idiomatic Patterns
- Null Safety: non-null by default; `assert(arg !is null)`, field invariants.
- Zero-CPU Idle Sleep: `requestFrame` for short animations, timers for slow.
- Models: shared ones live in `ModelStore`; writers hold `ModelHandle!T`
  (handlers, `onModelsChanged()`, timers) and views hold read-only
  `ModelReader!T`. Subscriptions (`watchController`, `watchWidgetView`,
  `watchControllerView`) wake only observers of committed slots in Phase 2/3.
  One-time requests (`VirtListModel` changes, scroll requests) are numbered,
  not cleared: each view remembers the last one it applied.
- ECS Widgets: `Widget` + `WidgetComponents` (built-in `yguilib` components
  in `widgets/`, systems in `widgets/internal/`; `CustomDraw` & `set!C` are for
  user extensions; shared code: `internal.common`). `releaseWidget`: bottom-up.
- Event ids & payloads: `UiSystem.getEvents()` = `EventRegistry` (`event_id.d`,
  main thread, append-only); `XxxEvents` sets are `registerSet`ed at init.
  `ViewEventDef!T` binds id + `ViewPayload` (40B inline, GC-scanned): `.matches`
  / `.payload(ev)`. Views apply `renameIds`, then `ViewArguments.events`.
- guidemo Page Wiring: `registerDemoPages` passes `ModelHandle!T` writers and
  `ModelReader!T` views (via `PageControllerParams`) wired by `ModelStore`.
- `WidgetUpdateScope` limits relayout. `ThemeModel` (saved by `user_config`):
  `ThemeColor`s, `Background.relief` (`ControlLook`) resolve at paint, no layout
## Extension Recipes
### Adding a Private C Wrapper Library
`<proj>-clibs/<proj>_<libname>.[h|c]` (opaque handles, `<proj>_<libname>_`
prefix, NULL rules) + `_test.c`, both in `<proj>-clibs/meson.build`; matching
`extern(C)` in `<pkg>/clibs/<libname>.d`, linked via `tools/build_clibs.d`.
### Adding a Custom GUI Widget System & Component
`MyComponent : WidgetComponent` + `MySystem : WidgetSystem` (`phases`, priority,
phase overrides); `app.ui.registerWidgetSystem()`, `components.set(new C())`.
### Adding a Subsystem with Internal Modules
`<pkg>/<category>/<name>.d`; `internal/*.d` (`package(<pkg>):`).