/**
 * hover_button_system.d - Hover button animation system and widget component.
 *
 * ARCHITECTURE OVERVIEW: WIDGET SYSTEM & COMPONENT (ECS-STYLE)
 * -------------------------------------------------------------
 * An application-defined WidgetSystem (AnimatedHoverButtonSystem) processing
 * widgets that carry an attached custom AnimatedHoverButtonComponent. It is
 * built only on public `yguilib` APIs, as a showcase of user extensions:
 *
 * - Single widget tree node: background, border, text label, and
 *   AnimatedHoverButtonComponent attached directly as a custom component
 *   (`WidgetComponents.set`/`get`/`has`).
 * - No manual button registration: the system automatically processes any
 *   visible widget with the component during its pipeline phases.
 * - Integrated into WidgetSystemPipeline across event and postLayout phases,
 *   driving 60 FPS animations via system timers when active and 0% CPU when
 *   idle.
 * - Action events are sent with `passViewEvent`, so parent ViewComponents
 *   can rename or suppress them.
 */
module guidemo.hover_button_system;

import std.math : PI, sin;
import std.typecons : Nullable;
import yguilib.controls.button : ButtonConfig;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.render.render_types : ColorF, PointF, RectF, lerpColor,
  normalizedIn;
import yguilib.timers : AnimationTimer, AnimationWrapMode, invalidTimerId,
  TimerId, TimerIntervalMs, TimerMode;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget, WidgetComponent;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : applyBgAndBorderColors, Border,
  TextLabel;
import yguilib.widgets.layout_comp : Anchor, Insets, Size;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.tooltip_comp : Tooltip;
import yguilib.widgets.visible : VisibleWidget;
import yguilib.widgets.widget_view : passViewEvent;

/// Widget construction styling options (same fields as a plain button).
alias HoverButtonConfig = ButtonConfig;

/// System-side animation and interactive options.
struct HoverAnimConfig {
  enum AnimStyle {
    fade,
    gradientPlay,
  }

  AnimStyle style = AnimStyle.fade;
  ColorF hoverBg = ColorF(0.28f, 0.48f, 0.85f, 1.0f);
  ColorF gradientAccentBg = ColorF(0.20f, 0.80f, 0.95f, 1.0f);
  ColorF pressBg = ColorF(0.16f, 0.32f, 0.65f, 1.0f);
  ColorF hoverBorder = ColorF(0.50f, 0.70f, 1.0f, 1.0f);
  float fadeSpeed = 3.5f;
  /// View event id sent on action (null = none).
  EventId actionEventId;
}

/// Component attached to a Widget to declare hover and press animation.
final class AnimatedHoverButtonComponent : WidgetComponent {
  HoverAnimConfig animConfig;
  /// Resolved action event id (null = none), set by the builder.
  EventId actionEvent;
  ColorF normalBg = ColorF(0.20f, 0.22f, 0.28f, 1.0f);
  ColorF normalBorder = ColorF(0.35f, 0.38f, 0.48f, 1.0f);
  bool colorsInitialized = false;
  float hoverProgress = 0.0f;
  float pressProgress = 0.0f;
  float animPhase = 0.0f;
  AnimationTimer hoverTimer;
  AnimationTimer pressTimer;
  AnimationTimer gradTimer;
  bool isHovered = false;
  bool isPressed = false;
  bool hoverPulsePending = false;
  float cursorNormX = 0.5f;

  this(in HoverAnimConfig animConfig) {
    this.animConfig = animConfig;
    const float speed = animConfig.fadeSpeed > 0.0f
      ? animConfig.fadeSpeed
      : 3.5f;
    hoverTimer.start(1.0f / speed, AnimationWrapMode.once);
    pressTimer.start(1.0f / (speed * 3.0f), AnimationWrapMode.once);
    gradTimer.start((2.0f * PI) / 3.5f, AnimationWrapMode.loop);
    gradTimer.setPaused(false);
  }

  /// Clears active hover and press interaction flags without stopping timers.
  void releaseInteraction() {
    isHovered = false;
    isPressed = false;
  }

  /// Resets interaction state, stops timers, and restores normal colors.
  void resetToNormal(Widget w) {
    assert(w !is null, "w must not be null");
    releaseInteraction();
    hoverPulsePending = false;
    hoverTimer.stop();
    pressTimer.stop();
    hoverProgress = 0.0f;
    pressProgress = 0.0f;
    if (colorsInitialized) {
      applyBgAndBorderColors(w, normalBg, normalBorder);
    }
  }
}

/// Fluent builder for constructing animated hover buttons using components.
struct AnimatedHoverButtonBuilder {
  HoverAnimConfig animConfig;

  /// Sets the widget name (a default is used when empty).
  ref AnimatedHoverButtonBuilder name(string buttonName) return {
    widgetName = buttonName;
    return this;
  }

  /// Sets the caption text.
  ref AnimatedHoverButtonBuilder text(string caption) return {
    config.text = caption;
    return this;
  }

  /// Sets the normal background colour.
  ref AnimatedHoverButtonBuilder bg(ColorF color) return {
    config.normalBg = color;
    return this;
  }

