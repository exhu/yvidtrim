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
│   │   ├── app.d, commands.d, controller.d, model.d, view.d
│   │   ├── cli.d, version_info.d, timecode_parse.d # CLI; banner; G-dialog
│   │   ├── media/         # probe.d, audio_clock.d, player.d, shuttle.d
│   │   ├── smartcut/      # planner.d (GOP partition), runner.d (ffmpeg)
│   │   ├── uitree/        # mainview, timeline, busy_indicator, overlays
│   │   └── clibs/         # extern(C) D bindings: sdl3.d, ffmpeg.d
│   └── guidemo/           # Interactive GUI showcase and verification app
│       ├── guidemoapp.d, controller.d # entry, util ctrls; quit/page keys
│       ├── common.d       # PageControllerParams, section cards, page sync
│       ├── model.d, view.d, demo_model_helpers.d, hover_button.d
│       └── pages/         # Showcase views/controllers (knob: lock; canvas:
│           # Canvas/images/patterns/text; gamepad: Path2d; virtlist_*; video_*:
│           # VideoSurface; textedit_*; popupmenu_*; dialogs_*: nested dialogs)
├── yguilib/               # Independent GUI library (no yvidtrim dependency)
│   ├── source/yguilib/
│   │   ├── allochelpers.d # SmallBuffer, RingBuffer, ReusableArray containers
│   │   ├── app.d, window.d # App event loop; Window (destroy(), GL, scaling)
│   │   ├── uisystem.d, common.d # UiSystem, makeHeadlessUiSystem; WidgetColors
│   │   ├── model.d, serhelpers.d, texthelpers.d # ModelTracker; JSON; text
│   │   ├── clibs/         # extern(C) D bindings for yguilib-clibs
│   │   ├── commands/, controller/ # CommandRegistry+KeyBinding; Controllers
│   │   ├── controls/      # Reusable UI controls (no package.d facade)
│   │   │   ├── button.d              # Push button component & press-anim sys
│   │   │   ├── common.d, composite_view.d # Button face/colors; view helpers
│   │   │   ├── hover_button_system.d # ECS hover button & animation system
│   │   │   ├── internal/             # axis, button_support
│   │   │   ├── scrollable_textbox.d  # Composite ScrollableTextBox & key/wheel
│   │   │   ├── scrollbars.d          # Scrollbar; trackClick page/jump (scrub)
│   │   │   ├── testing.d, tooltip.d  # Test mocks; Tooltip (whenTruncated)
│   │   │   ├── popup_menu.d, text_edit.d, text_input.d # Menus & text inputs
│   │   │   ├── ui_layers.d, dialog.d # Shared layers; dialog stack & parts
│   │   │   └── tabcontrol.d, virtlist.d # TabControl; VirtList widget & view
│   │   ├── events/        # AppEvent, builder, event_id, MessageBus
│   │   ├── render/        # Hardware Renderer, FontManager, package_test.d
│   │   │   ├── canvas/    # Canvas, path2d, types, package_test (GL tests)
│   │   │   ├── image.d, texture.d, render_target.d # Image/Texture/RenderTarget
│   │   │   ├── video_texture.d # VideoTexture (plane textures); video_test.d
│   │   │   └── internal/  # pipelines, yuv_pipeline, path_*, svg_path_parser,
│   │   │                  # stencil_ops, offscreen, clip_stack, text_batch,
│   │   │                  # text_cache, glyph_atlas, gl_util, gl_test_util
│   │   ├── widget/        # Widget entity, components (button_comp), builder
│   │   │   ├── {dialog_layer,popup_menu,switcher,tooltip,text_edit}_comp.d
│   │   │   └── internal/  # virtlist, video, text_edit_{state,system}, focus*,
│   │   │                  # {dialog_layer,popup_menu,switcher,tooltip}_system,
│   │   │                  # {scroll_textbox,text_input}_key, button_system
│   │   ├── video/         # frame_queue, clock (rate), producer, transport
│   │   └── utils/, internal/  # debugdraw, screenshot; common, UiSystemImpl
│   ├── yguilib-clibs/     # Private C wrappers: SDL3, SDL3_ttf, SDL3_image
│   └── examples/, benchmarks/, assets/ # helloworld; textbench; import("")
├── yvidtrim-clibs/        # SDL3 audio, FFmpeg decode (VAAPI w/ sw fallback)
└── subprojects/           # Meson subprojects (glad2gles31, glad2gles31d)
```

## Architectural Invariants & Boundaries
- `yguilib` Independence: `yguilib/` (D source & C wrappers) must never import
  or link `source/yvidtrim/` or `yvidtrim-clibs/` (see `check_boundaries.d`).
- Private C Wrappers: Never import third-party C headers directly in D. Wrap
  dependencies in private static C libs (`<proj>-clibs/<proj>_<libname>.[c|h]`)
  using opaque handles, explicit NULL docs, and matching D bindings in `clibs/`.
- Threads: GUI changes, widget mutations and GLES calls (`glad2.gles2`) are
  main-thread only. Background threads (decode, export) reach the GUI only
  via `UiSystem.sendAppEvent(AppEvent)` (video producers also push frames
  into the thread-safe `VideoFrameQueue`). `MessageBus.send()`: synchronized
  ring buffer; wakes the main thread, keeps `mouseMotion` unmerged.
- Memory & Safety Enforcements:
  - Hot paths use `yguilib.allochelpers` (`SmallBuffer`, `RingBuffer`,
    `ReusableArray`) in event, timer and layout loops; render code reuses
    `Appender`s and inline fixed-capacity structs (Canvas state is copied).
  - GC is permitted for widget graph construction, models, and UI event strings.
  - SDL windows/GL contexts: `destroy()`/`~this()`; GL objects and TTF fonts
    (`Texture`, `RenderTarget`, `VideoTexture`, `Font`): main-thread destroy.
- Encapsulation: no `public import`; no facade `package.d` (`yguilib.controls`,
  `yguilib.video`); `internal/` modules use `package(<root_pkg>):`/`private:`,
  never `public:`; scoped imports defer heavy stdlib parsing (`std.format`).

## Primary Data Flows

### 1. Phased Main Event Loop & Input Dispatch
```
[SDL3 Event / Background Thread Wake]
  ▼ (wait_event if idle, then drain SDL via poll_event -> MessageBus)
