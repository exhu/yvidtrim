---
name: gui-widget
description: >-
  Define, scaffold, refactor, and audit GUI widgets, composite controls, and
  views (WidgetBuilder, fluent builders, ViewComponent event routing,
  ModelStore sync, ECS WidgetComponents), and write or change controllers.
  Use when constructing new widgets, pages, or views, when writing or editing
  a Controller, its handleEvent/onModelsChanged/onTimer, View/Controller wiring,
  or animation timers, when changing Widget, WidgetComponents, or constructor
  signatures, or when moving yguilib tests to WidgetFixture.
---

# GUI Widgets & Views (`gui-widget`)

This skill covers building and refactoring GUI hierarchies, reusable composite
widgets, and ECS-style interactive controls in `yguilib`, `guidemo`, and
`yvidtrim`: tier selection, controller rules, `WidgetBuilder` rules,
templates, refactoring workflow, and one D CLI tool.

---

## Core Helper Script

```bash
# Default: summary plus audit
rdmd .agents/skills/gui-widget/scripts/gui_widget.d

# Audit invariants and builder chains; list custom *Builder structs
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit --list

# Preview scaffolding for a new reusable widget (tiers: inline, view, system)
rdmd .agents/skills/gui-widget/scripts/gui_widget.d \
  --scaffold TransportBar --module yvidtrim.transport_bar --tier view --dry-run
```

---

## Choosing the Right GUI Construction Tier

Before writing code, select the pattern that matches the control's lifecycle:

```
+-----------------------------------------------------------------------------+
|                         Need to define a GUI item?                          |
+--------------------------------------+--------------------------------------+
                                       |
         +-----------------------------+-----------------------------+
         v                             v                             v
+-----------------+           +-----------------+           +-----------------+
| Tier 1: Inline  |           | Tier 2: View &  |           | Tier 3: ECS     |
| View Hierarchy  |           | Controller      |           | WidgetSystem    |
+-----------------+           +-----------------+           +-----------------+
| One-off header, |           | A specific,     |           | Generic visual/ |
| status bar, or  |           | reusable multi- |           | input behavior  |
| page section    |           | node control    |           | that any widget |
| bound to page   |           | with a model &  |           | can have; never |
| ModelReader.    |           | declared events |           | one control.    |
+-----------------+           +-----------------+           +-----------------+
| Example:        |           | Example:        |           | Example:        |
| DemoView.       |           | TabControl      |           | ShimmerSystem   |
| buildHeader()   |           | (tabcontrol.d)  |           | (guidemo)       |
+-----------------+           +-----------------+           +-----------------+
```

### Tier 1: Inline View Composition (`WidgetBuilder`)
Use for structural sections (headers, footers, cards, panels) inside a View or
Page class (see `source/guidemo/view.d`).
- For plain push buttons with press animation, disabled state, and optional
  auto-repeat, use `ButtonBuilder` (`yguilib.controls.button`). It needs no
  registration. `.hoverColors(bg, border)` adds a hover fade.
- To give another widget the same behavior, attach the components a button is
  made of: `PressAction` (event or command on press or release, repeat),
  `PressState`, `HoverState` and `StateLook` (colours by state, hover and press
  animation). Use raw
  `WidgetBuilder` + `.onMouseDown(...)`/`.onMouseUp(...)` only for custom
  clickable surfaces that should not have button press behavior.
- Size text buttons to their caption: use `.sizing(SizeOptions()
  .withAutoWidth().withMinWidth(w).withFixedHeight(h))`
  (`yguilib.controls.options`), not `SizeOptions.fixed(w, h)`, which can cut
  the caption short ("Selec..."). Keep `SizeOptions.fixed` for icon buttons.
  Raw `WidgetBuilder` labels use `.autoWidth()`, `.minWidth(w)` and so on.
- A label whose caption changes among known values (e.g. a combobox) lists
  them in `TextLabel.sizeCaptions`: the auto width fits the widest, so a
  change does not resize the widget.
- Construct widgets with `WidgetBuilder.make(ui)`.
- Store references only to widgets mutated in `update()`.
- Synchronize state in `View.update()` using `ModelReader!M.changed()`.
  Observed state lives in a `VersionedModel` registered in `ModelStore`
  (`registerShared` / `registerForWidget`; see `AGENTS.md`). Writers hold
  `ModelHandle!M` and change shared models in event handlers,
  `Controller.onModelsChanged()`, and timers, never in Phase 3 view callbacks
  (`watchWidgetView`, `watchControllerView`), which copy models to widgets.
  A view may change there only a model that nothing else reads.
