# `yguilib` Simplification, Structure & Deduplication Review

> **Status: implemented** by `plans/yguilib-simplify.md` (phases 01-07). The
> paths, line numbers, and module names below describe the code before that
> refactor; see `ARCHITECTURE.md` for the current structure.

Scope: `yguilib/source/yguilib/` (137 D modules) and its external usage across
`source/yvidtrim/`, `source/guidemo/`, `yguilib/examples/`, and
`yguilib/benchmarks/`.

---

## Executive Summary

`yguilib` has a clean core architecture (ECS widgets, phased event loop,
hardware GLES renderer, independent C wrappers), but incremental feature growth
has accumulated structural fragmentation, duplicate abstractions, and public API
surface bloat:

- **~10 tiny or single-purpose modules** (5-80 lines) can be merged into
  natural home modules without losing clarity.
- **Several internal-only modules** (`allochelpers.d`, `serhelpers.d`,
  `texthelpers.d`, `assets.d`, `render/font_manager.d`, `controls/common.d`,
  `controls/composite_view.d`, `controls/control_events.d`,
  `controls/testing.d`) sit in public directories despite having zero
  production external callers.
- **Two architecture-rule violations** remain in the button stack:
  `AnimatedHoverButtonSystem` / `AnimatedHoverButtonComponent` live in public
  `controls/hover_button_system.d`, and `ButtonComponent` still uses custom
  component storage instead of a built-in `WidgetComponents` field.
- **Interface and type duplication** spans `UiSystem` (5 unused sub-interfaces),
  `KeyShortcut` vs `KeyChord`, `TextEditBuilder` vs `TextInputBuilder`,
  `DummyWidgetSystemHost` vs `MockWidgetSystemHost`, `controls/internal/axis.d`
  vs `widget/internal/layout_axis.d`, and 4 repeated GL setup helpers.
- **~300+ lines of dead/unused public symbols** (`StopWatchNs`, `Timer`,
  `DeltaTimer`, `DefaultWidgetViewController`, `findTopmostWithComponent`,
  `Color`, `defaultScaling`, `createFontFromFile`, unused DMA-BUF fields).

---

## 1. Directory & Module Structure Simplification

### 1.1 Architecture Boundary & Placement Violations

1. **`controls/hover_button_system.d`** (866 lines)
   - Defines public `AnimatedHoverButtonComponent` (L58) and
     `AnimatedHoverButtonSystem` (L170) inside `controls/`, requiring manual
     `ui.registerWidgetSystem(...)`.
   - Violates `AGENTS.md`: `yguilib`-provided components must be built-in
     fields on `WidgetComponents` in `widget/`, and their systems must live in
     `widget/internal/`.
   - **External usage**: zero in `source/yvidtrim/`; used only in
     `source/guidemo/` (`guidemoapp.d:158`, `button_system_page.d`,
     `scrollbars_page.d:636`, `tabcontrol_page.d:500`, `virtlist_page.d:569`).
   - **Recommendation**: Either move to `source/guidemo/` as a user-extension
     showcase, or fold hover animation into `ButtonComponent`/`ButtonSystem`.

2. **`widget/button_comp.d`** (`ButtonComponent`, L56)
   - Attached via `b.component(comp)` (`controls/button.d:170`) and fetched via
     `w.components.get!ButtonComponent()` (`button_comp.d:178`,
     `widget/internal/button_system.d:172,276,299,312,334,386,422,503`).
   - Along with `AnimatedHoverButtonComponent`, these are the only two
     `yguilib`-provided components not stored as built-in fields on
     `WidgetComponents` (`widget/package.d:75-120`).
   - **Blocker to fix**: `PressTracker.hitTest`
     (`widget/internal/press_support.d:170`) uses `has!C()` instead of
     `find!C()`. Switching to `find!C()` allows promoting `ButtonComponent` to a
     built-in field.

3. **`render/font_manager.d`** (`FontManager`, 545 lines)
   - Declared `package(yguilib):` (L45) and imported only by
     `render/package.d:17` and `render/package_test.d:14`.
   - Every other internal renderer helper (`text_cache.d`, `glyph_atlas.d`,
     `text_batch.d`, `clip_stack.d`, `offscreen.d`, `pipelines.d`,
     `yuv_pipeline.d`) lives in `render/internal/`.
   - **Recommendation**: Move to `render/internal/font_manager.d`.