  /// Sets the border colour and width.
  ref AnimatedHoverButtonBuilder border(ColorF color, float width) return {
    config.borderColor = color;
    config.borderWidth = width;
    return this;
  }

  /// Sets the corner radius.
  ref AnimatedHoverButtonBuilder radius(float r) return {
    config.cornerRadius = r;
    return this;
  }

  /// Sets vertical and horizontal caption padding.
  ref AnimatedHoverButtonBuilder padding(
    float vertical,
    float horizontal
  ) return {
    config.padding = Insets.vh(vertical, horizontal);
    return this;
  }

  /// Sets the caption font size in points.
  ref AnimatedHoverButtonBuilder fontSize(float pt) return {
    config.fontSize = pt;
    return this;
  }

  /// Sets a custom `Size` component (`sz` must not be null).
  ref AnimatedHoverButtonBuilder size(Size sz) return {
    assert(sz !is null, "sz must not be null");
    customSize = sz;
    return this;
  }

  /// Sets a fixed `w` x `h` size.
  ref AnimatedHoverButtonBuilder fixedSize(float w, float h) return {
    customSize = Size.fixed(w, h);
    return this;
  }

  /// Sizes the button to its content.
  ref AnimatedHoverButtonBuilder autoSize() return {
    customSize = Size.autoSize();
    return this;
  }

  /// Sets a custom `Anchor` component (`a` must not be null).
  ref AnimatedHoverButtonBuilder anchor(Anchor a) return {
    assert(a !is null, "a must not be null");
    customAnchor = a;
    return this;
  }

  /// Attaches a tooltip whose text is taken from the caption.
  ref AnimatedHoverButtonBuilder captionTooltip() return {
    hasTooltip = true;
    tooltipHint = null;
    return this;
  }

  /// Attaches a tooltip showing `hintText`.
  ref AnimatedHoverButtonBuilder tooltipText(string hintText) return {
    hasTooltip = true;
    tooltipHint = hintText;
    return this;
  }

  /// Sets the view event id sent on action (registered in the build `ui`).
  ref AnimatedHoverButtonBuilder action(EventId id) return {
    config.actionEvent = id;
    return this;
  }

  /// Sets the hover/press animation options.
  ref AnimatedHoverButtonBuilder anim(in HoverAnimConfig anim) return {
    animConfig = anim;
    return this;
  }

  /// Builds the animated hover button widget; `parent` is allowed to be null.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    auto b = makeBase(ui, parent, rect);
    auto comp = new AnimatedHoverButtonComponent(animConfig);
    comp.actionEvent = resolveActionEvent(ui, config, animConfig);
    comp.normalBg = config.normalBg;
    comp.normalBorder = config.borderColor;
    comp.colorsInitialized = true;
    b.component(comp);
    return b.build();
  }

private:
  HoverButtonConfig config;
  Size customSize = null;
  Anchor customAnchor = null;
  string widgetName = null;
  bool hasTooltip = false;
  string tooltipHint = null;

  /// Creates a `WidgetBuilder` with name, rect, size, anchor, padding, face
  /// style, optional tooltip and `handleInput`. `parent` may be null.
  WidgetBuilder makeBase(UiSystem ui, Widget parent, RectF rect) {
    const float initW = rect.width > 0.0f ? rect.width : 100.0f;
    const float initH = rect.height > 0.0f ? rect.height : 36.0f;
    auto b = WidgetBuilder.make(ui)
      .parent(parent)
      .name(widgetName.length > 0 ? widgetName : "animatedHoverButton")
      .rect(rect)
      .padding(config.padding);
    if (customSize !is null) {
      b.component(customSize);
    } else {
      b.fixedSize(initW, initH);
    }
    if (customAnchor !is null) {
      b.component(customAnchor);
    }
    if (config.cornerRadius > 0.0f) {
      b.roundBg(config.normalBg).bgRadius(config.cornerRadius);
    } else {
      b.bg(config.normalBg);
    }
    if (config.borderWidth > 0.0f) {
      b.border(config.borderColor)
        .borderWidth(config.borderWidth)
        .borderStyle(
          config.cornerRadius > 0.0f ? Border.Style.round : Border.Style.rect
        )
        .borderRadius(config.cornerRadius);
    }
    b.text(config.text)
      .textColor(config.textColor)
      .fontSize(config.fontSize)
      .textAlign(TextLabel.Alignment.center);
    if (hasTooltip) {
      b.component(Tooltip.withText(tooltipHint));
    }
    // Hittable even without mouse events.
    b.handleInput(true);
    return b;
  }
}

/// Resolves the action event id: the button config first, then the
/// animation config.
EventId resolveActionEvent(
  UiSystem ui,
  in HoverButtonConfig config,
  in HoverAnimConfig animConfig
) {
  const EventId res = !config.actionEvent.isNull
    ? config.actionEvent
    : animConfig.actionEventId;
  assert(
    res.isNull || ui.getEvents().isRegistered(res),
    "hover button actionEvent is not registered in this registry"
  );
  return res;
}

