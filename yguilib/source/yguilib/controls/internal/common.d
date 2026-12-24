/**
 * common.d - Shared input-state, registry, event, control root, and
 * composite tree helpers for `yguilib.controls`.
 */
module yguilib.controls.internal.common;

import std.typecons : Nullable;
import yguilib.commands.registry : CommandRegistry;
import yguilib.controls.options : ControlOptions, SizeOptions;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.style : CheckmarkStyle, defaultDisabledColors,
  WidgetColors;
import yguilib.events.app_event : ViewAppEventBuilder;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry,
  nullEventId;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.widget : ViewComponent, Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : applyBgAndBorderColors, applyColors,
  Border;
import yguilib.widgets.icon_comp : VectorIcon;
import yguilib.widgets.internal.layout_axis : Axis;
import yguilib.widgets.layout_comp : Size;

package(yguilib):

/// Updates `w.inputEnabled` to `enabled` and requests a visual update
/// when the state changed. `w` is allowed to be null (no-op).
void applyWidgetInputEnabled(Widget w, bool enabled) {
  if (w is null || w.getReleased() || w.inputEnabled == enabled) {
    return;
  }
  w.inputEnabled = enabled;
  w.update(WidgetUpdateScope.visuals);
}

/**
 * Returns the check mark shaped by `mark` in a box of side `side`. Icons are
 * drawn inside a border of width `borderWidth` from a whole logic unit, while
 * `CheckmarkStyle` is relative to the whole box.
 */
VectorIcon checkmarkFromSide(
  float side,
  float borderWidth,
  in CheckmarkStyle mark
) {
  import std.format : format;
  import std.math : floor;
  import yguilib.render.render_types : PointF;

  const float inner = side - borderWidth * 2.0f;
  assert(inner > 0.0f, "the border leaves no room for the mark");
  const float inset = floor(borderWidth);
  string inIcon(in PointF p) {
    return format!"%.3f %.3f"(p.x * side - inset, p.y * side - inset);
  }
  const string path = "M" ~ inIcon(mark.start) ~ "L" ~ inIcon(mark.corner) ~
    "L" ~ inIcon(mark.end);
  return VectorIcon("", path, inner);
}

/**
 * Event choice of a builder whose event has a default: not set (use the
 * default), or a custom id (null = no event).
 */
struct EventChoice {
  /// Chooses `newId` (null = no event).
  void setId(EventId newId) {
    custom = true;
    id = newId;
  }

  /// Returns `fallback` when nothing was chosen, else the chosen id (null =
  /// none); asserts any non-null result is registered in `registry`.
  EventId resolve(EventRegistry registry, EventId fallback) const {
    assert(registry !is null);
    const EventId res = custom ? id : fallback;
    assert(
      res.isNull || registry.isRegistered(res),
      "event id is not registered in this registry"
    );
    return res;
  }

private:
  bool custom;
  EventId id;
}

/// Builder of a control root and the rectangle it starts with.
struct ControlRoot {
  WidgetBuilder builder;
  RectF rect;
}

/**
 * Starts the root widget of a control: parent (may be null), name, the `Size`
 * component `size` and `rect` with the fixed dimensions of `size` applied.
 */
ControlRoot makeControlRoot(
  UiSystem ui,
  Widget parent,
  string name,
  RectF rect,
  Size size
) {
  assert(ui !is null, "ui must not be null");
  assert(size !is null, "size must not be null");
  const RectF initRect = SizeOptions.resolveInitialRect(rect, size);
  auto b = WidgetBuilder.make(ui)
    .parent(parent)
    .name(name)
    .rect(initRect)
    .component(size);
  return ControlRoot(b, initRect);
}

/// Composed root name + sizing options shared by sized control builders.
struct ControlBase {
  /// Returns a `ControlBase` with fallback `defaultName` (usable in struct
  /// field initializers).
  static ControlBase withDefaultName(string defaultName)
  nothrow @safe @nogc {
    ControlBase b;
    b.fDefaultName = defaultName;
    return b;
  }

  /// Sets the root widget name (empty or null = the default name).
  void setName(string widgetName) nothrow @safe @nogc {
    fName = widgetName;
  }

  /// Replaces the sizing options.
  void setSizing(SizeOptions opts) nothrow @safe @nogc {
    fSizing = opts;
  }