Phase 1: UiSystemImpl.drainMessageBus()
  ├─► Kind.widgetSystem (any thread) ──► target.handleSystemEvent, no ctrls
  └─► dispatchDiscreteEvent: each pass stops on consume, ends the event
        1. capture: pipeline.handleCaptureEvent() (by capturePriority)
           ├─► PopupMenuSystem (-200): open menu eats keys/text/wheel
           ├─► FocusSystem (-100) ──► Tab/Shift+Tab/F6/Shift+F6
           ├─► TextInputKeySystem (-10) ──► focused TextInput clipboard
           ├─► Button/TextEdit ──► Enter/Space; text/IME, keys w/o Ctrl/Alt
           ├─► ScrollableTextBoxKeySystem ──► focused scroll keys & click-focus
           └─► CommandKeySystem (100) ──► key bindings fire commands
        2. controllers newest-to-oldest: handleEvent() ──► dirtyViews etc.
        3. bubble: pipeline.handleEvent() (mouse, hover, click focus)
           ├─► InputSystem (0) ──► MouseEvent (incl. wheel) via View renameIds
           ├─► ButtonSystem ──► press anim + actionEvent (passViewEvent)
           ├─► DialogLayerSystem ──► Esc ──► top dialog `dialogCancelEvent`
           └─► TextEditSystem ──► mouse edits the draft (`textSelection`)
        unconsumed windowClose/appQuit ──► quit (consume to intercept)