4. **`widget/video_components.d`** (`VideoEos`, L34-36)
   - `VideoSystem` never constructs or references `VideoEos`; only video
     producer callbacks emit it.
   - Forces media-layer `source/yvidtrim/media/player.d:543` to import
     `yguilib.widget.video_components` solely for `VideoEos`.
   - **Recommendation**: Move `VideoEos` to `yguilib/video/frame.d` (or
     `yguilib/video/producer.d`).

5. **Internal-only modules placed in public directories**
   - `yguilib/allochelpers.d` (1489 lines; `SmallBuffer`, `RingBuffer`,
     `ReusableArray`): 0 external callers -> move to `internal/allochelpers.d`.
   - `yguilib/serhelpers.d` (302 lines; `SerIgnore`, `toJsonValue`,
     `serializeToJson`, `shortTypeName`): 0 external callers (used only by
     `internal/uisystem_impl.d:333-362` and `widget/`) -> move to
     `internal/serhelpers.d`.
   - `yguilib/object_registry.d` (156 lines; `ObjectRegistry(T)`): only
     instantiated for `WidgetViewController` and `WidgetView` in `UiRegistry`;
     external imports (`source/guidemo/hover_button.d:662`,
     `source/guidemo/pages/popupmenu_controller.d:174`) exist only to mock
     `UiSystem`.
   - `controls/common.d` (368 lines), `controls/composite_view.d` (366 lines),
     `controls/control_events.d` (108 lines), `controls/testing.d` (204 lines):
     0 production external callers (only `findWidgetView` in 3 `yvidtrim`
     unittests). `controls/testing.d` also lacks `package(yguilib):` (unlike
     `widget/test_fixture.d:4`). Move internal control plumbing to
     `controls/internal/` and unify test mocks.

### 1.2 Tiny / Over-Fragmented Modules to Merge

| Module | Lines | Contents | Recommended Merge Target |
|---|---:|---|---|
| `yguilib/assets.d` | 6 | `defaultTtfFontData` (render-only) | `internal/assets.d` |
| `yguilib/common.d` | 14 | `WidgetColors` | `render/render_types.d` or `widget/package.d` |
| `yguilib/texthelpers.d` | 32 | `formatBytes` (`memstats.d` only) | `private` in `internal/memstats.d` |
| `yguilib/timercontrol.d` | 56 | `TimerId`, `invalidTimerId`, `TimerControl` | `yguilib/timers.d` |
| `events/builder.d` | 119 | `ViewAppEventBuilder` (53 LOC) | `events/package.d` |
| `render/colors.d` | 19 | 16 CGA `ColorF` enums (missing from `yguilib_src`!) | `render/render_types.d` |
| `video/helpers.d` | 17 | `progressMaxMs` (1 caller, duplicates `VideoTransport.lastFramePtsUs`) | Inline or delete |
| `widget/component.d` | 5 | `abstract class WidgetComponent {}` | `widget/package.d` |
| `widget/data_components.d` | 40 | `WidgetArrayProvider`, `WidgetArrayComponent` | `widget/package.d` or `widget/virtlist_components.d` |
| `widget/internal/text_input_key_system.d` | 67 | Thin delegate wrapper for `TextInput` | Fold into `text_edit_system.d` |
| `widget/internal/scroll_textbox_key_system.d` | 102 | Thin delegate wrapper for `ScrollableTextBox` | Keep or merge with `scroll_system.d` |

Note on `render/colors.d`: it is omitted from `yguilib_src` in
`yguilib/meson.build` and compiles today only because every symbol is a
manifest `enum`.

### 1.3 Naming, Test Placement & Package Layout Inconsistencies

- **`widget/` component filenames** mix `*_comp.d` and `*_components.d`:
  - `*_comp.d`: `button_comp.d`, `dialog_layer_comp.d`, `popup_menu_comp.d`,
    `switcher_comp.d`, `text_edit_comp.d`, `tooltip_comp.d`.
  - `*_components.d`: `data_components.d`, `drawing_components.d`,
    `input_components.d`, `layout_components.d`, `scroll_components.d`,
    `video_components.d`, `virtlist_components.d`.
  - Standardizing on one suffix (e.g. `*_comp.d` or `components/<name>.d`)
    removes guesswork when writing imports.