/// Convenience helper creating an animated hover button widget.
/// `parent` is allowed to be null.
Widget createAnimatedHoverButton(
  UiSystem ui,
  Widget parent,
  RectF rect,
  in HoverButtonConfig config,
  in HoverAnimConfig animConfig
) {
  AnimatedHoverButtonBuilder b;
  b.config = config;
  b.animConfig = animConfig;
  return b.build(ui, parent, rect);
}

/// Custom WidgetSystem processing widgets with AnimatedHoverButtonComponent.
final class AnimatedHoverButtonSystem : WidgetSystem {
  enum float hoverPulsePeak = 0.75f;

  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.event | SystemPhase.postLayout;
  }

  override void onRegister(WidgetSystemHost newHost) {
    if (host !is null && host !is newHost) {
      stopAnimTimer();
    }
    super.onRegister(newHost);
    if (newHost !is null) {
      ensureAnimTimer(newHost);
    }
  }

  override void onUnregister() {
    stopAnimTimer();
    super.onUnregister();
  }

  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.getKind() == AppEvent.Kind.mouseMotion) {
      return handleMouseMotion(event, ctx);
    }
    if (event.getKind() == AppEvent.Kind.mouseButtonDown) {
      return handleMouseButtonDown(event, ctx);
    }
    if (event.getKind() == AppEvent.Kind.mouseButtonUp) {
      return handleMouseButtonUp(event, ctx);
    }
    if (event.getKind() == AppEvent.Kind.windowMouseLeave) {
      return handleWindowMouseLeave(ctx);
    }
    return SystemEventResult(false, false);
  }

  override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
    if (id == invalidTimerId || id != fAnimTimerId) {
      return;
    }
    if (!isAnyAnimating()) {
      stopAnimTimer();
      return;
    }
    stepActiveButtons(dt);
  }

  override void postLayout(ref WidgetSystemContext ctx) {
    cleanInactiveButtons();
  }

  override void onWidgetReleased(Widget w) {
    if (w is null) {
      return;
    }
    if (hoveredWidget is w) {
      hoveredWidget = null;
    }
    if (pressedWidget is w) {
      pressedWidget = null;
    }
    untrack(w);
    stopIfIdle();
  }

  bool isAnyAnimating() const nothrow @safe {
    return activeButtons.length > 0;
  }

  TimerId getAnimTimerId() const nothrow @safe {
    return fAnimTimerId;
  }

