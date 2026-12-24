/**
 * shimmer_system.d - Colour wave over a hovered widget.
 *
 * A showcase of extending `yguilib` from an application with a custom
 * component and system, using its public API only:
 *
 * - `ShimmerComponent` is attached with `WidgetComponents.set`, next to the
 *   built-in components of a normal button.
 * - `ShimmerSystem` finds such widgets among the visible ones and runs a 60 FPS
 *   timer only while one is hovered.
 * - It moves the hover colour of the built-in `StateLook` and leaves painting,
 *   fades and presses to it, so the two never write the same colours.
 */
module guidemo.shimmer_system;

import std.algorithm.mutation : remove;
import std.algorithm.searching : canFind;
import std.math : PI, sin;
import yguilib.events.app_event : AppEvent;
import yguilib.render.render_types : ColorF, lerpColor, normalizedIn, PointF;
import yguilib.timers : AnimationTimer, AnimationWrapMode, invalidTimerId,
  TimerId, TimerIntervalMs, TimerMode;
import yguilib.widgets.state_look_comp : applyHoverBg;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget, WidgetComponent;

/// Moves the hover colour of a widget with a `StateLook` and a `HoverState`
/// between two colours while it is hovered.
final class ShimmerComponent : WidgetComponent {
  ColorF baseBg;
  ColorF accentBg;

  this(ColorF baseBg, ColorF accentBg) {
    this.baseBg = baseBg;
    this.accentBg = accentBg;
    phaseTimer.start(waveSec, AnimationWrapMode.loop);
    phaseTimer.setPaused(false);
  }

private:
  /// Duration of one wave in seconds.
  enum float waveSec = 1.8f;

  AnimationTimer phaseTimer;
  /// Pointer position across the widget in [0..1]; shifts the wave.
  float cursorNormX = 0.5f;

  /// Advances the wave by `dt` seconds and returns its colour.
  ColorF step(float dt) {
    phaseTimer.update(dt);
    const float phase = phaseTimer.map(0.0f, 2.0f * PI);
    const float wave = (sin(phase + cursorNormX * PI) + 1.0f) * 0.5f;
    return lerpColor(baseBg, accentBg, wave);
  }
}

/// Animates the widgets with a `ShimmerComponent`.
final class ShimmerSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.event | SystemPhase.preLayout;
  }

  override void onUnregister() {
    active = null;
    stopTimerIfIdle();
    super.onUnregister();
  }

  /// Follows the pointer; consumes nothing.
  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.getKind() == AppEvent.Kind.mouseMotion) {
      const p = PointF(event.getMouse().x, event.getMouse().y);
      foreach (ref vw; ctx.visibleWidgets) {
        auto shimmer = vw.widget.components.get!ShimmerComponent();
        if (shimmer !is null && vw.containsPoint(p)) {
          shimmer.cursorNormX = normalizedIn(vw.absRect, p).x;
        }
      }
    }
    return SystemEventResult(false, false);
  }

  /// Notices widgets that have become hovered: the first step of the hover
  /// fade of `StateLook` always leads here.
  override void preLayout(ref WidgetSystemContext ctx) {
    foreach (ref vw; ctx.getPreLayoutWidgets()) {
      Widget w = vw.widget;
      if (w.components.has!ShimmerComponent() && isHoverShown(w) &&
          !active.canFind!((a, b) => a is b)(w)) {
        active ~= w;
      }
    }
    if (active.length > 0 && timerId == invalidTimerId && host !is null) {
      timerId = host.startSystemTimer(
        this, TimerIntervalMs.fps60, TimerMode.repeat
      );
    }
  }

  override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
    if (id == invalidTimerId || id != timerId) {
      return;
    }
    active = active.remove!(w => !isHoverShown(w));
    foreach (w; active) {
      if (auto shimmer = w.components.get!ShimmerComponent()) {
        applyHoverBg(w, shimmer.step(dt));
      }
    }
    stopTimerIfIdle();
  }

  override void onWidgetReleased(Widget w) {
    active = active.remove!(a => a is w);
    stopTimerIfIdle();
  }

private:
  Widget[] active;
  TimerId timerId = invalidTimerId;

  /// Returns true while `w` is hovered or still fading back.
  static bool isHoverShown(Widget w) {
    const c = &w.components;
    return isEffectivelyVisible(w) && isEffectivelyEnabled(w) &&
      c.stateLook !is null && c.hoverState !is null &&
      (c.hoverState.isHovered || c.stateLook.getHoverProgress() > 0.0f);
  }

  void stopTimerIfIdle() {
    if (active.length == 0 && timerId != invalidTimerId) {
      if (host !is null) {
        host.stopTimer(timerId);
      }
      timerId = invalidTimerId;
    }
  }
}

unittest {
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.render.render_types : RectF;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.visible : VisibleWidget;

  const base = ColorF(0.0f, 0.2f, 0.4f, 1.0f);
  const accent = ColorF(1.0f, 0.8f, 0.6f, 1.0f);
  auto ui = makeHeadlessUiSystem();
  auto sys = new ShimmerSystem();
  sys.onRegister(ui);
  ButtonBuilder b;
  auto btn = b.hoverColors(base, accent)
    .build(ui, null, RectF(0, 0, 100, 30));
  auto shimmer = new ShimmerComponent(base, accent);
  btn.components.set(shimmer);
  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(0, 0, 100, 30), false, RectF.init),
  ];

  void tick() {
    sys.onTimer(ctx, sys.timerId, 0.1f);
  }

  void setHovered(bool on) {
    btn.components.hoverState.isHovered = on;
    sys.preLayout(ctx);
  }

  bool isRunning() {
    return sys.timerId != invalidTimerId;
  }

  sys.preLayout(ctx);
  assert(!isRunning());

  // The pointer position shifts the wave.
  const move = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion, AppEvent.MouseData(1, 25, 10)
  );
  assert(!sys.handleEvent(move, ctx).consumed);
  assert(shimmer.cursorNormX == 0.25f);

  // Over one wave the hover colour gets close to both ends, not past them.
  setHovered(true);
  setHovered(true);
  assert(isRunning() && sys.active.length == 1);
  float lowest = 1.0f;
  float highest = 0.0f;
  foreach (_; 0 .. 20) {
    tick();
    const float r = btn.components.stateLook.style.hovered.bg.r;
    assert(r >= base.r && r <= accent.r);
    lowest = r < lowest ? r : lowest;
    highest = r > highest ? r : highest;
  }
  assert(lowest < 0.1f && highest > 0.9f);

  // Ends with the hover, when disabled, hidden, released or unregistered.
  btn.components.hoverState.isHovered = false;
  tick();
  assert(!isRunning());
  setHovered(true);
  btn.inputEnabled = false;
  tick();
  assert(!isRunning());
  btn.inputEnabled = true;
  setHovered(true);
  btn.visible = false;
  tick();
  assert(!isRunning());
  btn.visible = true;
  setHovered(true);
  sys.onWidgetReleased(btn);
  assert(!isRunning());
  setHovered(true);
  assert(isRunning());
  sys.onUnregister();
  assert(!isRunning());
}
