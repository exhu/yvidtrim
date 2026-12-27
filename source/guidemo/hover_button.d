/**
 * hover_button.d - Reusable hover button widget tree & animation controller.
 *
 * TUTORIAL: WIDGET TREE & EVENT BUBBLING ARCHITECTURE
 * ---------------------------------------------------
 * This module demonstrates yguilib's View component and MouseEvent component
 * working together to create an encapsulated, reusable interactive button:
 *
 * +-------------------------------------------------------------------+
 * |                           Window View                             |
 * |                                                                   |
 * |   +-----------------------------------------------------------+   |
 * |   | Button Root Widget (empty container, Size, Anchor)        |   |
 * |   | components.view = View (renameIds: rawEnter -> enter)   |   |
 * |   |                                                           |   |
 * |   |   +---------------------------------------------------+   |   |
 * |   |   | Button Visual Child Widget                        |   |   |
 * |   |   | - components.background (round/rect color)        |   |   |
 * |   |   | - components.border     (width/color/radius)      |   |   |
 * |   |   | - components.textLabel  (caption/color/align)     |   |   |
 * |   |   | - components.mouseEvent (raw mouse triggers)      |   |   |
 * |   |   +---------------------------------------------------+   |   |
 * |   +-----------------------------------------------------------+   |
 * +-------------------------------------------------------------------+
 *
 * Event Flow:
 * 1. SDL emits raw mouse motion or button clicks.
 * 2. Unconsumed input events reach InputSystem in the bubble pass (after
 *    the controllers).
 * 3. InputSystem generates MouseEvent view events (e.g. "mouseEnter",
 *    "mouseLeave", "mouseDown", "mouseUp", "mouseMove") on the visual child.
 * 4. InputSystem.passEvent bubbles events upward through ancestor Views.
 * 5. Button Root Widget's View component matches renameIds:
 *    - Maps event id (e.g. rawEnter -> enter).
 *    - Updates event.view.viewWidget to point to the Button Root Widget.
 * 6. UiSystem.sendAppEvent dispatches the renamed event to controllers.
 * 7. HoverButtonController matches event.view.viewWidget against its managed
 *    button list and drives smooth visual animations.
 *
 * NON-MODAL CONTROLLER ANIMATION LIFECYCLE
 * ----------------------------------------
 * HoverButtonController is a non-modal controller that can service one or
 * multiple buttons concurrently. During active transitions (e.g. fading or
 * gradient play), it requests display frames via `requestFrame` and
 * steps the animations in `onFrame`. Once all buttons reach their resting
 * state (idle or fully hovered/pressed), it stops requesting, allowing the
 * application to sleep at 0% idle CPU.
 */
module guidemo.hover_button;

import std.math : PI, abs, sin;
import guidemo.common : lerpThemeColor, tintBg, tintHoverBg, tintPressBg;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.widgets.drawing_comp : applyBgAndBorderColors, applyRelief,
  Background, Border, TextLabel;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry,
  nullEventId;
import yguilib.render.render_types : ColorF, RectF, ReliefFill;
import yguilib.style : reliefRaised, reliefSunken;
import yguilib.theme : ColorRole, isThemeColorArg, ThemeColor;
import yguilib.timers : AnimationTimer, AnimationWrapMode, displayFps,
  FrameTime;
import yguilib.uisystem : makeHeadlessUiSystem, UiSystem;
import yguilib.widgets.widget : ViewComponent, Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.input_comp : MouseEvent;
import yguilib.widgets.layout_comp : Anchor, Dimension, Insets, Size,
  SizingMode;
import yguilib.widgets.tooltip_comp : Tooltip;

/// Widget construction styling options.
struct HoverButtonConfig {
  string text = "Button";
  ThemeColor normalBg = ThemeColor.fromRole(ColorRole.controlBg);
  ThemeColor borderColor = ThemeColor.fromRole(ColorRole.controlBorder);
  ThemeColor textColor = ThemeColor.fromRole(ColorRole.text);
  float cornerRadius = 6.0f;
  float borderWidth = 1.0f;
  float fontSize = 13.0f;
  Insets padding = Insets(6.0f, 14.0f, 6.0f, 14.0f);
  EventId actionEvent = nullEventId;
}

/// Event ids used internally by `HoverButtonBuilder` and
/// `HoverButtonController`.
struct HoverButtonEvents {
  EventId rawEnter;
  EventId rawLeave;
  EventId rawDown;
  EventId rawUp;
  EventId rawMove;
  EventId enter;
  EventId leave;
  EventId down;
  EventId up;
  EventId move;
}