private:
  /// Returns the topmost visible `handleInput` widget at `p` if it carries
  /// an AnimatedHoverButtonComponent, or a null `Nullable` if none or
  /// occluded by another input widget.
  static Nullable!VisibleWidget hitButton(
    ref WidgetSystemContext ctx,
    PointF p
  ) {
    foreach_reverse (ref vw; ctx.visibleWidgets) {
      if (vw.widget is null || vw.widget.getReleased() ||
          !vw.widget.visible || !vw.widget.handleInput) {
        continue;
      }
      if (vw.containsPoint(p)) {
        if (vw.widget.components.has!AnimatedHoverButtonComponent()) {
          return Nullable!VisibleWidget(vw);
        }
        break;
      }
    }
    return Nullable!VisibleWidget.init;
  }

  /// Sends view event `id` targeting `target` through `ctx.host` (no-op
  /// without a host or with a null id).
  static void emitAction(
    ref WidgetSystemContext ctx,
    Widget target,
    EventId id
  ) {
    if (ctx.host is null || id.isNull) {
      return;
    }
    auto ev = ViewAppEventBuilder(id).widget(target).build();
    passViewEvent(ctx.host, target, ev);
  }

  /// Adds `w` to the animating set once.
  void track(Widget w) {
    foreach (a; activeButtons) {
      if (a is w) {
        return;
      }
    }
    activeButtons ~= w;
  }

  /// Removes `w` from the animating set if present.
  void untrack(Widget w) {
    foreach (i, a; activeButtons) {
      if (a is w) {
        removeActiveAt(i);
        return;
      }
    }
  }

  void removeActiveAt(size_t idx) {
    import std.algorithm.mutation : remove;

    activeButtons = activeButtons.remove(idx);
  }

  /// Starts the 60 FPS timer while buttons animate (adopting
  /// `fallbackHost` when no host is registered yet).
  void ensureAnimTimer(WidgetSystemHost fallbackHost) {
    if (host is null && fallbackHost !is null) {
      host = fallbackHost;
    }
    if (fAnimTimerId == invalidTimerId && activeButtons.length > 0 &&
        host !is null) {
      fAnimTimerId = host.startSystemTimer(
        this, TimerIntervalMs.fps60, TimerMode.repeat
      );
    }
  }

  void stopAnimTimer() {
    if (fAnimTimerId != invalidTimerId && host !is null) {
      host.stopTimer(fAnimTimerId);
    }
    fAnimTimerId = invalidTimerId;
  }

  void stopIfIdle() {
    if (activeButtons.length == 0) {
      stopAnimTimer();
    }
  }

  /// Returns the widget of `hitVw` when it is input-enabled, else null.
  static Widget enabledHit(Nullable!VisibleWidget hitVw) {
    Widget hit = hitVw.isNull ? null : hitVw.get().widget;
    return (hit !is null && isEffectivelyEnabled(hit)) ? hit : null;
  }

  SystemEventResult handleMouseMotion(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    const p = PointF(event.getMouse().x, event.getMouse().y);
    auto hitVw = hitButton(ctx, p);
    Widget hitWidget = enabledHit(hitVw);

    if (hitWidget !is hoveredWidget) {
      if (hoveredWidget !is null) {
        auto prevComp =
          hoveredWidget.components.get!AnimatedHoverButtonComponent();
        if (prevComp !is null) {
          prevComp.releaseInteraction();
          track(hoveredWidget);
        }
      }
      hoveredWidget = hitWidget;
      if (hoveredWidget !is null) {
        auto comp = hoveredWidget.components.get!AnimatedHoverButtonComponent();
        initColorsIfNeeded(hoveredWidget, comp);
        comp.isHovered = true;
        comp.isPressed = (hoveredWidget is pressedWidget);
        comp.hoverPulsePending = true;
        updateCursorNorm(comp, hitVw.get().absRect, p);
        track(hoveredWidget);
      }
    } else if (hoveredWidget !is null) {
      auto comp = hoveredWidget.components.get!AnimatedHoverButtonComponent();
      updateCursorNorm(comp, hitVw.get().absRect, p);
      if (comp.animConfig.style == HoverAnimConfig.AnimStyle.gradientPlay &&
          comp.hoverProgress > 0.01f) {
        applyVisualState(hoveredWidget, comp);
      }
    }

    ensureAnimTimer(ctx.host);
    return SystemEventResult(false, false);
  }

  SystemEventResult handleMouseButtonDown(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.getMouse().button != 1) {
      return SystemEventResult(false, false);
    }
    const p = PointF(event.getMouse().x, event.getMouse().y);
    Widget hitWidget = enabledHit(hitButton(ctx, p));
    if (pressedWidget !is null && pressedWidget !is hitWidget) {
      Widget prev = pressedWidget;
      pressedWidget = null;
      if (auto prevComp = prev.components.get!AnimatedHoverButtonComponent()) {
        prevComp.isPressed = false;
        track(prev);
      }
    }
    if (hitWidget !is null) {
      auto comp = hitWidget.components.get!AnimatedHoverButtonComponent();
      comp.isPressed = true;
      pressedWidget = hitWidget;
      track(hitWidget);
    }
    ensureAnimTimer(ctx.host);
    return SystemEventResult(false, false);
  }

  SystemEventResult handleMouseButtonUp(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.getMouse().button != 1 || pressedWidget is null) {
      return SystemEventResult(false, false);
    }

    Widget target = pressedWidget;
    pressedWidget = null;
    auto comp = target.components.get!AnimatedHoverButtonComponent();
    if (comp is null) {
      return SystemEventResult(false, false);
    }
    if (!isEffectivelyEnabled(target)) {
      comp.resetToNormal(target);
      untrack(target);
      stopIfIdle();
      return SystemEventResult(false, false);
    }
    comp.isPressed = false;
    track(target);
    ensureAnimTimer(ctx.host);

    const p = PointF(event.getMouse().x, event.getMouse().y);
    auto hitVw = hitButton(ctx, p);
    if (!hitVw.isNull && hitVw.get().widget is target) {
      emitAction(ctx, target, comp.actionEvent);
    }
    return SystemEventResult(false, false);
  }

  SystemEventResult handleWindowMouseLeave(ref WidgetSystemContext ctx) {
    bool changed = false;
    if (hoveredWidget !is null) {
      releaseAndTrack(hoveredWidget);
      hoveredWidget = null;
      changed = true;
    }
    if (pressedWidget !is null) {
      releaseAndTrack(pressedWidget);
      pressedWidget = null;
      changed = true;
    }
    if (changed) {
      ensureAnimTimer(ctx.host);
    }
    return SystemEventResult(false, false);
  }

  /// Clears hover/press flags of `w` and animates it back to rest.
  void releaseAndTrack(Widget w) {
    auto comp = w.components.get!AnimatedHoverButtonComponent();
    if (comp !is null) {
      comp.releaseInteraction();
      track(w);
    }
  }

  /// Resets `w` (if it carries the component) and stops animating it.
  void resetAndUntrack(Widget w) {
    auto comp = w.components.get!AnimatedHoverButtonComponent();
    if (comp !is null) {
      comp.resetToNormal(w);
    }
    untrack(w);
  }

  /// Returns true if `w` can no longer be hovered or pressed.
  static bool isInactive(Widget w) {
    return !isEffectivelyVisible(w) || !isEffectivelyEnabled(w);
  }

  void cleanInactiveButtons() {
    for (ptrdiff_t i = cast(ptrdiff_t) activeButtons.length - 1; i >= 0; --i) {
      Widget w = activeButtons[i];
      if (!isEffectivelyVisible(w)) {
        removeActiveAt(cast(size_t) i);
        if (auto comp = w.components.get!AnimatedHoverButtonComponent()) {
          comp.resetToNormal(w);
        }
      }
    }
    if (hoveredWidget !is null && isInactive(hoveredWidget)) {
      resetAndUntrack(hoveredWidget);
      hoveredWidget = null;
    }
    if (pressedWidget !is null && isInactive(pressedWidget)) {
      resetAndUntrack(pressedWidget);
      pressedWidget = null;
    }
    stopIfIdle();
  }

  void stepActiveButtons(float dt) {
    for (ptrdiff_t i = cast(ptrdiff_t) activeButtons.length - 1; i >= 0; --i) {
      if (!stepButton(activeButtons[i], dt)) {
        removeActiveAt(cast(size_t) i);
      }
    }
    stopIfIdle();
  }

  /// Steps button `w`; returns true while it still animates.
  bool stepButton(Widget w, float dt) {
    auto comp = w.components.get!AnimatedHoverButtonComponent();
    if (comp is null) {
      return false;
    }
    initColorsIfNeeded(w, comp);
    if (!isEffectivelyEnabled(w)) {
      comp.resetToNormal(w);
      if (hoveredWidget is w) {
        hoveredWidget = null;
      }
      if (pressedWidget is w) {
        pressedWidget = null;
      }
      return false;
    }
    return stepComponent(w, comp, dt);
  }

  bool stepComponent(
    Widget w,
    AnimatedHoverButtonComponent comp,
    float dt
  ) {
    bool visualDirty = stepHoverAndPress(comp, dt);

    const bool isGradBusy =
      comp.animConfig.style == HoverAnimConfig.AnimStyle.gradientPlay &&
      (comp.isHovered || comp.hoverPulsePending ||
        comp.hoverProgress > 0.001f);
    if (isGradBusy) {
      comp.gradTimer.update(dt);
      comp.animPhase = comp.gradTimer.map(0.0f, 2.0f * PI);
      visualDirty = true;
    }

    if (visualDirty) {
      applyVisualState(w, comp);
    }

    const bool nextHoverForward = comp.isHovered || comp.hoverPulsePending;
    const bool isHoverBusy =
      !comp.hoverTimer.isAtTarget(nextHoverForward) || comp.hoverPulsePending;
    const bool isPressBusy = !comp.pressTimer.isAtTarget(comp.isPressed);
    return isHoverBusy || isPressBusy || isGradBusy;
  }

  static bool stepHoverAndPress(
    AnimatedHoverButtonComponent comp,
    float dt
  ) {
    bool visualDirty = false;
    if (comp.hoverPulsePending && comp.hoverProgress >= hoverPulsePeak) {
      comp.hoverPulsePending = false;
    }
    const bool hoverForward = comp.isHovered || comp.hoverPulsePending;
    if (!comp.hoverTimer.isAtTarget(hoverForward)) {
      comp.hoverTimer.stepTowards(dt, hoverForward);
      comp.hoverProgress = comp.hoverTimer.getProgress();
      if (comp.hoverPulsePending && comp.hoverProgress >= hoverPulsePeak) {
        comp.hoverPulsePending = false;
      }
      visualDirty = true;
    }
    if (!comp.pressTimer.isAtTarget(comp.isPressed)) {
      comp.pressTimer.stepTowards(dt, comp.isPressed);
      comp.pressProgress = comp.pressTimer.getProgress();
      visualDirty = true;
    }
    return visualDirty;
  }

  static void initColorsIfNeeded(
    Widget w,
    AnimatedHoverButtonComponent comp
  ) {
    if (comp.colorsInitialized) {
      return;
    }
    if (w.components.background !is null) {
      comp.normalBg = w.components.background.color;
    }
    if (w.components.border !is null) {
      comp.normalBorder = w.components.border.color;
    }
    comp.colorsInitialized = true;
  }

  static void applyVisualState(
    Widget w,
    AnimatedHoverButtonComponent comp
  ) {
    ColorF targetHoverBg = comp.animConfig.hoverBg;

    if (comp.animConfig.style == HoverAnimConfig.AnimStyle.gradientPlay &&
        comp.hoverProgress > 0.01f) {
      const float wave = (
        sin(comp.animPhase + comp.cursorNormX * PI) + 1.0f
      ) * 0.5f;
      targetHoverBg = lerpColor(
        comp.animConfig.hoverBg,
        comp.animConfig.gradientAccentBg,
        wave
      );
    }

    ColorF currentBg = lerpColor(
      comp.normalBg,
      targetHoverBg,
      comp.hoverProgress
    );

    if (comp.pressProgress > 0.0f) {
      currentBg = lerpColor(
        currentBg,
        comp.animConfig.pressBg,
        comp.pressProgress
      );
    }

    ColorF currentBorder = lerpColor(
      comp.normalBorder,
      comp.animConfig.hoverBorder,
      comp.hoverProgress
    );

    applyBgAndBorderColors(w, currentBg, currentBorder);
  }

  static void updateCursorNorm(
    AnimatedHoverButtonComponent comp,
    in RectF absRect,
    PointF p
  ) {
    if (absRect.width > 0.0f && absRect.height > 0.0f) {
      const PointF norm = normalizedIn(absRect, p);
      comp.cursorNormX = norm.x;
    }
  }

  Widget hoveredWidget = null;
  /// Widget pressed by the primary mouse button until release, or null.
  Widget pressedWidget = null;
  /// Widgets with a running hover/press animation.
  Widget[] activeButtons;
  TimerId fAnimTimerId = invalidTimerId;
}