- **`controls/` filenames** mix plural, snake_case, and concatenated words:
  - `scrollbars.d` (plural) vs `scrollable_textbox.d` (singular snake_case) vs
    `tabcontrol.d` / `virtlist.d` (concatenated) vs `popup_menu.d` /
    `text_edit.d` / `text_input.d` / `ui_layers.d` (snake_case).
- **Test-only modules compiled into production `yguilib_lib`**:
  - `yguilib/meson.build:63,70,83,87` lists `render/canvas/package_test.d`,
    `render/internal/gl_test_util.d`, `render/package_test.d`, and
    `render/video_test.d` in `yguilib_src` instead of `yguilib_test_src`
    (lines 179-181). They compile to empty objects in release builds only due
    to `version (unittest):`. Moving them to `yguilib_test_src` cleans up the
    build graph.
- **`utils/` vs top-level modules**:
  - `utils/` holds only 2 `DefaultController` subclasses (`DebugDrawController`,
    `ScreenshotController`), while actual utilities (`allochelpers.d`,
    `serhelpers.d`, `texthelpers.d`, `object_registry.d`) sit at top level.

### 1.4 Proposed Target Topology (High-Level)

```
yguilib/source/yguilib/
├── app.d, window.d, uisystem.d    # Core runtime entry points
├── model.d, timers.d              # Public user primitives (incl. TimerId)
├── clibs/                         # Private C bindings (package(yguilib))
├── commands/                      # CommandRegistry (final class) + key system
├── controller/                    # Controller, DefaultController, stack
├── events/                        # AppEvent + ViewAppEventBuilder, event_id,
│                                  # keyboard (unified KeyChord), payload
├── controls/                      # Public controls + controls/internal/
│   ├── button.d, dialog.d, popup_menu.d, scrollbars.d, scrollable_textbox.d,
│   ├── tabcontrol.d, text_input.d (unified), tooltip.d, ui_layers.d, virtlist.d
│   └── internal/                  # common, composite_view, control_events
├── render/                        # Renderer, Image, Texture, RenderTarget,
│   ├── render_types.d (+ colors)  # VideoTexture, Font, canvas/
│   └── internal/                  # + font_manager.d
├── video/                         # clock, frame (+ VideoEos), frame_queue,
│                                  # producer, transport
├── utils/                         # DebugDrawController, ScreenshotController
├── widget/                        # Widget, WidgetComponent, WidgetBuilder,
│   ├── *_comp.d (consistent)      # built-in components incl. ButtonComponent
│   ├── test_fixture.d             # unified WidgetSystemHost test double
│   └── internal/                  # systems (incl. shared Axis geometry)
└── internal/                      # allochelpers, assets (+ defaultTtfFontData),
                                   # common, logger, memstats (+ formatBytes),
                                   # serhelpers, test_main, timer_service,
                                   # uisystem_impl
```

---

## 2. API Simplification

### 2.1 `UiSystem` & `WidgetSystemHost` Sub-Interface Proliferation

- **`yguilib/uisystem.d:12-83`**: `UiSystem` inherits 6 interfaces:
  `ControllerList`, `WidgetSystemHost`, `FocusControl`, `ClipboardControl`,
  `WidgetSystemControl`, `UiRegistry`.
  - `WidgetSystemHost` (`widget/system.d:15-16`) already inherits
    `EventControl`, `TimerControl`, `UiRegistry`, and `FocusControl`, making
    `UiSystem`'s direct inheritance of `FocusControl` and `UiRegistry`
    redundant.
  - **5 interfaces have 0 standalone callers** anywhere in the repo:
    `ControllerList` (`uisystem.d:23-28`), `ClipboardControl`
    (`uisystem.d:56-61`), `WidgetSystemControl` (`uisystem.d:68-79`),
    `EventControl` (`uisystem.d:63-65`), and `TimerControl`
    (`timercontrol.d:12-56`). `FocusControl` (`uisystem.d:35-50`) has only 1
    standalone field (`controls/scrollable_textbox.d:474`). Only `UiRegistry`
    is meaningfully used as a narrow parameter type.
  - **Recommendation**: Inline `ControllerList`, `ClipboardControl`, and
    `WidgetSystemControl` into `UiSystem`, and inline `EventControl` and
    `TimerControl` into `WidgetSystemHost` (eliminating 5 interfaces).