private HoverButtonEvents ensureHoverButtonEvents(EventRegistry registry) {
  assert(registry !is null);
  return registry.hasSet!HoverButtonEvents()
    ? registry.set!HoverButtonEvents()
    : registry.registerSet!HoverButtonEvents("guidemo.hoverBtn");
}

/// Fluent builder for constructing hover button widget trees.
struct HoverButtonBuilder {
  HoverButtonConfig config;
  Size customSize = null;
  Anchor customAnchor = null;
  string widgetName = null;
  bool hasTooltip = false;
  string tooltipHint = null;

  /// Sets the widget name.
  ref HoverButtonBuilder name(string buttonName) return {
    widgetName = buttonName;
    return this;
  }

  /// Sets the caption text.
  ref HoverButtonBuilder text(string caption) return {
    config.text = caption;
    return this;
  }

  /// Sets the background color.
  ref HoverButtonBuilder bg(C)(C color) return if (isThemeColorArg!C) {
    config.normalBg = color;
    return this;
  }

  /// Sets the border color and width.
  ref HoverButtonBuilder border(C)(C color, float width) return
  if (isThemeColorArg!C) {
    config.borderColor = color;
    config.borderWidth = width;
    return this;
  }

  /// Sets the corner radius.
  ref HoverButtonBuilder radius(float r) return {
    config.cornerRadius = r;
    return this;
  }

  /// Sets vertical and horizontal padding.
  ref HoverButtonBuilder padding(float vertical, float horizontal) return {
    config.padding = Insets.vh(vertical, horizontal);
    return this;
  }

  /// Sets the caption font size in points.
  ref HoverButtonBuilder fontSize(float pt) return {
    config.fontSize = pt;
    return this;
  }

  /// Sets the action event id emitted on click.
  ref HoverButtonBuilder action(EventId eventId) return {
    config.actionEvent = eventId;
    return this;
  }

  /// Sets the size policy.
  ref HoverButtonBuilder size(Size sz) return {
    customSize = sz;
    return this;
  }

  /// Sets a fixed size.
  ref HoverButtonBuilder fixedSize(float w, float h) return {
    customSize = Size.fixed(w, h);
    return this;
  }

  /// Sizes the button to its content.
  ref HoverButtonBuilder autoSize() return {
    customSize = Size.autoSize();
    return this;
  }

  /// Sets the anchor.
  ref HoverButtonBuilder anchor(Anchor a) return {
    customAnchor = a;
    return this;
  }

  /// Attaches a tooltip whose text is taken from the caption.
  ref HoverButtonBuilder captionTooltip() return {
    hasTooltip = true;
    tooltipHint = null;
    return this;
  }

  /// Attaches a tooltip showing `hintText`.
  ref HoverButtonBuilder tooltipText(string hintText) return {
    hasTooltip = true;
    tooltipHint = hintText;
    return this;
  }

  /**
   * Constructs the button widget tree.
   *
   * Returns: The root Widget with attached View component.
   */
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    const ev = ensureHoverButtonEvents(ui.getEvents());
    const float initW = rect.width > 0.0f ? rect.width : 100.0f;
    const float initH = rect.height > 0.0f ? rect.height : 36.0f;
    const string rootName = (widgetName.length > 0)
      ? widgetName
      : "hoverButton";

    EventIdMap renameMap;
    renameMap.set(ev.rawEnter, ev.enter);
    renameMap.set(ev.rawLeave, ev.leave);
    renameMap.set(ev.rawDown, ev.down);
    renameMap.set(ev.rawUp, ev.up);
    renameMap.set(ev.rawMove, ev.move);

    auto rootBuilder = WidgetBuilder.make(ui)
      .parent(parent)
      .name(rootName)
      .rect(rect)
      .viewEvents(renameMap);

    if (customSize !is null) {
      rootBuilder.component(customSize);
    }
    if (customAnchor !is null) {
      rootBuilder.component(customAnchor);
    }

    rootBuilder.child((WidgetBuilder cb) {
      buildVisualChild(cb, initW, initH, rootName, ev);
    });

    return rootBuilder.build();
  }

private:
  void buildVisualChild(
    WidgetBuilder cb,
    float initW,
    float initH,
    string rootName,
    in HoverButtonEvents ev
  ) {
    cb.name(rootName ~ "Label")
      .rect(RectF(0, 0, initW, initH))
      .fixedSize(initW, initH)
      .padding(config.padding);

    if (config.cornerRadius > 0.0f) {
      cb.roundBg(config.normalBg).bgRadius(config.cornerRadius);
    } else {
      cb.bg(config.normalBg);
    }

    cb.relief(reliefRaised, ReliefFill.vertical);

    if (config.borderWidth > 0.0f) {
      cb.border(config.borderColor)
        .borderWidth(config.borderWidth)
        .borderStyle(
          config.cornerRadius > 0.0f
            ? Border.Style.round
            : Border.Style.rect
        )
        .borderRadius(config.cornerRadius);
    }

    cb.text(config.text)
      .textColor(config.textColor)
      .fontSize(config.fontSize)
      .textAlign(TextLabel.Alignment.center)
      .onMouseEnter(ev.rawEnter)
      .onMouseLeave(ev.rawLeave)
      .onMouseDown(ev.rawDown)
      .onMouseUp(ev.rawUp)
      .onMouseMove(ev.rawMove);

    if (hasTooltip) {
      cb.component(Tooltip.withText(tooltipHint));
    }
  }
}