version (unittest) {
  import yguilib.controller : Controller;
  import yguilib.events.event_id : EventRegistry;
  import yguilib.object_registry : ObjectRegistry;
  import yguilib.widgets.widget_view : WidgetView, WidgetViewController;

  /// Headless `WidgetSystemHost` recording sent events and active timers.
  private final class TestHost : WidgetSystemHost {
    AppEvent[] sentEvents;
    EventRegistry registry;

    this() {
      controllers = new ObjectRegistry!WidgetViewController();
      views = new ObjectRegistry!WidgetView();
    }

    /// Returns the id of the test event `name`, registering it on first use.
    EventId evId(string name) {
      return registry.register(name);
    }

    override void sendAppEvent(AppEvent ev) {
      sentEvents ~= ev;
    }

    override void setClipboardText(string text) {}

    override string getClipboardText() {
      return null;
    }

    override TimerId startControllerTimer(
      Controller target,
      uint intervalMs,
      TimerMode mode
    ) {
      return nextActiveTimer();
    }

    override TimerId startSystemTimer(
      WidgetSystem target,
      uint intervalMs,
      TimerMode mode
    ) {
      return nextActiveTimer();
    }

    override void stopTimer(TimerId id) {
      activeTimers.remove(id);
    }

    override bool isTimerActive(TimerId id) const {
      return (id in activeTimers) !is null;
    }

    override
    ObjectRegistry!WidgetViewController getWidgetViewControllers() {
      return controllers;
    }

    override ObjectRegistry!WidgetView getWidgetViews() {
      return views;
    }

    override void enterCapturedMode(Widget target) {}

    override void leaveCapturedMode() {}

    override Widget getCapturedWidget() {
      return null;
    }

    override void focusWidget(Widget w) {
    }

    override bool focusGroupWithName(string name) {
      return false;
    }

    override Widget getFocusedWidget() {
      return null;
    }

    override bool getFocusVisible() {
      return false;
    }

    override void clearFocus() {
    }

  private:
    ObjectRegistry!WidgetViewController controllers;
    ObjectRegistry!WidgetView views;
    bool[TimerId] activeTimers;
    TimerId nextTimerId = 1;

    TimerId nextActiveTimer() {
      const TimerId id = nextTimerId++;
      activeTimers[id] = true;
      return id;
    }
  }

  private AppEvent mouseEv(AppEvent.Kind kind, float x, float y) {
    auto ev = AppEvent(kind);
    ev.getMouse().x = x;
    ev.getMouse().y = y;
    ev.getMouse().button = 1;
    return ev;
  }
}