- **`UiSystem` visibility cleanups**:
  - `layerWidgetFromType` / `registerLayerWidgetWithType`
    (`uisystem.d:144,153`): public non-template backing hooks for `final`
    templates `layerWidget!C` / `registerLayerWidget!C`. Make `protected` like
    `findWidgetSystemByType` (`uisystem.d:76-78`).
  - `eventStatsEnabled` (`uisystem.d:100-101`): 0 external callers; `UiSystem`
    does not even expose `queueStats()`. Remove from the public interface.
- **`CommandRegistry` (`commands/package.d:80-159`) vs `CommandRegistryImpl`
  (`commands/internal/registry.d:16-157`)**:
  - Single implementation, never mocked or subclassed; inconsistent with
    `EventRegistry` (`events/event_id.d:42`) which is a `final class` directly.
  - **Recommendation**: Collapse into a `final class CommandRegistry`.
- **`Controller.sendAppEvent` (`controller/package.d:155`)**:
  - Never called polymorphically through `Controller`; only used via
    `DefaultController` (which forwards to `fUiSystem.sendAppEvent`), yet forces
    every test stub (`internal/timer_service.d:353`,
    `controller/internal/controller_stack.d:142`) to implement it.
- **`Window.requestScreenshot` (`window.d:107-112`)**:
  - Never called outside `UiSystemImpl.requestScreenshot`
    (`uisystem_impl.d:194`) and its own unittest; its own docstring warns it
    does not trigger a render. Make `package(yguilib)` alongside
    `hasPendingScreenshot()` / `takePendingScreenshotPath()`.

### 2.2 Control Import Fragmentation & `no public import` Friction

Because `ARCHITECTURE.md` forbids `public import` and facade `package.d` files
for `controls/` and `video/`, splitting a single control's builder, model,
style, events, and payload across `controls/*` and `widget/*_comp.d` forces
consumers to write 2-3 imports per control:

| Control | Split Across | Consumer Example |
|---|---|---|
| Button | `controls.button` + `widget.button_comp` | `yvidtrim/view.d:6`, `mainview.d:8` |
| TextEdit | `controls.text_edit` + `widget.text_edit_comp` | `yvidtrim/uitree/overlays.d:16,30`, `controller.d:1228` |
| VirtList | `controls.virtlist` + `widget.virtlist_components` | `yvidtrim/uitree/overlays.d:17,33`, `view.d:11,17` |
| Dialog | `controls.dialog` + `widget.dialog_layer_comp` + `controls.ui_layers` | `yvidtrim/controller.d:18`, `overlays.d:12,584` |
| PopupMenu | `controls.popup_menu` + `widget.popup_menu_comp` + `controls.ui_layers` | `guidemo/pages/popupmenu_controller.d` |
| Tooltip | `controls.tooltip` + `widget.tooltip_comp` | `guidemo/view.d` |

Additionally, `source/yvidtrim/controller.d:1693` currently imports
`yguilib.widget.internal.scroll_textbox_key_system` in a unittest.

**Options**:
1. *Keeping `no public import`*: Merge tiny/coupled modules (section 1.2) and
   consolidate `controls.ui_layers` layer-creation helpers alongside their
   controls where appropriate, or expose `alias`es on the control module for
   its companion model/style/event types.
2. *Revisiting `no public import` selectively*: Allow `controls/<name>.d` to
   re-export its own companion `widget.<name>_comp` types so consumers only
   import `yguilib.controls.<name>`.

### 2.3 `WidgetBuilder` (`widget/builder.d`) Ergonomics