/// Convenience helper to create a hover button using explicit configuration.
Widget createHoverButton(
  UiSystem ui,
  Widget parent,
  RectF rect,
  in HoverButtonConfig config
) {
  HoverButtonBuilder b;
  b.config = config;
  return b.build(ui, parent, rect);
}

/// Controller-side animation and interactive options.
struct HoverAnimConfig {
  enum AnimStyle {
    fade,
    gradientPlay,
  }

  AnimStyle style = AnimStyle.fade;
  ThemeColor hoverBg = tintHoverBg(ColorF(0.28f, 0.48f, 0.85f, 1.0f));
  ThemeColor gradientAccentBg =
    tintHoverBg(ColorF(0.20f, 0.80f, 0.95f, 1.0f));
  ThemeColor pressBg = tintPressBg(ColorF(0.16f, 0.32f, 0.65f, 1.0f));
  ThemeColor hoverBorder = ThemeColor.fromRole(ColorRole.controlHoverBorder);
  float fadeSpeed = 3.5f;
  EventId actionEvent = nullEventId;
}

/**
 * Controller servicing hover and press visual animations for button views.
 * It only stores and mixes `ThemeColor`s, so a theme switch needs no action
 * here, neither at rest nor during an animation.
 */
final class HoverButtonController : DefaultController {
  struct ButtonEntry {
    Widget viewWidget;
    Widget visualWidget;
    HoverAnimConfig animConfig;
    ThemeColor normalBg;
    ThemeColor normalBorder;
    float hoverProgress = 0.0f;
    float pressProgress = 0.0f;
    float animPhase = 0.0f;
    AnimationTimer hoverTimer;
    AnimationTimer pressTimer;
    AnimationTimer gradTimer;
    bool isHovered = false;
    bool isPressed = false;
    bool hoverPulsePending = false;
    bool visualDirty = false;
    float cursorNormX = 0.5f;
    float cursorNormY = 0.5f;
  }

  enum float hoverPulsePeak = 0.75f;

  @disable this();

  /// Constructs the controller bound to `ui`.
  this(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    super(ui);
    fEvents = ensureHoverButtonEvents(ui.getEvents());
  }

  /// Registers `buttonView` for hover/press animation.
  void addButton(Widget buttonView, in HoverAnimConfig animConfig) {
    assert(buttonView !is null, "buttonView must not be null");
    assert(
      buttonView.getChildren().length > 0,
      "buttonView must contain a visual child widget"
    );

    auto visual = buttonView.getChildren()[0];
    ThemeColor normalBg = ThemeColor.fromRole(ColorRole.controlBg);
    if (visual.components.background !is null) {
      normalBg = visual.components.background.color;
    }

    ThemeColor normalBorder = ThemeColor.fromRole(ColorRole.controlBorder);
    if (visual.components.border !is null) {
      normalBorder = visual.components.border.color;
    }

    ButtonEntry entry;
    entry.viewWidget = buttonView;
    entry.visualWidget = visual;
    entry.animConfig = animConfig;
    entry.normalBg = normalBg;
    entry.normalBorder = normalBorder;
    const float speed = animConfig.fadeSpeed > 0.0f
      ? animConfig.fadeSpeed
      : 3.5f;
    entry.hoverTimer.start(1.0f / speed, AnimationWrapMode.once);
    entry.pressTimer.start(1.0f / (speed * 3.0f), AnimationWrapMode.once);
    entry.gradTimer.start((2.0f * PI) / 3.5f, AnimationWrapMode.loop);
    entry.gradTimer.setPaused(false);

    entries ~= entry;
  }

  /// Registers `buttonViews` with matching `animConfigs` (defaults when
  /// missing).
  void addButtons(
    Widget[] buttonViews,
    in HoverAnimConfig[] animConfigs
  ) {
    foreach (i, view; buttonViews) {
      const HoverAnimConfig cfg =
        (animConfigs !is null && i < animConfigs.length)
        ? animConfigs[i]
        : HoverAnimConfig();
      addButton(view, cfg);
    }
  }