  /// The set name, or the default name.
  string resolvedName() const nothrow @safe @nogc {
    return orDefault(fName, fDefaultName);
  }

  /// The sizing options.
  ref SizeOptions sizing() return nothrow @safe @nogc {
    return fSizing;
  }

  /// Starts the control root widget using `resolvedName()` and `size`.
  /// `parent` is allowed to be null.
  ControlRoot startRoot(
    UiSystem ui,
    Widget parent,
    RectF rect,
    Size size
  ) const {
    return makeControlRoot(ui, parent, resolvedName(), rect, size);
  }

private:
  string fDefaultName;
  string fName;
  SizeOptions fSizing;
}

/// Asserts with `msg` that `id` is null or registered in `registry`.
void assertEventRegistered(EventRegistry registry, EventId id, string msg) {
  assert(registry !is null, "registry must not be null");
  assert(id.isNull || registry.isRegistered(id), msg);
}

/// Returns `id`, or `fallback` when `id` is null; asserts with `msg` that the
/// result is a non-null id registered in `registry`.
EventId resolveOptionalEvent(
  EventRegistry registry,
  EventId id,
  EventId fallback,
  string msg
) {
  const EventId res = id.isNull ? fallback : id;
  assert(!res.isNull, msg);
  assertEventRegistered(registry, res, msg);
  return res;
}

/// Returns a map of each of `ids` (none null) to itself.
EventIdMap identityEventMap(const(EventId)[] ids) {
  EventIdMap map;
  foreach (id; ids) {
    map.set(id, id);
  }
  return map;
}

/// Makes `w` the root of the view `viewName` that renames event `fromId` to
/// `toId` (null = suppress), and updates it.
void attachRenamedView(
  Widget w,
  string viewName,
  EventId fromId,
  EventId toId
) {
  assert(w !is null, "w must not be null");
  auto view = new ViewComponent();
  view.widgetViewName = viewName;
  view.renameIds.set(fromId, toId);
  w.components.view = view;
  w.update(WidgetUpdateScope.parentView);
}

/// Background and border of a widget.
struct FaceSpec {
  ColorF bg;
  ColorF border;
  /// Border width; 0 omits the border.
  float borderWidth = 0.0f;
  /// Corner radius; 0 gives a rectangular background and border.
  float cornerRadius = 0.0f;
}

/// Gives `b` the background and border of `face`.
void applyFace(WidgetBuilder b, in FaceSpec face) {
  assert(b !is null, "b must not be null");
  const bool rounded = face.cornerRadius > 0.0f;
  if (rounded) {
    b.roundBg(face.bg).bgRadius(face.cornerRadius);
  } else {
    b.bg(face.bg);
  }
  if (face.borderWidth > 0.0f) {
    b.border(face.border)
      .borderWidth(face.borderWidth)
      .borderStyle(rounded ? Border.Style.round : Border.Style.rect)
      .borderRadius(face.cornerRadius);
  }
}

/**
 * Returns the tooltip of a control bound to command `id`: its label followed
 * by its shortcut, for example `Play / Pause (Space / K)`. The command must
 * be registered in `commands`.
 */
string commandTooltipText(CommandRegistry commands, EventId id) {
  assert(commands !is null, "commands must not be null");
  const string label = commands.label(id);
  const string shortcut = commands.shortcutText(id);
  return shortcut.length == 0 ? label : label ~ " (" ~ shortcut ~ ")";
}

/// When `opts.tooltip` is not set, sets it to the tooltip of command
/// `commandId` (registered in `commands`), unless that text is empty.
void applyDefaultCommandTooltip(
  CommandRegistry commands,
  EventId commandId,
  ref ControlOptions opts
) {
  if (!opts.tooltip.isNull) {
    return;
  }
  const string tip = commandTooltipText(commands, commandId);
  if (tip.length > 0) {
    opts = opts.withTooltipText(tip);
  }
}

/**
 * Starts a full-window layer widget anchored to all four edges of `parent`
 * (allowed to be null) and sized by its content.
 */
WidgetBuilder fullWindowLayerBuilder(
  UiSystem ui,
  Widget parent,
  string layerName,
  RectF rect,
  bool visible
) {
  assert(ui !is null, "ui must not be null");
  return WidgetBuilder.make(ui)
    .parent(parent)
    .name(layerName)
    .rect(rect)
    .visible(visible)
    .autoSize()
    .anchorLeft(0.0f)
    .anchorTop(0.0f)
    .anchorRight(0.0f)
    .anchorBottom(0.0f);
}