- **9 redundant typed component setters**: `sizeComponent` (L119),
  `anchorComponent`, `virtListComponent` (L762), `dialogLayerComponent` (L860),
  `popupMenuLayerComponent` (L868), `switcherComponent` (L891),
  `tooltipLayerComponent` (L899), `tooltipComponent` (L907),
  `textEditComponent` (L914) exist alongside `component(C : WidgetComponent)(C)`
  (L922), which `static assert`s on built-in components because it delegates to
  `WidgetComponents.set!C`.
  - **Recommendation**: Let `component!C` dispatch via `isBuiltinComponent!C`
    (matching `WidgetComponents.find!C` at `widget/package.d:186`) and remove
    the 9 redundant setters.
- **Allocation inconsistency**: `WidgetBuilder` (`widget/builder.d:31`) is a
  GC-allocated `final class` (`new WidgetBuilder(ui)`), while every control
  builder in `controls/` is a stack-allocated `struct`. Worth considering
  alignment if `WidgetBuilder` is refactored.

### 2.4 `TextEditBuilder` vs `TextInputBuilder` Split

- `controls/text_edit.d` (262 lines, 97 non-test) defines `TextEditBuilder`
  (no clipboard shortcuts or context menu).
- `controls/text_input.d` (850 lines) defines `TextInputBuilder` (L297-369),
  which wraps `TextEditBuilder` by **duplicating all 5 fluent setters**
  (`name`, `style`, `tracker`, `editedEvent`, `selectionEvent`) and layering
  `ViewComponent` + `TextInputWidgetView` + `TextInputWidgetViewController` +
  `TextInputKeySystem` + `TextInputMenuLayerBuilder` solely for
  `Ctrl+C/V/X`/`Shift+Ins/Del` and a Cut/Copy/Paste `PopupMenu`.
- `TextEditSystem` already implements `hasSelectionOf`, `selectedTextOf`,
  `cutSelection`, and `pasteText` (`controls/text_input.d:217,235,241,252`).
- Because of the split, `source/yvidtrim/uitree/overlays.d:343` uses
  `TextEditBuilder` and silently lacks clipboard shortcuts and context menu.
- **Recommendation**: Move clipboard shortcut handling directly into
  `TextEditSystem` (via `WidgetSystemHost`), delete
  `widget/internal/text_input_key_system.d`, and unify `TextEditBuilder` /
  `TextInputBuilder` into a single builder (e.g. `.contextMenu(bool)`).

### 2.5 `Renderer` vs `Canvas` Drawing API Friction

- **Reversed `RectF` parameter order (footgun)**:
  - `Renderer.drawImageRegion(Texture t, RectF dest, RectF srcPx, ColorF tint)`
    (`render/package.d:702`) and `Renderer.drawVideo(vt, dest, srcPx, tint)`
    (`render/package.d:741`) put **`dest` before `srcPx`**.
  - `Canvas.drawImageRegion(Texture t, RectF srcPx, RectF dest)`
    (`render/canvas/package.d:301`) and `Canvas.drawImageRegionTinted(t, srcPx,
    dest, tint)` (`render/canvas/package.d:316`) put **`srcPx` before `dest`**.
- **Asymmetric tint signatures**:
  - `Renderer.drawImage(t, dest, tint)` (`render/package.d:686`) takes `tint`
    directly, whereas `Canvas` splits `drawImage` / `drawImageTinted` and
    `drawImageRegion` / `drawImageRegionTinted` (`render/canvas/package.d:279-321`).
    A defaulted `ColorF tint = ColorF.white` parameter removes 2 extra method
    names on `Canvas`.
- **Two dash pattern types**:
  - `DashPattern` (`render/render_types.d:75-78`, 2 floats for `Renderer`) vs
    `LineDash` (`render/canvas/types.d:166-221`, up to 32 segments for
    `Canvas`).

### 2.6 Control Registration Boilerplate

- **8 redundant 3-line event wrappers**: `dialog.d:49`, `popup_menu.d:79`,
  `scrollable_textbox.d:57`, `scrollbars.d:78`, `tabcontrol.d:61`,
  `text_input.d:65`, `ui_layers.d:45`, `virtlist.d:48` each wrap a single
  `r.registerSet!XxxEvents("yguilib.xxx")` call used only by
  `controls/control_events.d:20-30`. Inline directly into `control_events.d`.