- Wire the View to its Controller as described in
  [Controllers](#controllers-wiring-events--timers).

### Tier 2: Reusable Composite Widget (`*Builder` + `WidgetView`)
Use for multi-widget controls that encapsulate child widgets, translate child
events, or synchronize dynamic children via `WidgetArrayProvider`,
`ScrollableArea`, or `VirtListProvider` (see
`yguilib/source/yguilib/controls/tabcontrol.d` and `virtlist.d`).
- Define a `*Style` or `*Config` struct for visual defaults. Built-in
  `yguilib` widget look (colors, sizes, radii, paddings, `*Style` structs)
  lives in `yguilib.style`, not in `yguilib.common` or per module; app
  widgets may still define their own `*Style`.
- Define a fluent `*Builder` struct with
  `build(UiSystem ui, Widget parent, RectF rect)` (no default parameter
  values; see `codestyle.md`).
- Sized control builders take `sizing(SizeOptions)`
  (`yguilib.controls.options`). `ButtonBuilder`, `CheckboxBuilder`,
  `ComboBoxBuilder` and `TextInputBuilder` take visibility, focus, anchor and
  tooltip as `options(ControlOptions)`; `ButtonBuilder` and `CheckboxBuilder`
  take an event or command as `activation(ActivationOptions)`. Each call
  replaces the whole struct.
- Composite controls share `build(UiSystem ui, Widget parent, RectF rect)`;
  one that needs a `UiRegistry` takes it as `.registry(UiRegistry)`.
- Inside `yguilib`, share builder code by composition (structs and functions),
  never D mixin templates:
  - `controls.internal.common`: `ControlBase` (name, sizing, root widget),
    `EventChoice`, `applyFace`, `identityEventMap`, `attachRenamedView`,
    `fullWindowLayerBuilder`.
  - `controls.internal.composite_view`: `ModelBinding!M`, `findBuilderView`.
  - `controls.button`: `buildArrowButton`; `controls.scrollbars`:
    `buildAttachedScrollbar`.
- Attach `.viewEvents(renameMap)` (`EventIdMap`) and `.viewName(widgetViewName)`
  to the root widget so child `MouseEvent` triggers bubble up and get
  translated by `WidgetView`.
- Pass user data through `ViewArguments` (examples: `checkbox.d` with
  `checkbox_view.d`, `tabcontrol.d`; `--tier view` scaffolds this pattern):
  - `.declareModel(param, ui.getModels().idFromType!M())` and
    `.argModel(param, model)`: the model the control needs and its instance.
    The type is registered once at startup (`ui.getModels().register!M(name)`).
    `WidgetBuilder.build()` asserts that every declared model is passed and
    has the declared type.
  - `.declareEvent(id)` and `.argEvent(id, userEvent)`: the event the control
    sends and the user event it becomes. An unmapped event keeps its declared
    id, a null user event suppresses it. Declare typed events as
    `ViewEventDef!Payload` fields of the event set.
  - The view controller handles the internal event (identity-mapped or renamed
    at the root by `viewEvents`), then sends the declared one from the root
    with `passViewEvent`. Who changes the model depends on the value:
    - A value the app should approve (checkbox state, edited text): the user's
      controller changes it on the event, or not; the view shows the model in
      its `update()`.
    - A selection or scroll position (`TabsModel`, `ComboBoxModel`,
      `ScrollbarModel`, `VirtListModel`): the control's controller changes it
      in its event handler, then sends the event.
  - Use plain `renameIds` when renaming a child event is all that is needed.
- For keys of a control, set a `KeyEvents` component
  (`yguilib.widgets.input_comp`) instead of writing a `WidgetSystem`: each
  `Binding` sends a view event without payload from the owner or `target`.
  `capturesFocused` takes keys before controllers while focus is inside;
  `worksUnfocused` takes them after controllers when no focused control does
  (`isPreferred` picks among several); `isActive = false` ignores it.
  `anyKey` is sent for every key without a binding (e.g. to close an overlay).
  Examples: `tabcontrol.d`, `scrollable_textbox.d`.
- For an Alt+letter shortcut of a control in a dialog, call `.accessKey('c')` on
  `ButtonBuilder` or `CheckboxBuilder`. For a text field or combobox put it on
  the label, with the widget that the `build()` of the field returned:
  `label.components.accessKey = AccessKey.focusing('t', field)`
  (`yguilib.widgets.input_comp`). Captions stay plain: `AccessKeySystem`
  underlines the letter while Alt is held. Choose a letter of the caption that
  no other control of the same dialog (or tab page) has; a shared key only moves
  the focus between its controls. Examples: `dialogs_page.d` (guidemo),
  `overlays.d` (yvidtrim).
- Inside `yguilib`, reuse shared composite helpers from
  `yguilib.controls.internal.composite_view` and register the `WidgetView` +
  `WidgetViewController` pair once at startup (see `registerWidgetViewPair` in
  `yguilib.controls.internal.common`; both are `package(yguilib)`). Look up a
  registered view with `findWidgetView` from `yguilib.widgets.widget_view`.

### Tier 3: Generic Behavior (`*Component` + `WidgetSystem`)
Use for generic per-widget behavior or animation that any widget can have
(focus, hover, press, state colours).
- **Never for one control**: a checkbox, switch or radio is a widget tree of
  generic components with a `WidgetView`, controller and model (Tier 2),
  without its own component or system (`codestyle.md` section 5).
- **Built-in `yguilib` components & systems**: put the component in
  `yguilib/source/yguilib/widgets/` as a dedicated field on `WidgetComponents`
  (set via `WidgetBuilder.component(comp)`, which writes built-in fields, or
  a dedicated fluent setter), put its `WidgetSystem` in
  `yguilib/source/yguilib/widgets/internal/`, and draw it in
  `WidgetPainterSystem` if it needs custom rendering. Keep `yguilib.widgets`
  free of `yguilib.controls` imports; place code shared across `yguilib`
  packages in `yguilib.common` (public API) or `yguilib.internal.common`
  (internal-only) instead of duplicating it.
- Built-in widget look (colors, sizes, radii, paddings, `*Style` structs)
  lives in `yguilib.style`, not in `yguilib.common` or per module; app
  widgets may still define their own `*Style`.
- **Colors & relief**: colors are `ThemeColor`s (`yguilib.theme`) looked up
  when painted: use a `ColorRole`, `ThemeColor.fromPair(dark, light)` for a
  one-off color (`light` serves both light themes), and a plain `ColorF` only
  for what must look the same in all themes (e.g. over the video). Raised and
  sunken faces set `Background.relief` (`reliefRaised`, `reliefSunken` in
  `yguilib.style`), which only the painter turns into shading
  (`ControlLook.relief`; `flat` ignores it).
- **User / application extensions**: `CustomDraw` and custom components
  (`WidgetComponents.set`/`get`/`has` via `WidgetBuilder.component(...)`) are
  for application-defined extensions, not `yguilib`-provided widgets.
  `CustomDraw` resolves colors with `ui.getTheme().colorFrom(...)`; never
  copy a resolved color into a widget.
- Define `final class MyComponent : WidgetComponent`.
- Process visible widgets with the component in a `WidgetSystem` across
  `SystemPhase.event | SystemPhase.preLayout | SystemPhase.postLayout`
  (plus `SystemPhase.update` for non-timed Phase 2a `update(ctx)` work).
  In `preLayout` iterate `ctx.getPreLayoutWidgets()`, not
  `ctx.visibleWidgets`, which lacks clipped and zero-sized widgets.
- For smooth animations, call `requestFrame(displayFps)`, step them by
  `time.dtSec` in `onFrame(ctx, time)` and request again only while some are
  running. Never request inline per-`mouseMotion` renders (latch sub-frame
  hover pulses if hover-animated).

---

## Controllers: Wiring, Events & Timers

### View/Controller Wiring
- Register the model in `ModelStore` (`registerShared` / `registerForWidget`)
  to obtain a `ModelHandle!M` (writer) and `.reader()` (`ModelReader!M`,
  read-only). Create `View(ui, reader)`, then `Controller(ui, handle, view)`,
  and subscribe with `watchController` / `watchWidgetView` /
  `watchControllerView`.
- Controllers never create their View or touch `App`/`Window`; `main()` calls
  `app.withRootWidget(view.getRootWidget())`. This keeps controllers
  headless-testable with `makeHeadlessUiSystem()` (`yguilib.uisystem`).

### Event Handling
- `Controller.handleEvent(in AppEvent ev)` returns `bool` (`true` = consumed,
  stopping propagation to older controllers and bubble widget systems). Return
  `false` for unhandled events.
- Quit on unconsumed `windowClose`/`appQuit` is handled by the dispatcher; call
  `requestQuit()` to stop the main loop explicitly.

### Update Phases
- Phase 2a, model convergence: `Controller.onModelsChanged()` and
  `WidgetSystem.onModelsChanged()` (plus `SystemPhase.update` when
  `requestSystemUpdate()` is pending). `ModelStore` selectively wakes only
  subscribers of committed slots in bounded passes (max 4). Change shared
  models here (or in event handlers / timers), never in Phase 3 view callbacks,
  which copy models to widgets.
- One-time requests in a model (scroll to X, items inserted): the model numbers
  them and each view remembers the last one it applied; views never clear them
  (examples: `VirtListModel`, `ScrollableTextBoxModel`).
- Phase 2b, due timers, then requested frames: `void onTimer` and
  `void onFrame` of `Controller` and `WidgetSystem`, followed by a guarded
  convergence pass for same-step timed mutations.

### Frames & Timers
- Short, smooth animations (press, hover, fade) use `requestFrame(maxFps)`
  and `onFrame`. A request lasts one frame, so there is nothing to stop.
  `displayFps` follows the display; a number limits the rate.
- Slow or long-running changes (busy spinner, caret blink) and real deadlines
  use `startTimer`/`stopTimer`: every frame redraws the whole window.
- Stop each timer when idle, so `SDL_WaitEvent` sleeps at 0% CPU.

---

## `WidgetBuilder` Rules & Invariants

Every widget constructed via `WidgetBuilder` (`yguilib.widgets.builder`) must
follow these rules:

1. **Always Name Every Widget (`.name("...")`)**:
   - Every widget in a view tree must have a non-empty, descriptive `camelCase`
     name (e.g., `.name("header")`, `.name("headerTitleBox")`).
   - Composite builders should derive child names from the root name (e.g.,
     `rootName ~ "LeftBtn"`, `rootName ~ "Viewport"`).
   - Unit tests verify this invariant recursively with `verifyAllNamed(root)`.

2. **Use `UiSystem` for ID Allocation**:
   - Always start chains with `WidgetBuilder.make(ui)`.
   - Use `.child((WidgetBuilder b) { ... })` or `.children(...)` for nested
     children (the `UiSystem` context propagates automatically).

3. **Pair Geometry with Explicit Sizing in Flex Containers**:
   - Call `.pos(...)`, `.size(...)`, `.bounds(...)`, or `.rect(...)` when
     setting geometry explicitly.
   - Inside `.flexRow()` or `.flexColumn()` parents, explicitly specify
     the child's sizing mode:
     - `.fixedSize(w, h)` / `.fixedWidth(w)` / `.fixedHeight(h)` for fixed
       pixel dimensions.
     - `.autoSize()` for text labels or shrink-wrapped containers.
     - `.fractionWidth(wFr)` / `.fractionHeight(hFr)` to fill remaining flex
       space (often paired with `.minWidth(1.0f)` / `.minHeight(1.0f)` for
       scrollable viewports).

4. **Use Correct `WidgetUpdateScope` When Mutating Widgets**:
   - `WidgetBuilder.build()` automatically calls
     `widget.update(WidgetUpdateScope.parentView)`.
   - In `View.update()` or `onTimer` animations, assign fields directly and call
     `widget.update(scope)` (guarding with `assignIfChanged` from
     `yguilib.widgets.widget_sync` in hot paths or every-frame syncs). For a
     single caption, `visible` or `inputEnabled` change, call `updateCaption`,
     `updateVisibility` or `updateInputEnabled` from the same module instead:
     - `components.textLabel.caption = v` -> `WidgetUpdateScope.content`
     - `components.background.color = v`, `components.border.color = v`,
       `components.textLabel.color = v`, `inputEnabled = v` ->
       `WidgetUpdateScope.visuals`
     - Toggling `visible = v`, `components.scrollableArea.offset = v`, or
       changing geometry/layout properties (`rect.x/y/width/height`,
       `flexContainer.alignItems`) -> `WidgetUpdateScope.layout`. Never use
       `WidgetUpdateScope.visuals` after mutating `rect`: `visuals` does not
       set `layoutDirty`, leaving cached `VisibleWidget.absRect` stale in
       `WidgetSystemPipeline` until an unrelated layout pass (e.g. scrolling).
   - Debug builds log `Missed update: ...` when a field changed without a wide
     enough `update()`. In view tests use `UpdateChecker`
     (`yguilib.widgets.update_checker`): `settle(root)`, change the model,
     `view.update()`, `assertNoneMissed(root)`.

5. **Threading & Null Safety**:
   - Never construct or mutate widgets outside the main thread.
   - Enforce `assert(ui !is null)` and `assert(parent !is null)` (unless
     `parent` or `registry` is explicitly documented as nullable for headless
     tests).
   - Add `invariant { assert(root !is null); }` on View/Page classes.

---

## Standard Patterns & Code Templates

### Pattern 1: View Section Method (like `DemoView.buildHeader`)
```d
void buildHeader(UiRegistry registry) {
  auto header = WidgetBuilder.make(ui)
    .parent(view)
    .name("header")
    .pos(20, 12)
    .fixedSize(1240, 48)
    .paddingVh(0, 14)
    .flexRow()
    .gap(12.0f)
    .justify(JustifyContent.start)
    .alignItems(AlignItems.center)
    .roundBg(ThemeColor.fromRole(ColorRole.surface))
    .bgRadius(6.0f)
    .border(ThemeColor.fromRole(ColorRole.border))
    .borderWidth(1.0f)
    .build();

  auto titleBox = WidgetBuilder.make(ui)
    .parent(header)
    .name("headerTitleBox")
    .flexColumn()
    .gap(2.0f)
    .justify(JustifyContent.center)
    .alignItems(AlignItems.start)
    .autoSize()
    .build();

  WidgetBuilder.make(ui)
    .parent(titleBox)
    .name("headerTitle")
    .autoSize()
    .text("Title Text")
    .textColor(ThemeColor.fromRole(ColorRole.text))
    .fontSize(16.0f)
    .build();
}
```

### Pattern 2: Fluent Custom Widget Builder (`*Builder`)
`PressAction` (`yguilib.widgets.input_comp`) makes the widget react to clicks
and, when focused, to Enter/Space. For a plain push button use `ButtonBuilder`.
```d
struct MyWidgetStyle {
  float width = 120.0f;
  float height = 32.0f;
  float cornerRadius = 6.0f;
  ThemeColor bg = ThemeColor.fromRole(ColorRole.controlBg);
  ThemeColor border = ThemeColor.fromRole(ColorRole.controlBorder);
  ThemeColor text = ThemeColor.fromRole(ColorRole.text);
}

struct MyWidgetBuilder {
  ref MyWidgetBuilder name(string wName) return {
    widgetName = wName;
    return this;
  }

  ref MyWidgetBuilder style(in MyWidgetStyle s) return {
    cfg = s;
    return this;
  }

  ref MyWidgetBuilder event(EventId evId) return {
    actionEvent = evId;
    return this;
  }

  /// Builds the widget tree. `parent` may be null in tests.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    const string rootName = widgetName.length > 0 ? widgetName : "myWidget";
    auto action = new PressAction();
    action.event = actionEvent;

    return WidgetBuilder.make(ui)
      .parent(parent)
      .name(rootName)
      .rect(rect)
      .fixedSize(cfg.width, cfg.height)
      .roundBg(cfg.bg)
      .bgRadius(cfg.cornerRadius)
      .border(cfg.border)
      .borderWidth(1.0f)
      .text(rootName)
      .textColor(cfg.text)
      .fontSize(13.0f)
      .textAlign(TextLabel.Alignment.center)
      .handleInput(true)
      .focus(false)
      .component(action)
      .build();
  }

private:
  MyWidgetStyle cfg;
  string widgetName = null;
  EventId actionEvent;
}
```

### Pattern 3: Headless Unit Test for Widget Construction
Always include a `unittest` block verifying layout components and widget names:
```d
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.layout_comp : SizingMode;

  auto ui = makeHeadlessUiSystem();
  const actionEv = ui.getEvents().register("test.myWidgetAction");
  MyWidgetBuilder b;
  auto root = b
    .name("testControl")
    .event(actionEv)
    .build(ui, null, RectF(0, 0, 120, 32));

  assert(root !is null);
  assert(root.name == "testControl");
  assert(root.components.size !is null);
  assert(root.components.size.width.mode == SizingMode.fixed);

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(root);
}
```

---

## Refactoring `Widget` and `WidgetComponents`

Applies to changes in `Widget`, `WidgetComponents`, `WidgetBuilder`, and
hierarchy lifecycles (`Widget.addChild`, `Widget.name`, constructors,
`dumpTree`).

```bash
# 1. Map affected call sites before changing a constructor or property
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --summary --widgets
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --components

# 2. Find types with more than one constructor
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --constructors

# 3. Find tests that still call `new Widget(...)` directly
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --tests
```

### `WidgetFixture` (inside `yguilib` only)

`WidgetFixture` (`yguilib/source/yguilib/widgets/test_fixture.d`) creates
widgets and configures components in unit tests without manual ID juggling or
constructor coupling. It is declared `version (unittest):` and
`package(yguilib):`, so `guidemo` and `yvidtrim` tests cannot import it; they
use `makeHeadlessUiSystem()` with `WidgetBuilder`. Migrate `yguilib` hits from
`--tests` before changing constructor signatures.

```d
import yguilib.render.render_types : ColorF, RectF;
import yguilib.widgets.drawing_comp : Background;
import yguilib.widgets.layout_comp : AlignItems, JustifyContent;
import yguilib.widgets.test_fixture : WidgetFixture;

unittest {
  auto fix = new WidgetFixture();

  // Automatic sequential IDs, parent-child wiring
  auto root = fix.makeRootWithRect(RectF(0, 0, 640, 480));
  auto child1 = fix.makeChildWithRect(root, RectF(10, 10, 100, 50));
  auto child2 = fix.makeChildWithBounds(root, 50, 60, 200, 100);

  // Component setup (all arguments are explicit)
  fix.withBackground(
    child1, ColorF(0.2f, 0.4f, 0.6f, 1.0f), Background.Style.rect, 0.0f
  );
  fix.withBorder(child1, ColorF(1, 0, 0, 1), 2.0f);
  fix.withText(child1, "Label", ColorF(1, 1, 1, 1));
  fix.withFlexRow(root, 10.0f, JustifyContent.start, AlignItems.stretch);

  // Tree utilities
  assert(WidgetFixture.countNodes(root) == 3);
  assert(WidgetFixture.findById(root, child1.uId) is child1);
  assert(WidgetFixture.isChildOf(child1, root));
}
```

---

## Verification Workflow

After defining or modifying a GUI widget or view, run:

```bash
# 1. Audit widget invariants and WidgetBuilder chains
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit

# 2. Static checks, then build and run unit tests
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```

If modules were added, moved, or data flow changed, update `ARCHITECTURE.md`
(keep it under 300 lines).

---

## CLI Options Reference (`gui_widget.d`)

With no query flag, runs `--summary --audit`. Scans `yguilib/source`,
`yguilib/examples`, and `source`.

- `-a, --audit`: Check invariants (no `new Widget()`, no external
  `.children ~=`); violations exit `1`. Also warns about production builder
  chains without `.name(...)` or geometry/sizing (`.rect`, `.bounds`, `.pos`,
  `.size`, `.fixedSize`, `.fixedWidth`, `.fixedHeight`, `.autoSize`,
  `.fractionWidth`, `.fractionHeight`); warnings do not fail. The geometry
  check is a text heuristic.
- `-l, --list`: List custom `*Builder` structs and count builder chains.
- `-s, --summary`: Summary table of widgets and components.
- `-w, --widgets`: List `Widget` and `WidgetBuilder` call sites.
- `-c, --components`: List direct `WidgetComponents` accesses (the built-in
  fields are read from `widget.d`).
- `-k, --constructors`: List types with multiple constructors.
- `-t, --tests`: List unit tests that call `new Widget(...)` directly.
- `-j, --json`: Print summary counts as JSON (ignores other query flags).
- `-f, --filter <substr>`: Filter scanned files by path substring.
- `--scaffold <WidgetName>`: Generate a module with a headless `unittest`. DUB
  finds the new file by itself. Inside `yguilib`, move the generated `*Style`
  to `yguilib.style`.
- `--tier <inline|view|system>`: Scaffold template (default: `inline`).
  - `inline`: `*Style` and fluent `*Builder`.
  - `view`: composite control with a model, events, `WidgetView`, controller,
    registration function, `*Style` and `*Builder`.
  - `system`: generic component and an animating `WidgetSystem`, without a
    builder.
- `-m, --module <pkg.mod>`: D module name for scaffolding.
- `-o, --output <path>`: Output path (derived from the module if omitted).
- `-d, --dry-run`: Print generated code without writing to disk.
- `-h, --help`: Show usage information.