/// Returns `value` when non-empty, or `fallback` otherwise.
string orDefault(string value, string fallback) nothrow @safe @nogc {
  return (value.length > 0) ? value : fallback;
}

/// Returns the first positive (> 0) value among `a`, `b`, `c`, or 0.0f.
float firstPositive(float a, float b, float c) nothrow @safe @nogc {
  if (a > 0.0f) {
    return a;
  }
  if (b > 0.0f) {
    return b;
  }
  if (c > 0.0f) {
    return c;
  }
  return 0.0f;
}

/// Returns the decrement arrow icon for `ax` (triangle left or up).
VectorIcon decArrowIcon(Axis ax) nothrow @safe @nogc {
  return VectorIcon(
    ax.isRow ? "M16 6L8 12L16 18Z" : "M6 16L12 8L18 16Z", ""
  );
}

/// Returns the increment arrow icon for `ax` (triangle right or down).
VectorIcon incArrowIcon(Axis ax) nothrow @safe @nogc {
  return VectorIcon(
    ax.isRow ? "M8 6L16 12L8 18Z" : "M6 8L12 16L18 8Z", ""
  );
}

/// Instantiates `V` and `C(ui)`, links them, and registers both in `ui`.
C registerWidgetViewPair(V, C)(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  auto view = new V();
  auto ctrl = new C(ui);
  ctrl.registerWidgetView(view);
  ui.getWidgetViews().register(view.getWidgetViewName(), view);
  ui.getWidgetViewControllers().register(ctrl.getControllerName(), ctrl);
  return ctrl;
}

/// Sends a `ViewAppEventBuilder` event carrying `payload` if `eventId` is not
/// null (it must be registered in `ui`).
void emitViewPayloadEvent(T)(
  UiSystem ui,
  EventId eventId,
  Widget viewWidget,
  T payload
) {
  assert(ui !is null, "ui must not be null");
  assert(viewWidget !is null, "viewWidget must not be null");
  if (eventId.isNull) {
    return;
  }
  auto ev = ViewAppEventBuilder(eventId)
    .widget(viewWidget)
    .viewWidget(viewWidget)
    .payload(payload)
    .build();
  ui.sendAppEvent(ev);
}

/// Sends a payload-less `ViewAppEventBuilder` event if `eventId` is not null.
void emitViewEvent(
  UiSystem ui,
  EventId eventId,
  Widget viewWidget
) {
  assert(ui !is null, "ui must not be null");
  assert(viewWidget !is null, "viewWidget must not be null");
  if (eventId.isNull) {
    return;
  }
  auto ev = ViewAppEventBuilder(eventId)
    .widget(viewWidget)
    .viewWidget(viewWidget)
    .build();
  ui.sendAppEvent(ev);
}

/// Discovered child widgets of a 3-child `[dec, middle, inc]` arrow composite.
struct ArrowCompositeParts {
  Widget dec;
  Widget middle;
  Widget inner;
  Widget inc;
}

/// Probes a 3-child `[dec, middle, inc]` composite where `middle` contains at
/// least one child (`inner`). `root` is allowed to be null (returns null
/// `Nullable`).
Nullable!ArrowCompositeParts findArrowComposite(Widget root) {
  if (root is null || root.getChildren().length != 3) {
    return Nullable!ArrowCompositeParts.init;
  }
  Widget middle = root.getChildren()[1];
  if (middle.getChildren().length == 0) {
    return Nullable!ArrowCompositeParts.init;
  }
  return Nullable!ArrowCompositeParts(
    ArrowCompositeParts(
      root.getChildren()[0],
      middle,
      middle.getChildren()[0],
      root.getChildren()[2]
    )
  );
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  const auto onColors = WidgetColors(
    ColorF(0.1f, 0.2f, 0.3f, 1.0f),
    ColorF(0.4f, 0.5f, 0.6f, 1.0f),
    ColorF(0.7f, 0.8f, 0.9f, 1.0f)
  );
  const auto offColors = defaultDisabledColors;

  // Null safety on color helpers
  applyColors(null, onColors);
  applyBgAndBorderColors(null, onColors.bg, onColors.border);

  auto btn = WidgetBuilder.make(ui).name("testBtn")
    .bg(offColors.bg).border(offColors.border).text("Click").build();
  applyColors(btn, onColors);
  assert(btn.components.background.color == onColors.bg);
  assert(btn.components.border.color == onColors.border);
  assert(btn.components.textLabel.color == onColors.text);

  applyWidgetInputEnabled(null, false);
  applyWidgetInputEnabled(btn, false);
  assert(!btn.inputEnabled);
  applyWidgetInputEnabled(btn, true);
  assert(btn.inputEnabled);

  btn.release();
  applyColors(btn, offColors);
  applyWidgetInputEnabled(btn, false);
}