- **5 manual `registerXxx(UiSystem)` functions**: `registerScrollbars`
  (`scrollbars.d:1338`), `registerScrollableTextBox`
  (`scrollable_textbox.d:1220`), `registerTabControl` (`tabcontrol.d:1260`),
  `registerTextInput` (`text_input.d:283`), `registerVirtList`
  (`virtlist.d:1082`). Every app and test (`yvidtrim/app.d:7-9`,
  `yvidtrim/controller.d` x8 tests, `yvidtrim/view.d` x4 tests) must import and
  call each individually. Provide a single `registerStandardControls(UiSystem)`
  helper.
- **Overlapping view-event construction**: `ViewAppEventBuilder`
  (`events/builder.d`) vs `ViewEventDef!T.make` (`events/payload.d:130-169`).
  Adding an optional `viewWidget` parameter to `ViewEventDef!T.make` allows
  gradual migration to type-safe event construction without falling back to
  `ViewAppEventBuilder`.

### 2.7 Over-Broad Visibility

- `Canvas.assertDistinct` and `Canvas.sameStorage`
  (`render/canvas/package.d:620-633`): inside `package(yguilib.render):`, used
  only inside `Canvas` -> make `private:`.
- `ProducerTestSource` and `waitForCondition` (`video/producer.d:287-294`):
  `public` under `version (unittest)` -> make `package(yguilib.video)`.
- `render/internal/*`, `render/texture.d`, `render/video_texture.d`, and
  `render/canvas/types.d` (`ShadowBlur`, `shadowBlurFromSigmaPx`,
  `textAnchorOffset`) use `package(yguilib)` where `package(yguilib.render)`
  suffices (as already used in `render/package.d:1079`,
  `render/canvas/package.d:557`, `render/render_target.d:93`).

---

## 3. Deduplication & Dead Code Removal

### 3.1 Button Stack Duplication (6 files)

Across `controls/button.d`, `controls/hover_button_system.d`,
`controls/internal/button_support.d`, `widget/button_comp.d`,
`widget/internal/button_system.d`, and `widget/internal/press_support.d`:

- **`AnimatedHoverButtonSystem` (`controls/hover_button_system.d:170-430`) vs
  `ButtonSystem` (`widget/internal/button_system.d:86-420`)**: duplicate
  `onRegister`/`onUnregister`/`onWidgetReleased`/`ensureAnimTimer` timer
  lifecycle, primary-button press/release hit-testing
  (`handleMouseButtonDown`, `handleMouseButtonUp`, `handleWindowMouseLeave`),
  and `postLayout` invisible-button cleanup.
- **`ButtonFace` (`controls/common.d:30`) vs `ButtonBaseConfig`
  (`controls/common.d:41`)**: duplicate the same styling fields (`colors`/3
  `ColorF`s, `cornerRadius`, `borderWidth`, `fontSize`, `padding`), requiring
  `applyButtonBaseFace` (`controls/internal/button_support.d:177-188`) solely
  to convert one into the other.
- **`ButtonConfig` (`controls/button.d:33`) and `HoverButtonConfig`
  (`controls/hover_button_system.d:38`)**: both alias `ButtonBaseConfig`.
- **Payoff**: Resolving `hover_button_system.d` (Section 1.1) lets
  `controls/internal/button_support.d`, `ButtonBaseConfig`, and the template
  parameter on `PressTracker!C` collapse directly into `ButtonBuilder` and
  `ButtonSystem`.

### 3.2 Key-Chord & Shortcut Boilerplate Duplication

- **`KeyShortcut` (`events/keyboard.d:15-37`) vs `KeyChord`
  (`commands/package.d:52-59,164-169`)**:
  - Identical 3 fields (`Keycode key`, `Scancode scancode`, `ushort mods`) and
    modifier-group matching (`modGroupsEqual`/`modGroupsFromMods`).
  - Subtle divergence: `KeyShortcut.matches` (L32) checks
    `ev.keyData.key != key && ev.keyData.scancode != scancode` without guarding
    `Keycode.unknown`/`Scancode.unknown`, whereas `chordMatches` guards both.
  - `KeyShortcut` is used in only 3 files (`utils/debugdraw.d`,
    `utils/screenshot.d`, `widget/internal/dialog_layer_system.d:76`).
  - **Recommendation**: Unify into a single `KeyChord` in
    `yguilib.events.keyboard` with `matches(in AppEvent.KeyData)` and
    `matchesKeyDown(in AppEvent)`.