```

**Buttons**: `ButtonSystem` drives every `ButtonComponent` (`ButtonBuilder`:
buttons, tabs/arrows); `ButtonTrigger.release`/`.press` picks when `actionEvent`
fires, or `.command(def)` fires a command and mirrors its enabled state;
`preLayout` applies disabled colours; `ButtonRepeat` re-sends while held.
**Input flags**: `Widget.handleInput` (default false) makes a widget hittable
(hit-tests; blocks click/hover-through; `onMouse*`/`cursorCapture` set it).
`Widget.inputEnabled` (default true) is the enabled state: disabled visuals, no
mouse view events, drag, capture or focus; a disabled hittable widget swallows
clicks; `handleInput` is pointer-only. **Focus** (`FocusSystem`): scope = last
visible enabled `modalRoot`, else root; a `focusRoot` starts a group (a member
unless `skip`). Tab/Shift+Tab cycle it, F6/Shift+F6 jump groups (memory); clicks
focus without the `FocusRingSystem` ring (render, priority 50). `UiSystem`:
`FocusControl` focuses widgets/groups; `ClipboardControl` text (null if empty).
Enter (Space only after keyboard focus: `focusVisible`) presses a focused
`ButtonBuilder` button (`.focusable(false)` opts out); scroll boxes get keys.
**Commands**: `CommandKeySystem` fires bindings as `CommandPayload` view events
(`repeat`/`release`); yvidtrim keys and `.command()` buttons: `handleCommand`.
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
**Dialogs** (`dialog.d`): `showDialog` stack in layer, top shown (nested restate
context; backdrop = layer view event; yvidtrim overlays). Shown = `modalActive`:
input skips controllers unless `inputUnderModal` (screenshot), bindings unless
`underModal`; Esc ──► `DialogLayerEvents.cancel` from top dialog.
**Cursor capture** (`MouseEvent.cursorCapture`; `WidgetBuilder.onMouseDrag`)
is applied by `InputSystem.syncCursorCapture` while a press on it is held:
`none` (outside drag/release lost); `capture` (`SDL_CaptureMouse`); `lock`
(relative mode, hidden cursor, unbounded `relX/relY` in `mouseDrag`, coords
pinned to the press point, cursor warped back on release; `knob_page.d`).

### 2. Phase 2 Sync, Timers & Model-View-Controller Loop
```
Phase 2: UiSystemImpl.runPhase2Updates() (Effects { update, view, quit })
  ├─► Phase 2a (if any update requested; pull model, broadcast):
  │     ├─► Controller.update() on ALL active (view|quit; !update)
  │     └─► SystemPhase.update: WidgetSystem.update(ctx)
  ├─► Phase 2b (due timers in TimerService):
  │     ├─► Controller.onTimer(id, dt) ──► Effects { update, view, quit }
  │     └─► WidgetSystem.onTimer(ctx, id, dt)
  ▼
Phase 3: dirtyViews Controller.updateView() (oldest-to-newest) ──► View.update()
  └─► tracker.update() / view mutates widgets ──► widget.update(scope)
```

### 3. Layout & Render Pipeline Pass
```
Phase 3 (if dirty): UiSystemImpl ──► WidgetSystemPipeline.updateAndRender()
  ├─► 1. PreLayout Phase: preLayoutSystems.preLayout(ctx)
  ├─► 2. Layout Phase (if rootWidget.isTreeLayoutDirty()):
  │     ├─► VisibleWidgetsCollector collects unclipped visible widgets
  │     ├─► LayoutSystem resolves flexbox, axes, auto text size, anchors
  │     ├─► ScrollSystem offsets & clamps child rect in ScrollableArea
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