  /// Unregisters `button`; null is ignored.
  void removeButton(Widget button) {
    if (button is null) {
      return;
    }
    import std.algorithm.mutation : remove;
    entries = entries.remove!(
      e => e.viewWidget is button || e.visualWidget is button
    );
  }

  override void onWidgetReleased(Widget w) {
    removeButton(w);
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.view) {
      const ptrdiff_t idx = findEntryIndex(ev.getView().viewWidget);
      if (idx >= 0) {
        return handleButtonEvent(entries[idx], ev);
      }
    }
    return super.handleEvent(ev);
  }

  override Effects onFrame(in FrameTime time) {
    const bool anyChanged = stepAnimation(time.dtSec);
    if (isAnyAnimating()) {
      requestFrame(displayFps);
    }
    return anyChanged ? Effects.withView() : Effects();
  }

  override void updateView() {
    foreach (ref entry; entries) {
      if (entry.visualDirty) {
        entry.visualDirty = false;
        applyVisualState(entry);
      }
    }
  }

private:
  ptrdiff_t findEntryIndex(Widget viewWidget) const {
    if (viewWidget is null) {
      return -1;
    }
    foreach (i, const ref e; entries) {
      if (e.viewWidget is viewWidget) {
        return i;
      }
    }
    return -1;
  }

  bool isAnyAnimating() const {
    foreach (const ref e; entries) {
      if (e.hoverPulsePending) {
        return true;
      }
      const float targetHover = e.isHovered ? 1.0f : 0.0f;
      const float targetPress = e.isPressed ? 1.0f : 0.0f;
      if (abs(e.hoverProgress - targetHover) > 0.001f ||
          abs(e.pressProgress - targetPress) > 0.001f) {
        return true;
      }
      if (e.animConfig.style == HoverAnimConfig.AnimStyle.gradientPlay &&
          (e.isHovered || e.hoverProgress > 0.001f)) {
        return true;
      }
    }
    return false;
  }

  void updateCursorNorm(ref ButtonEntry entry, in AppEvent ev) {
    const val = ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
    if (entry.visualWidget !is null &&
        entry.visualWidget.rect.width > 0.0f &&
        entry.visualWidget.rect.height > 0.0f) {
      import std.algorithm.comparison : clamp;
      entry.cursorNormX = clamp(
        val.localX / entry.visualWidget.rect.width, 0.0f, 1.0f
      );
      entry.cursorNormY = clamp(
        val.localY / entry.visualWidget.rect.height, 0.0f, 1.0f
      );
    }
  }

  HandleResult handleButtonEvent(ref ButtonEntry entry, in AppEvent ev) {
    bool consumed = false;
    const EventId id = ev.getView().id;

    if (id == fEvents.enter) {
      entry.isHovered = true;
      entry.hoverPulsePending = true;
      updateCursorNorm(entry, ev);
      consumed = true;
    } else if (id == fEvents.leave) {
      entry.isHovered = false;
      entry.isPressed = false;
      consumed = true;
    } else if (id == fEvents.down) {
      entry.isPressed = true;
      consumed = true;
    } else if (id == fEvents.up) {
      if (entry.isPressed) {
        entry.isPressed = false;
        triggerAction(entry);
      }
      consumed = true;
    } else if (id == fEvents.move) {
      updateCursorNorm(entry, ev);
      if (entry.animConfig.style == HoverAnimConfig.AnimStyle.gradientPlay &&
          entry.hoverProgress > 0.01f) {
        entry.visualDirty = true;
      }
      consumed = true;
    }

    if (consumed) {
      if (isAnyAnimating()) {
        requestFrame(displayFps);
      }
      return entry.visualDirty
        ? HandleResult.consumedView()
        : HandleResult.consumed();
    }

    return super.handleEvent(ev);
  }

  void triggerAction(ref ButtonEntry entry) {
    if (!entry.animConfig.actionEvent.isNull) {
      auto actionEv = ViewAppEventBuilder(entry.animConfig.actionEvent)
        .widget(entry.viewWidget)
        .build();
      getUiSystem().sendAppEvent(actionEv);
    }
  }

  bool stepAnimation(float dt) {
    bool anyChanged = false;

    foreach (ref entry; entries) {
      bool buttonVisualDirty = false;

      if (entry.hoverPulsePending && entry.hoverProgress >= hoverPulsePeak) {
        entry.hoverPulsePending = false;
      }
      const bool hoverForward = entry.isHovered || entry.hoverPulsePending;

      // Hover progress transition
      if (!entry.hoverTimer.isAtTarget(hoverForward)) {
        entry.hoverTimer.stepTowards(dt, hoverForward);
        entry.hoverProgress = entry.hoverTimer.getProgress();
        if (entry.hoverPulsePending &&
            entry.hoverProgress >= hoverPulsePeak) {
          entry.hoverPulsePending = false;
        }
        buttonVisualDirty = true;
      }

      // Press progress transition
      if (!entry.pressTimer.isAtTarget(entry.isPressed)) {
        entry.pressTimer.stepTowards(dt, entry.isPressed);
        entry.pressProgress = entry.pressTimer.getProgress();
        buttonVisualDirty = true;
      }

      // Gradient play oscillation while hovered or fading out
      if (entry.animConfig.style == HoverAnimConfig.AnimStyle.gradientPlay &&
          (entry.isHovered || entry.hoverPulsePending ||
            entry.hoverProgress > 0.001f)) {
        entry.gradTimer.update(dt);
        entry.animPhase = entry.gradTimer.map(0.0f, 2.0f * PI);
        buttonVisualDirty = true;
      }

      if (buttonVisualDirty) {
        entry.visualDirty = true;
        anyChanged = true;
      }
    }

    return anyChanged;
  }

  void applyVisualState(ref ButtonEntry entry) {
    ThemeColor targetHoverBg = entry.animConfig.hoverBg;

    if (entry.animConfig.style == HoverAnimConfig.AnimStyle.gradientPlay &&
        entry.hoverProgress > 0.01f) {
      const float wave = (
        sin(entry.animPhase + entry.cursorNormX * PI) + 1.0f
      ) * 0.5f;
      targetHoverBg = lerpThemeColor(
        entry.animConfig.hoverBg,
        entry.animConfig.gradientAccentBg,
        wave
      );
    }

    ThemeColor currentBg = lerpThemeColor(
      entry.normalBg,
      targetHoverBg,
      entry.hoverProgress
    );

    if (entry.pressProgress > 0.0f) {
      currentBg = lerpThemeColor(
        currentBg,
        entry.animConfig.pressBg,
        entry.pressProgress
      );
    }

    const ThemeColor currentBorder = lerpThemeColor(
      entry.normalBorder,
      entry.animConfig.hoverBorder,
      entry.hoverProgress
    );

    applyBgAndBorderColors(entry.visualWidget, currentBg, currentBorder);
    applyRelief(
      entry.visualWidget,
      reliefRaised + (reliefSunken - reliefRaised) * entry.pressProgress
    );
  }

  const HoverButtonEvents fEvents;
  ButtonEntry[] entries;
}