- **`DebugDrawController.matchesAnyShortcut` (`utils/debugdraw.d:172-179`) vs
  `ScreenshotController.matchesAnyShortcut` (`utils/screenshot.d:112-119`)**:
  identical helper plus identical `fShortcuts`/`withShortcut`/default-fallback
  builder boilerplate.

### 3.3 Test Host Duplication

- **`DummyWidgetSystemHost`** (`controls/testing.d:67-166`) vs
  **`MockWidgetSystemHost`** (`widget/test_fixture.d:28-105`):
  - Both duplicate `sentEvents`, `registry`, `evId()`, `controllers`/`views`
    (`ObjectRegistry`), and all `FocusControl` methods (`focusWidget`,
    `focusGroupWithName`, `focusedWidget`, `focusVisible`, `clearFocus`).
  - `DummyWidgetSystemHost` is a strict superset (adds `activeTimers`,
    `timerMeta`, `nextTimerId`).
  - **Recommendation**: Unify into one `package(yguilib)` test host in
    `widget/test_fixture.d` and delete `controls/testing.d` (~85 duplicate lines
    removed).

### 3.4 Axis Geometry Duplication

- **`controls/internal/axis.d`** (`struct Axis`, L10-95) vs
  **`widget/internal/layout_axis.d`** (free functions, L8-101):
  - Both project 2D coordinates/sizes onto main/cross axes keyed on
    `bool isRow`.
  - Both are `package(yguilib):` internal modules. Consolidate shared axis
    geometry helpers in `yguilib.internal.common` or
    `widget/internal/layout_axis.d`.

### 3.5 Other Internal Duplications

- **`widget/internal/text_input_key_system.d:45-62` vs
  `widget/internal/scroll_textbox_key_system.d:56-100`**: identical `keyDown`
  guard, `scopeRootFromRoot(ctx.root)`, and `res.effects.update ->
  h.sendAppEvent(AppEvent.makeNoRepeatUpdate())` dispatch.
- **`widget/widget_view.d:237-241`**: `private string objectName(string)`
  duplicates `yguilib.serhelpers.shortTypeName` (already used in
  `widget/package.d:8`).
- **`video/helpers.d:5`**: `progressMaxMs(durationUs, fps)` duplicates
  `VideoTransport.lastFramePtsUs() / 1000` (`video/transport.d:128-130`).

### 3.6 OpenGL / Render Internal Duplication

- **Max target size query**: `Renderer.queryMaxTargetSize()`
  (`render/package.d:1398-1405`) and `OffscreenTarget.maxSize()`
  (`render/internal/offscreen.d:66-77`) are identical.
- **Texture filter/wrap setup (4 identical blocks)**: `GL_LINEAR` +
  `GL_CLAMP_TO_EDGE` in `render/internal/gl_util.d:518-521`
  (`uploadRgbaTexture`), `gl_util.d:586-589` (`allocRgbaTexture`),
  `gl_util.d:652-655` (`allocPlaneTexture`), and
  `render/internal/offscreen.d:195-198` (`allocateTargetTexture`). Extract a
  small `setLinearClampParams()` helper in `gl_util.d`.
- **Dynamic VBO grow-or-orphan + `glBufferSubData`**: duplicated in
  `render/internal/gl_util.d:137-147` (`uploadAndDrawDynamic`) and
  `gl_util.d:248-262` (`uploadAndDrawIndexedQuads`). Extract
  `uploadDynamicBuffer()` in `gl_util.d`.
- **Test util alias**: `render/internal/gl_test_util.d:98-108` defines both
  `px(int x, int y)` and `readAt(int x, int y)` where `px` only calls `readAt`.

### 3.7 Dead / Unused Symbols