// Unit tests for AnimatedHoverButtonComponent, Builder, and WidgetSystem
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto host = new TestHost();
  auto testUi = makeHeadlessUiSystem();
  host.registry = testUi.getEvents();

  // Test 1: AnimatedHoverButtonBuilder single-widget tree structure
  AnimatedHoverButtonBuilder b;
  auto btn = b
    .text("Action Button")
    .bg(ColorF(0.2f, 0.2f, 0.2f, 1.0f))
    .border(ColorF(0.4f, 0.4f, 0.4f, 1.0f), 1.0f)
    .radius(4.0f)
    .fixedSize(120.0f, 32.0f)
    .action(host.evId("customAction"))
    .build(testUi, null, RectF(10, 10, 120, 32));

  assert(btn !is null);
  assert(btn.inputEnabled);
  assert(btn.handleInput);
  assert(btn.components.background !is null);
  assert(btn.components.border !is null);
  assert(btn.components.textLabel !is null);
  assert(btn.components.textLabel.caption == "Action Button");
  assert(btn.components.has!AnimatedHoverButtonComponent());

  auto comp = btn.components.get!AnimatedHoverButtonComponent();
  assert(comp !is null);
  assert(comp.actionEvent == host.evId("customAction"));
  assert(comp.normalBg == ColorF(0.2f, 0.2f, 0.2f, 1.0f));

  // Test 2: AnimatedHoverButtonSystem event handling and lifecycle
  auto sys = new AnimatedHoverButtonSystem();
  sys.onRegister(host);
  assert((sys.getPhases() & SystemPhase.event) != 0);
  assert((sys.getPhases() & SystemPhase.update) == 0);
  assert((sys.getPhases() & SystemPhase.postLayout) != 0);
  assert(sys.getAnimTimerId() == invalidTimerId);

  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(10, 10, 120, 32), false, RectF.init),
  ];

  // Mouse motion outside button
  auto resOut = sys.handleEvent(
    mouseEv(AppEvent.Kind.mouseMotion, 0.0f, 0.0f), ctx
  );
  assert(!resOut.consumed);
  assert(!resOut.requestUpdateView);
  assert(!comp.isHovered);
  assert(!sys.isAnyAnimating());

  // Mouse motion inside button (btn is at x:10..130, y:10..42)
  auto resIn = sys.handleEvent(
    mouseEv(AppEvent.Kind.mouseMotion, 50.0f, 20.0f), ctx
  );
  assert(!resIn.requestUpdateView);
  assert(comp.isHovered);
  assert(sys.isAnyAnimating());
  assert(host.isTimerActive(sys.getAnimTimerId()));

  // Run onTimer(ctx, id, dt) to step animation
  sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  assert(comp.hoverProgress > 0.0f);

  // Mouse button down
  auto resDown = sys.handleEvent(
    mouseEv(AppEvent.Kind.mouseButtonDown, 50.0f, 20.0f), ctx
  );
  assert(!resDown.requestUpdateView);
  assert(comp.isPressed);

  // Mouse button up inside button (should trigger actionEvent)
  host.sentEvents = null;
  auto resUp = sys.handleEvent(
    mouseEv(AppEvent.Kind.mouseButtonUp, 50.0f, 20.0f), ctx
  );
  assert(!resUp.requestUpdateView);
  assert(!comp.isPressed);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getKind() == AppEvent.Kind.view);
  assert(host.sentEvents[0].getView().id == host.evId("customAction"));
  assert(host.sentEvents[0].getView().widget is btn);

  // Mouse leave window
  sys.handleEvent(AppEvent(AppEvent.Kind.windowMouseLeave), ctx);
  assert(!comp.isHovered);

  // Step until animation settles
  foreach (_; 0 .. 50) {
    sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  }
  assert(comp.hoverProgress == 0.0f);
  assert(!sys.isAnyAnimating());
  assert(sys.getAnimTimerId() == invalidTimerId);

  // Test 3: Gradient play animation and cursor motion tracking
  HoverAnimConfig gradAnim;
  gradAnim.style = HoverAnimConfig.AnimStyle.gradientPlay;
  gradAnim.hoverBg = ColorF(0.2f, 0.4f, 0.8f, 1.0f);
  gradAnim.gradientAccentBg = ColorF(0.1f, 0.9f, 0.8f, 1.0f);

  AnimatedHoverButtonBuilder gb;
  auto gradBtn = gb
    .text("Gradient Button")
    .anim(gradAnim)
    .fixedSize(120.0f, 32.0f)
    .build(testUi, null, RectF(0, 0, 120, 32));

  auto gradComp = gradBtn.components.get!AnimatedHoverButtonComponent();
  assert(gradComp !is null);
  assert(gradComp.animConfig.style == HoverAnimConfig.AnimStyle.gradientPlay);

  ctx.visibleWidgets = [
    VisibleWidget(gradBtn, RectF(0, 0, 120, 32), false, RectF.init),
  ];

  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 60.0f, 16.0f), ctx);
  assert(gradComp.isHovered);
  assert(sys.isAnyAnimating());
  assert(host.isTimerActive(sys.getAnimTimerId()));

  sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  assert(gradComp.hoverProgress > 0.0f);
  assert(gradComp.animPhase > 0.0f);

  // Test onWidgetReleased
  sys.onWidgetReleased(gradBtn);
  assert(!sys.isAnyAnimating());
  assert(sys.getAnimTimerId() == invalidTimerId);

  // Test 4: Sub-frame curved sweep across 3 buttons latches hover pulses
  Widget[3] sweepBtns;
  AnimatedHoverButtonComponent[3] sweepComps;
  VisibleWidget[] sweepVis;
  foreach (i; 0 .. 3) {
    AnimatedHoverButtonBuilder sb;
    const RectF r = RectF(cast(float) (i * 100), 0, 80, 32);
    sweepBtns[i] = sb.fixedSize(80, 32).build(testUi, null, r);
    sweepComps[i] =
      sweepBtns[i].components.get!AnimatedHoverButtonComponent();
    sweepVis ~= VisibleWidget(sweepBtns[i], r, false, RectF.init);
  }
  ctx.visibleWidgets = sweepVis;

  // Sweep across all 3 buttons and exit before any update() tick runs
  float[4] sweepXs = [40.0f, 140.0f, 240.0f, 400.0f];
  foreach (sx; sweepXs) {
    sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, sx, 16.0f), ctx);
  }
  assert(host.isTimerActive(sys.getAnimTimerId()));

  float[3] maxProg = [0.0f, 0.0f, 0.0f];
  foreach (_; 0 .. 60) {
    sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
    foreach (i; 0 .. 3) {
      if (sweepComps[i].hoverProgress > maxProg[i]) {
        maxProg[i] = sweepComps[i].hoverProgress;
      }
    }
  }
  foreach (i; 0 .. 3) {
    assert(maxProg[i] >= AnimatedHoverButtonSystem.hoverPulsePeak);
    assert(sweepComps[i].hoverProgress == 0.0f);
  }
  assert(!sys.isAnyAnimating());
  assert(sys.getAnimTimerId() == invalidTimerId);

  // Test 5: .captionTooltip() attaches Tooltip component
  AnimatedHoverButtonBuilder tb1;
  auto tipBtn = tb1
    .name("tipBtn")
    .text("Fallback Caption")
    .captionTooltip()
    .build(testUi, null, RectF(0, 0, 100, 32));
  assert(tipBtn.name == "tipBtn");
  assert(tipBtn.components.tooltip !is null);
  assert(
    tipBtn.components.tooltip.resolveText(tipBtn) == "Fallback Caption"
  );

  AnimatedHoverButtonBuilder tb2;
  auto tipBtnCustom = tb2
    .name("tipBtnCustom")
    .text("Short")
    .tooltipText("Explicit Tooltip Hint")
    .build(testUi, null, RectF(0, 0, 100, 32));
  assert(tipBtnCustom.components.tooltip !is null);
  assert(
    tipBtnCustom.components.tooltip.resolveText(tipBtnCustom) ==
      "Explicit Tooltip Hint"
  );

  // Test 6: anim-config action id fallback and default name
  HoverAnimConfig withAction;
  withAction.actionEventId = host.evId("animAction");
  auto fallback = createAnimatedHoverButton(
    testUi, null, RectF(0, 0, 80, 30), HoverButtonConfig.init, withAction
  );
  assert(fallback.name == "animatedHoverButton");
  assert(
    fallback.components.get!AnimatedHoverButtonComponent().actionEvent ==
      host.evId("animAction")
  );
}