// Unit tests verifying HoverButtonBuilder, View event renaming, and controller.
unittest {
  import yguilib.commands.registry : CommandRegistry;
  import yguilib.controller : Controller;
  import yguilib.commands.context : InputContext, InputMode, InputStateModel;
  import yguilib.model_registry : ModelRegistry;
  import yguilib.model_store : ModelStore;
  import yguilib.object_registry : ObjectRegistry;
  import yguilib.style : makeThemeModel;
  import yguilib.theme : ThemeModel;
  import yguilib.settings : UiSettingsModel;
  import yguilib.timers : TimerId, TimerMode;
  import yguilib.widgets.widget_view : WidgetViewController, WidgetView;
  import yguilib.widgets.system : WidgetSystem;
  import yguilib.window : SystemCursor, Window, WindowMetricsModel;

  class TestUiSystem : UiSystem {
    AppEvent[] sentEvents;
    ThemeModel theme;
    UiSettingsModel settings;
    InputStateModel inputState;
    WindowMetricsModel windowMetrics;
    ModelStore modelStore;

    this() {
      theme = makeThemeModel();
      settings = new UiSettingsModel();
      inputState = new InputStateModel();
      windowMetrics = new WindowMetricsModel();
      modelStore = new ModelStore();
    }

    override ThemeModel getTheme() {
      return theme;
    }

    override ModelStore getModelStore() {
      return modelStore;
    }

    override UiSettingsModel getSettings() {
      return settings;
    }

    override InputStateModel getInputState() {
      return inputState;
    }

    override WindowMetricsModel getWindowMetrics() {
      return windowMetrics;
    }

    override void requestQuit() {}
    bool[TimerId] activeTimers;
    TimerId nextTimerId = 1;

    override void sendAppEvent(AppEvent ev) {
      sentEvents ~= ev;
    }
    override void requestSystemUpdate() {}
    override TimerId startControllerTimer(
      Controller target,
      uint intervalMs,
      TimerMode mode
    ) {
      const TimerId id = nextTimerId++;
      activeTimers[id] = true;
      return id;
    }
    override TimerId startSystemTimer(
      WidgetSystem target,
      uint intervalMs,
      TimerMode mode
    ) {
      const TimerId id = nextTimerId++;
      activeTimers[id] = true;
      return id;
    }
    override void stopTimer(TimerId id) {
      activeTimers.remove(id);
    }
    override bool isTimerActive(TimerId id) const {
      return (id in activeTimers) !is null;
    }
    const(Object)[] frameRequests;
    override void requestControllerFrame(Controller target, uint maxFps) {
      frameRequests ~= cast(Object) target;
    }
    override void requestSystemFrame(WidgetSystem target, uint maxFps) {
      frameRequests ~= target;
    }
    override bool isFrameRequested(const Object owner) const {
      foreach (o; frameRequests) {
        if (o is owner) {
          return true;
        }
      }
      return false;
    }
    override
    ObjectRegistry!WidgetViewController getWidgetViewControllers() {
      return null;
    }
    override ObjectRegistry!WidgetView getWidgetViews() {
      return null;
    }
    override void popController() {}
    override bool removeController(Controller c) {
      return false;
    }
    override void pushController(Controller c) {}
    override void setSystemCursor(SystemCursor cursor) {}
    override SystemCursor getSystemCursor() const {
      return SystemCursor.default_;
    }
    override void focusWidget(Widget w) {}
    override bool focusGroupWithName(string name) {
      return false;
    }
    override Widget getFocusedWidget() {
      return null;
    }
    override bool getFocusVisible() {
      return false;
    }
    override void clearFocus() {}
    override void enterCapturedMode(Widget target) {}
    override void leaveCapturedMode() {}
    override Widget getCapturedWidget() {
      return null;
    }
    override bool getTextInputActive() {
      return false;
    }
    override void setClipboardText(string text) {}
    override string getClipboardText() {
      return null;
    }
    override void registerWidgetSystem(WidgetSystem system) {}
    override void unregisterWidgetSystem(WidgetSystem system) {}
    override protected WidgetSystem findWidgetSystemByType(
      TypeInfo_Class type
    ) {
      return null;
    }
    override Window getMainWindow() { return null; }
    EventRegistry registry;
    override EventRegistry getEvents() {
      if (registry is null) {
        registry = new EventRegistry();
      }
      return registry;
    }
    UiSystem commandHost;
    override ModelRegistry getModels() {
      if (commandHost is null) {
        commandHost = makeHeadlessUiSystem();
      }
      return commandHost.getModels();
    }
    override CommandRegistry getCommands() {
      if (commandHost is null) {
        commandHost = makeHeadlessUiSystem();
      }
      return commandHost.getCommands();
    }
    override void pushInputContext(string name, bool blocksLower) {}
    override bool popInputContext(string name) {
      return false;
    }
    override bool hasInputContext(string name) const {
      return false;
    }
    override bool hasBlockingInputContext() const {
      return false;
    }
    override const(InputContext)[] getInputContexts() const {
      return null;
    }
    override InputMode getInputMode() {
      return InputMode.normal;
    }
    override void requestScreenshot(string path) {}
    override void mainEventLoop() {}
    override uint nextWidgetId() {
      return fNextWidgetId++;
    }
    override Widget makeWidget() {
      return new Widget(nextWidgetId());
    }
    override void releaseWidget(Widget w) {
      if (w !is null) {
        w.release();
      }
    }
    override float getPixelScaling() const {
      return 1.0f;
    }
    override bool isFullscreen() const {
      return fFullscreen;
    }
    override void setFullscreen(bool enabled) {
      fFullscreen = enabled;
    }
    override void setWindowTitle(string title) {
    }
    override string dumpInfo() {
      return "{}";
    }

  protected:
    override Widget layerWidgetFromType(TypeInfo_Class comp) {
      Widget* w = comp in layers;
      return (w is null || (*w).getReleased()) ? null : *w;
    }
    override void registerLayerWidgetWithType(Widget w, TypeInfo_Class comp) {
      layers[comp] = w;
    }

  private:
    Widget[TypeInfo_Class] layers;
    uint fNextWidgetId = 1;
    bool fFullscreen = false;
  }

  auto testUi = new TestUiSystem();
  const customActionEv =
    testUi.getEvents().register("test.hoverBtn.customAction");

  // Test 1: HoverButtonBuilder tree structure
  HoverButtonBuilder builder;
  auto btnRoot = builder
    .text("Click Me")
    .bg(ColorF(0.2f, 0.2f, 0.2f, 1.0f))
    .border(ColorF(0.4f, 0.4f, 0.4f, 1.0f), 1.0f)
    .radius(4.0f)
    .fixedSize(120.0f, 32.0f)
    .action(customActionEv)
    .build(testUi, null, RectF(10, 10, 120, 32));

  assert(btnRoot !is null);
  assert(btnRoot.components.view !is null);
  assert(btnRoot.components.size !is null);
  assert(btnRoot.getChildren().length == 1);

  auto child = btnRoot.getChildren()[0];
  assert(child.getParentView() is btnRoot);
  assert(child.inputEnabled);
  assert(child.components.background !is null);
  assert(child.components.border !is null);
  assert(child.components.textLabel !is null);
  assert(child.components.textLabel.caption == "Click Me");
  assert(child.components.mouseEvent !is null);

  // Test 2: View component renameIds configuration
  const hoverEv = testUi.getEvents().set!HoverButtonEvents();
  const renames = &btnRoot.components.view.renameIds;
  assert(*renames.lookup(hoverEv.rawEnter) == hoverEv.enter);
  assert(*renames.lookup(hoverEv.rawLeave) == hoverEv.leave);
  assert(*renames.lookup(hoverEv.rawDown) == hoverEv.down);
  assert(*renames.lookup(hoverEv.rawUp) == hoverEv.up);
  assert(*renames.lookup(hoverEv.rawMove) == hoverEv.move);

  // Test 3: HoverButtonController event handling and animation step
  HoverAnimConfig animCfg;
  animCfg.hoverBg = ColorF(0.4f, 0.6f, 0.9f, 1.0f);
  animCfg.actionEvent = customActionEv;

  auto controller = new HoverButtonController(testUi);
  controller.addButtons([btnRoot], [animCfg]);
  assert(controller.entries.length == 1);

  // Dispatch enter event to controller
  auto enterEv = ViewAppEventBuilder(hoverEv.enter)
    .widget(child)
    .viewWidget(btnRoot)
    .payload(MouseEvent.AppEventViewValue.packLocal(10.0f, 10.0f, 0, true))
    .build();
  auto res = controller.handleEvent(enterEv);
  assert(!res.effects.update && !res.effects.view && !res.effects.quit);
  assert(res.consume);
  assert(controller.entries[0].isHovered);
  assert(testUi.isFrameRequested(controller));

  // Advance animation step and sync view
  assert(controller.onFrame(FrameTime(0, 0.016f)).view);
  assert(controller.entries[0].hoverProgress > 0.0f);
  controller.updateView();

  // Dispatch leave event
  auto leaveEv = ViewAppEventBuilder(hoverEv.leave)
    .widget(child)
    .viewWidget(btnRoot)
    .build();
  controller.handleEvent(leaveEv);
  assert(!controller.entries[0].isHovered);

  // Test click sequence (down then up)
  testUi.sentEvents = null;
  auto downEv = ViewAppEventBuilder(hoverEv.down)
    .widget(child)
    .viewWidget(btnRoot)
    .build();
  controller.handleEvent(downEv);
  assert(controller.entries[0].isPressed);

  auto upEv = ViewAppEventBuilder(hoverEv.up)
    .widget(child)
    .viewWidget(btnRoot)
    .build();
  controller.handleEvent(upEv);
  assert(!controller.entries[0].isPressed);

  // Verify actionEvent was dispatched via uiSystem
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == customActionEv);
  assert(testUi.sentEvents[0].getView().widget is btnRoot);

  // Test 4: Gradient play animation and cursor tracking
  HoverAnimConfig gradCfg;
  gradCfg.style = HoverAnimConfig.AnimStyle.gradientPlay;
  gradCfg.hoverBg = ColorF(0.2f, 0.4f, 0.8f, 1.0f);
  gradCfg.gradientAccentBg = ColorF(0.1f, 0.9f, 0.8f, 1.0f);

  auto gradController = new HoverButtonController(testUi);
  gradController.addButtons([btnRoot], [gradCfg]);
  assert(gradController.entries.length == 1);

  gradController.handleEvent(enterEv);
  assert(gradController.isAnyAnimating());
  assert(gradController.onFrame(FrameTime(0, 0.016f)).view);
  gradController.updateView();
  assert(gradController.entries[0].animPhase > 0.0f);

  // Test mouseMove with cursor coordinate calculation
  auto moveVal = MouseEvent.AppEventViewValue.packLocal(50.0f, 15.0f, 0, true);
  auto moveEv = ViewAppEventBuilder(hoverEv.move)
    .widget(child)
    .viewWidget(btnRoot)
    .payload(moveVal)
    .build();
  auto moveRes = gradController.handleEvent(moveEv);
  assert(moveRes.effects.view);
  assert(moveRes.consume);

  // Test 5: Sub-frame curved sweep (enter + leave before tick) latches hover
  // pulse on all 3 touched buttons so every button visibly lights up and fades.
  Widget[3] sweepBtns;
  foreach (i; 0 .. 3) {
    HoverButtonBuilder sb;
    sweepBtns[i] = sb.fixedSize(80, 32).build(
      testUi,
      null,
      RectF(cast(float) (i * 90), 0, 80, 32)
    );
  }
  auto sweepCtrl = new HoverButtonController(testUi);
  sweepCtrl.addButtons(sweepBtns[], null);
  foreach (btn; sweepBtns) {
    sweepCtrl.handleEvent(ViewAppEventBuilder(hoverEv.enter)
      .widget(btn.getChildren()[0])
      .viewWidget(btn)
      .payload(MouseEvent.AppEventViewValue.packLocal(10.0f, 10.0f, 0, true))
      .build());
    sweepCtrl.handleEvent(ViewAppEventBuilder(hoverEv.leave)
      .widget(btn.getChildren()[0])
      .viewWidget(btn)
      .build());
  }
  assert(testUi.isFrameRequested(sweepCtrl));
  float[3] maxProgress = [0.0f, 0.0f, 0.0f];
  foreach (_; 0 .. 60) {
    sweepCtrl.onFrame(FrameTime(0, 0.016f));
    sweepCtrl.updateView();
    foreach (i; 0 .. 3) {
      if (sweepCtrl.entries[i].hoverProgress > maxProgress[i]) {
        maxProgress[i] = sweepCtrl.entries[i].hoverProgress;
      }
    }
  }
  foreach (i; 0 .. 3) {
    assert(maxProgress[i] >= HoverButtonController.hoverPulsePeak);
    assert(sweepCtrl.entries[i].hoverProgress == 0.0f);
  }
  assert(!sweepCtrl.isAnyAnimating());

  // Test onWidgetReleased removes button from controller
  gradController.onWidgetReleased(btnRoot);
  assert(gradController.entries.length == 0);
  assert(!gradController.isAnyAnimating());

  // Test 6: .captionTooltip() attaches Tooltip to visual child widget
  HoverButtonBuilder tb;
  auto tipRoot = tb
    .name("tipHoverBtn")
    .text("Hover Caption")
    .captionTooltip()
    .build(testUi, null, RectF(0, 0, 100, 32));
  assert(tipRoot.components.tooltip is null);
  auto tipVisual = tipRoot.getChildren()[0];
  assert(tipVisual.components.tooltip !is null);
  assert(
    tipVisual.components.tooltip.resolveText(tipVisual) == "Hover Caption"
  );

  HoverButtonBuilder tbCustom;
  auto tipCustomRoot = tbCustom
    .name("tipHoverBtnCustom")
    .text("Short")
    .tooltipText("Custom Hover Hint")
    .build(testUi, null, RectF(0, 0, 100, 32));
  auto tipCustomVisual = tipCustomRoot.getChildren()[0];
  assert(tipCustomVisual.components.tooltip !is null);
  assert(
    tipCustomVisual.components.tooltip.resolveText(tipCustomVisual) ==
      "Custom Hover Hint"
  );
}