| Symbol | Location | Status |
|---|---|---|
| `StopWatchNs`, `Timer`, `DeltaTimer` | `yguilib/timers.d:170-316` | 0 callers outside own unittests (~275 LOC incl. tests) |
| `DefaultWidgetViewController` | `widget/widget_view.d:84-89` | 0 references anywhere |
| `ViewComponent.trackedModels` | `widget/package.d:72` | Unused `TODO` field, 0 references |
| `findTopmostWithComponent` | `widget/visible.d:31-50` | 0 callers outside own unittest |
| `UiSystem.eventStatsEnabled` | `yguilib/uisystem.d:100-101` | 0 external callers |
| `alias Color = ColorF` | `render/render_types.d:53` | 0 callers outside own unittest |
| `alias defaultScaling = displayScaling` | `render/package.d:174` | Test-only (`package_test.d:90,141`) |
| `Renderer.createFontFromFile` | `render/package.d:654` | 0 callers anywhere |
| `Renderer.createFontFromMemory` | `render/package.d:638` | Test-only (`package_test.d:361`) |
| `Renderer.drawTexture` | `render/package.d:1085` | Test-only (`package_test.d:908`) |
| `yguilib_sdl3_ttf_render_text_blended` | `clibs/sdl3_ttf.d:87` | Test-only oracle (`package_test.d:894`) |
| `VideoFrame.dmaPlanes`, `drmFourcc`, `VideoFrameStorage.dmaBuf` | `video/frame.d:35,45-50,70-71` | Unused; adds 76B per frame copied in `RingBuffer!VideoFrame` |
| `VideoTransport` | `video/transport.d` | Used only by `guidemo` (not `yvidtrim`); keep only if intended as public sample utility |

---

## 4. Suggested Execution Roadmap

1. **Phase 1 — Quick Wins (Dead Code & Internal Cleanup, Low Risk)**
   - Delete dead symbols (`timers.d` unused classes, `DefaultWidgetViewController`,
     `ViewComponent.trackedModels`, `findTopmostWithComponent`, `Color`,
     `defaultScaling`, `createFontFromFile`, unused `VideoFrame` DMA-BUF fields).
   - Move `render/*_test.d` and `gl_test_util.d` from `yguilib_src` to
     `yguilib_test_src` in `yguilib/meson.build`.
   - Extract `gl_util.d` helpers (`setLinearClampParams`,
     `uploadDynamicBuffer`, shared max target size) and tighten `private:` /
     `package(yguilib.render)` visibility.
   - Unify `DummyWidgetSystemHost` and `MockWidgetSystemHost` into
     `widget/test_fixture.d` and remove `controls/testing.d`.

2. **Phase 2 — Module Consolidation & Placement Fixes (Medium Risk)**
   - Merge tiny modules: `texthelpers.d` -> `internal/memstats.d`, `assets.d` ->
     `internal/assets.d`, `common.d` + `render/colors.d` -> `render/render_types.d`,
     `timercontrol.d` -> `timers.d`, `events/builder.d` -> `events/package.d`,
     `widget/component.d` -> `widget/package.d`, remove `video/helpers.d`.
   - Move internal-only modules: `allochelpers.d` -> `internal/allochelpers.d`,
     `serhelpers.d` -> `internal/serhelpers.d`, `render/font_manager.d` ->
     `render/internal/font_manager.d`, `VideoEos` -> `video/frame.d`.
   - Move `controls/{common,composite_view,control_events}.d` into
     `controls/internal/` and inline the 8 `registerXxxEvents` wrappers.

3. **Phase 3 — API & Abstraction Simplification (Higher Impact)**
   - Collapse `UiSystem` / `WidgetSystemHost` unused sub-interfaces (5 removed)
     and collapse `CommandRegistry` + `CommandRegistryImpl` into a single
     `final class`.
   - Unify `KeyShortcut` and `KeyChord` into `events/keyboard.d`.
   - Resolve `controls/hover_button_system.d` (move to `guidemo` or merge into
     `ButtonSystem`), promote `ButtonComponent` to a built-in `WidgetComponents`
     field, and collapse `button_support.d` / `ButtonBaseConfig`.
   - Unify `TextEditBuilder` and `TextInputBuilder` (clipboard shortcuts in
     `TextEditSystem`, delete `text_input_key_system.d`).
   - Standardize `Canvas.drawImageRegion` argument order (`dest, srcPx`) and
     default `tint` parameter to match `Renderer`.
   - Add `registerStandardControls(UiSystem)` and simplify `WidgetBuilder`
     component setters via `isBuiltinComponent!C`.