// Test 7: inputEnabled, press tracking, cleanInactiveButtons, large-dt pulse
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto host = new TestHost();
  auto testUi = makeHeadlessUiSystem();
  host.registry = testUi.getEvents();
  AnimatedHoverButtonBuilder b1;
  auto btn1 = b1.name("h1").action(testUi.getEvents().register("h1Click"))
    .build(testUi, null, RectF(0, 0, 80, 30));
  AnimatedHoverButtonBuilder b2;
  auto btn2 = b2.name("h2").action(testUi.getEvents().register("h2Click"))
    .build(testUi, null, RectF(100, 0, 80, 30));
  auto comp1 = btn1.components.get!AnimatedHoverButtonComponent();
  auto comp2 = btn2.components.get!AnimatedHoverButtonComponent();

  auto sys = new AnimatedHoverButtonSystem();
  sys.onRegister(host);

  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn1, RectF(0, 0, 80, 30), false, RectF.init),
    VisibleWidget(btn2, RectF(100, 0, 80, 30), false, RectF.init),
  ];

  // Disabled button ignores motion/press/release
  btn1.inputEnabled = false;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 40, 15), ctx);
  assert(!comp1.isHovered);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(!comp1.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  assert(host.sentEvents.length == 0);
  btn1.inputEnabled = true;

  // Large-dt pulse tick reverses back to 0.0f instead of sticking at 1.0f
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 40, 15), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 300, 15), ctx);
  assert(!comp1.isHovered && comp1.hoverPulsePending);
  sys.onTimer(ctx, sys.getAnimTimerId(), 1.0f);
  assert(!comp1.hoverPulsePending);
  assert(comp1.hoverProgress == 1.0f);
  assert(sys.isAnyAnimating());
  sys.onTimer(ctx, sys.getAnimTimerId(), 1.0f);
  assert(comp1.hoverProgress == 0.0f);
  assert(!sys.isAnyAnimating());

  // Drag off and drag back restores isPressed
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 40, 15), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(comp1.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 300, 15), ctx);
  assert(!comp1.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 40, 15), ctx);
  assert(comp1.isPressed);

  // Second mouseButtonDown on btn2 clears btn1 press
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 140, 15), ctx);
  assert(!comp1.isPressed && comp2.isPressed);
  assert(sys.pressedWidget is btn2);

  // windowMouseLeave clears press and hover
  sys.handleEvent(AppEvent(AppEvent.Kind.windowMouseLeave), ctx);
  assert(sys.pressedWidget is null);
  assert(!comp2.isPressed && !comp2.isHovered);

  // Settled hovered button reset on hide in postLayout
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 40, 15), ctx);
  foreach (_; 0 .. 40) {
    if (sys.getAnimTimerId() != invalidTimerId) {
      sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
    }
  }
  assert(!sys.isAnyAnimating());
  assert(comp1.hoverProgress == 1.0f);
  btn1.visible = false;
  sys.postLayout(ctx);
  assert(comp1.hoverProgress == 0.0f);
  assert(!comp1.isHovered);

  // A non-button input widget on top occludes the button below
  btn1.visible = true;
  auto overlay = testUi.makeWidget();
  overlay.handleInput = true;
  ctx.visibleWidgets ~= VisibleWidget(
    overlay, RectF(0, 0, 80, 30), false, RectF.init
  );
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 40, 15), ctx);
  assert(!comp1.isHovered);
  sys.onUnregister();
}