// Colors follow a theme switch at rest and in the middle of an animation, and
// the resting colors come back unchanged after it.
unittest {
  import guidemo.common : tintBg;
  import yguilib.render.render_types : lerpColor;
  import yguilib.style : darkPalette, lightPalette;

  auto ui = makeHeadlessUiSystem();
  HoverButtonBuilder b;
  const bg = tintBg(ColorF(0.26f, 0.12f, 0.14f, 1.0f));
  auto root = b.bg(bg).build(ui, null, RectF(0, 0, 100, 36));
  auto visual = root.getChildren()[0];
  const restBorder = visual.components.border.color;
  auto ctrl = new HoverButtonController(ui);
  HoverAnimConfig cfg;
  ctrl.addButton(root, cfg);

  void send(EventId id) {
    ctrl.handleEvent(ViewAppEventBuilder(id)
      .widget(visual)
      .viewWidget(root)
      .payload(MouseEvent.AppEventViewValue.packLocal(10, 10, 0, true))
      .build());
  }

  void run(size_t count) {
    foreach (_; 0 .. count) {
      ctrl.onFrame(FrameTime(0, 0.05f));
      ctrl.updateView();
    }
  }

  send(ctrl.fEvents.enter);
  run(2);
  const float t = ctrl.entries[0].hoverProgress;
  assert(t > 0.0f && t < 1.0f);
  foreach (p; [&darkPalette, &lightPalette]) {
    assert(visual.components.background.color.resolve(*p) ==
      lerpColor(bg.resolve(*p), cfg.hoverBg.resolve(*p), t));
  }

  run(20);
  assert(visual.components.background.color == cfg.hoverBg);
  assert(visual.components.border.color == cfg.hoverBorder);
  send(ctrl.fEvents.leave);
  run(20);
  assert(visual.components.background.color == bg);
  assert(visual.components.border.color == restBorder);
}