unittest {
  assert(orDefault("custom", "fallback") == "custom");
  assert(orDefault("", "fallback") == "fallback");
  assert(orDefault(null, "fallback") == "fallback");

  assert(firstPositive(3.0f, 2.0f, 1.0f) == 3.0f);
  assert(firstPositive(0.0f, 2.0f, 1.0f) == 2.0f);
  assert(firstPositive(-1.0f, 0.0f, 5.0f) == 5.0f);
  assert(firstPositive(0.0f, -2.0f, 0.0f) == 0.0f);

  import yguilib.render.path2d : Path2d;

  // Every arrow is a filled glyph with valid path data.
  foreach (ax; [Axis(true), Axis(false)]) {
    assert(ax.decArrowIcon() != ax.incArrowIcon());
    foreach (icon; [ax.decArrowIcon(), ax.incArrowIcon()]) {
      assert(icon.stroke.length == 0);
      auto path = new Path2d();
      assert(path.addSvgPath(icon.fill));
    }
  }
}

unittest {
  import yguilib.controller : HandleResult;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : AppEvent;
  import yguilib.widgets.widget_view : findWidgetView, WidgetViewBase,
    WidgetViewControllerBase;

  static final class SampleView : WidgetViewBase {
    override bool update() {
      return false;
    }
  }

  static final class SampleController : WidgetViewControllerBase {
    this(UiSystem uiSystem) {
      assert(uiSystem !is null, "uiSystem must not be null");
      super(uiSystem);
    }

    override HandleResult handleEvent(AppEvent ev) {
      return super.handleEvent(ev);
    }
  }

  auto ui = new RecordingUiSystem();
  auto ctrl = registerWidgetViewPair!(SampleView, SampleController)(ui);
  assert(ctrl !is null);

  auto foundView = findWidgetView!SampleView(ui, "SampleView");
  assert(foundView !is null);
  assert(findWidgetView!SampleView(null, "SampleView") is null);
  assert(findWidgetView!SampleView(ui, "MissingView") is null);
  assert(ui.getWidgetViewControllers().findByName("SampleController") is ctrl);

  struct TestVal {
    ulong v;
  }

  auto viewWidget = ui.makeWidget();
  emitViewPayloadEvent(ui, nullEventId, viewWidget, TestVal(99));
  assert(ui.sentEvents.length == 0);

  const valueChanged = ui.getEvents().register("test.valueChanged");
  emitViewPayloadEvent(ui, valueChanged, viewWidget, TestVal(42));
  assert(ui.sentEvents.length == 1);
  assert(ui.sentEvents[0].getKind() == AppEvent.Kind.view);
  assert(ui.sentEvents[0].getView().id == valueChanged);
  assert(ui.sentEvents[0].getView().widget is viewWidget);
  assert(ui.sentEvents[0].getView().viewWidget is viewWidget);
  assert(ui.sentEvents[0].getView().payload.get!TestVal().v == 42);
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  assert(findArrowComposite(null).isNull);

  auto root = ui.makeWidget();
  auto c0 = ui.makeWidget();
  auto c1 = ui.makeWidget();
  root.addChild(c0);
  root.addChild(c1);
  assert(findArrowComposite(root).isNull);

  auto c2 = ui.makeWidget();
  root.addChild(c2);
  assert(findArrowComposite(root).isNull);

  auto c1Inner = ui.makeWidget();
  c1.addChild(c1Inner);
  auto found = findArrowComposite(root);
  assert(!found.isNull);
  auto parts = found.get();
  assert(
    parts.dec is c0 && parts.middle is c1 &&
    parts.inner is c1Inner && parts.inc is c2
  );
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.drawing_comp : Background;

  auto ui = new UiSystemImpl(null);
  auto size = Size.fixed(40.0f, 20.0f);
  auto root = makeControlRoot(
    ui, null, "root", RectF(1, 2, 5, 5), size
  );
  assert(root.rect == RectF(1, 2, 40, 20));
  applyFace(root.builder, FaceSpec(
    ColorF(0.1f, 0.1f, 0.1f, 1.0f), ColorF(1, 1, 1, 1), 1.0f, 3.0f
  ));
  auto w = root.builder.build();
  assert(w.name == "root" && w.rect == root.rect);
  assert(w.components.size is size);
  assert(w.components.background.style == Background.Style.round);
  assert(w.components.border.style == Border.Style.round);

  auto flat = WidgetBuilder.make(ui);
  applyFace(flat, FaceSpec(ColorF(0, 0, 0, 1), ColorF(1, 1, 1, 1)));
  auto f = flat.build();
  assert(f.components.background.style == Background.Style.rect);
  assert(f.components.border is null);
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  auto base = ControlBase.withDefaultName("control");
  assert(base.resolvedName() == "control");
  base.setName("");
  assert(base.resolvedName() == "control");
  base.setName("custom");
  assert(base.resolvedName() == "custom");

  base.setSizing(SizeOptions.fixed(40, 20));
  base.sizing() = base.sizing().withMinWidth(3);
  assert(base.sizing().hasMinWidth());
  auto size = base.sizing().resolveAuto();
  auto parent = ui.makeWidget();
  auto root = base.startRoot(ui, parent, RectF(1, 2, 5, 5), size);
  auto w = root.builder.build();
  assert(w.name == "custom" && w.rect == RectF(1, 2, 40, 20));
  assert(w.components.size is size && size.minWidth == 3);
  assert(parent.getChildren()[0] is w);
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  auto reg = ui.getEvents();
  const a = reg.register("test.common.a");
  const b = reg.register("test.common.b");

  assertEventRegistered(reg, nullEventId, "unregistered");
  assertEventRegistered(reg, a, "unregistered");
  assert(resolveOptionalEvent(reg, nullEventId, b, "unregistered") == b);
  assert(resolveOptionalEvent(reg, a, b, "unregistered") == a);
  assert(resolveOptionalEvent(reg, a, nullEventId, "unregistered") == a);

  const map = identityEventMap([a, b]);
  assert(map.length == 2);
  assert(*map.lookup(a) == a && *map.lookup(b) == b);
  assert(identityEventMap(null).empty);

  auto w = ui.makeWidget();
  attachRenamedView(w, "SomeView", a, b);
  assert(w.components.view.widgetViewName == "SomeView");
  assert(*w.components.view.renameIds.lookup(a) == b);
}