**Canvas** (`Renderer.canvas()`): HTML-canvas-like API over `Path2d`.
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
Canvas draws content-local, Renderer stays absolute (`transform()` e/f).
**Images**: `Image` (CPU RGBA8, straight alpha, top-down, no GL) ──►
`Renderer.createTexture` ──► `Texture` ──► Renderer `drawImage[Region]`
(`TexturePipeline`, tint) or `Canvas.drawImage*` (CPU-transformed triangles:
st.xf, clip bit, tint, shadow masked by texture alpha). **Offscreen**:
`createRenderTarget(logicW, logicH, msaa)`; `resizeRenderTarget` reallocs on a
pixel change. Nested `beginTarget`/`endTarget` save+restore FBO, viewport,
scissor, clip stack, Canvas state (buffers swapped with a per-depth slot,
never copied); end resolves MSAA. Separate alpha blend (ONE, 1-SRC_ALPHA)
keeps targets premultiplied (`rt.texture()` bottom-up; `rt.toImage()`
un-premultiplies). **GL state**: Renderer tracks FBO/viewport/clear color,
`ClipStack` the scissor, `ProgramTracker` program + uniform epoch: no GL
queries (debug-checked by `targetState()`); new GL code must use them.
**Text**: `TextRunCache` lays out runs at `fontAtScale` via SDL_ttf into
reused `fQuads` (outlines shifted by outlinePx), pooling `RunGlyph` spans
with in-place compaction (LRU 2048, `beginFrame()` 2x hard cap). `GlyphAtlas`:
one RGBA8 page (512..min(4096, max), generation counter), firing
`onBeforeReset` (`Renderer.flush()`) before clear. Solid text queues quads
into `TextBatch` (`TextPipeline` indexed quads, per-vertex RGBA), flushing
on state/target/scissor change, 2048 quads, or `Renderer.flush()`
(swap/readback); gradient/pattern fills still mask per label.
**Video**: `VideoProducer` (thread) pulls frames from a client `FrameSource`
into a `VideoFrameQueue` (wake via `sendAppEvent`); its consumer `VideoStream`
is driven by `VideoSystem` (pop due at `MediaClock` on timers, one upload) for
N `VideoSurface` views; main-thread `VideoTransport` runs play/seek/EOS over
a `PlaybackClock`. See documentation/video_playback_architecture.md.

## Idiomatic Patterns
- Null Safety: non-null by default; `assert(arg !is null)`, field invariants.
- Zero-CPU Idle Sleep: timers run only while animating; idle wait-event blocks.
- ECS Widgets: `Widget` + `WidgetComponents` (built-in `yguilib` components
  in `widget/`, systems in `widget/internal/`; `CustomDraw` & `set!C` are for
  user extensions; shared `yguilib` helpers go in `common`/`internal.common`).
- Widget Release: `releaseWidget` disposes bottom-up (views, caches).
- Event ids & payloads: `UiSystem.events()` = `EventRegistry` (`event_id.d`,
  main thread, append-only); `XxxEvents` sets are `registerSet`ed at init.
  `ViewEventDef!T` binds id + `ViewPayload` (40B inline, GC-scanned); check
  with `.matches(ev)` / `.payload(ev)` or compare `id ==`.
- guidemo Page Wiring: `registerDemoPages` passes page trackers (`ModelTracker`,
  `<Page>Trackers`) to the view and, via `PageControllerParams`, the controller.
- `WidgetUpdateScope` limits relayout; `assets/<pkg>/` is `import()`ed.
## Extension Recipes
### Adding a Private C Wrapper Library
`<proj>-clibs/<proj>_<libname>.[h|c]` (opaque handles, `<proj>_<libname>_`
prefix, NULL rules) + `_test.c`, both in `<proj>-clibs/meson.build`; matching
`extern(C)` in `<pkg>/clibs/<libname>.d`, linked in `meson.build`.
### Adding a Custom GUI Widget System & Component
`MyComponent : WidgetComponent` + `MySystem : WidgetSystem` (`phases`, priority,
phase overrides); `app.ui.registerWidgetSystem()`, `components.set(new C())`.
### Adding a Subsystem with Package Facade
`<pkg>/<sub>/package.d` API; `internal/*.d` (`package(<pkg>):`).