unittest {
  import yguilib.commands.registry : CommandDef, CommandInfo;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.layout_comp : SizingMode;

  static struct Cmds {
    CommandDef play;
    CommandDef silent;
  }

  auto ui = new UiSystemImpl(null);
  auto commands = ui.getCommands();
  const cmds = commands.registerSet!Cmds("test.common.cmd", [
    CommandInfo("play", "Play"),
    CommandInfo("silent", ""),
  ]);

  ControlOptions opts;
  applyDefaultCommandTooltip(commands, cmds.silent.id, opts);
  assert(opts.tooltip.isNull);
  applyDefaultCommandTooltip(commands, cmds.play.id, opts);
  assert(opts.tooltip.get == "Play");
  auto custom = ControlOptions().withTooltipText("Custom");
  applyDefaultCommandTooltip(commands, cmds.play.id, custom);
  assert(custom.tooltip.get == "Custom");

  auto parent = ui.makeWidget();
  const rect = RectF(1, 2, 3, 4);
  auto layer = fullWindowLayerBuilder(ui, parent, "layer", rect, false)
    .build();
  assert(layer.name == "layer" && layer.rect == rect && !layer.visible);
  assert(parent.getChildren()[0] is layer);
  assert(layer.components.size.width.mode == SizingMode.auto_);
  assert(layer.components.size.height.mode == SizingMode.auto_);
  const anchor = layer.components.anchor;
  assert(anchor.left.get == 0 && anchor.top.get == 0);
  assert(anchor.right.get == 0 && anchor.bottom.get == 0);
  auto shown = fullWindowLayerBuilder(ui, null, "shown", rect, true).build();
  assert(shown.visible);
}
