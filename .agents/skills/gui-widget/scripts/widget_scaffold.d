/**
 * Scaffolds new GUI modules: a widget builder (inline tier), a composite
 * control (view tier), or a generic component and system (system tier).
 */
module widget_scaffold;

import std.array : appender, replace;
import std.ascii : toLower;
import std.file : exists, mkdirRecurse, write;
import std.path : dirName;
import std.stdio : stderr, writefln, writeln;

struct ScaffoldOptions {
  string name = null;
  string tier = "inline";
  string modName = null;
  string outPath = null;
  bool dryRun = false;
}

int runScaffoldCommand(in ScaffoldOptions opts) {
  if (opts.tier != "inline" && opts.tier != "view" && opts.tier != "system") {
    stderr.writeln("Error: --tier must be 'inline', 'view', or 'system'.");
    return 1;
  }
  const string modName = (opts.modName !is null && opts.modName.length > 0)
    ? opts.modName
    : "yvidtrim." ~ toSnakeCase(opts.name);
  const string outPath = (opts.outPath !is null && opts.outPath.length > 0)
    ? opts.outPath
    : derivePathFromModule(modName);

  const string code = generateScaffold(opts.name, modName, opts.tier);
  if (opts.dryRun) {
    writefln("// --- DRY RUN: %s (tier: %s) ---", outPath, opts.tier);
    writeln(code);
    return 0;
  }
  if (exists(outPath)) {
    stderr.writefln("Error: File '%s' already exists.", outPath);
    return 1;
  }

  const string parentDir = dirName(outPath);
  if (parentDir.length > 0 && !exists(parentDir)) {
    mkdirRecurse(parentDir);
  }
  write(outPath, code);
  writefln(
    "Scaffolded %s (%s tier) -> %s",
    opts.name,
    opts.tier,
    outPath
  );
  return 0;
}

private:

string toCamelCase(string pascal) {
  if (pascal.length == 0) {
    return "widget";
  }
  return [cast(char) toLower(pascal[0])].idup ~ pascal[1 .. $];
}

string toSnakeCase(string pascal) {
  auto buf = appender!string();
  foreach (i, char c; pascal) {
    if (c >= 'A' && c <= 'Z') {
      if (i > 0) {
        buf.put('_');
      }
      buf.put(cast(char) toLower(c));
    } else {
      buf.put(c);
    }
  }
  return buf.data;
}

string derivePathFromModule(string modName) {
  import std.algorithm : startsWith;

  const string rel = modName.replace(".", "/") ~ ".d";
  if (modName.startsWith("yguilib.")) {
    return "yguilib/source/" ~ rel;
  }
  return "source/" ~ rel;
}

string applyPlaceholders(
  string tmpl,
  string widgetName,
  string camelName,
  string modName
) {
  return tmpl
    .replace("__SNAKE__", toSnakeCase(widgetName))
    .replace("__NAME__", widgetName)
    .replace("__CAMEL__", camelName)
    .replace("__MOD__", modName);
}

string generateScaffold(string widgetName, string modName, string tier) {
  const string camelName = toCamelCase(widgetName);
  if (tier == "view") {
    return applyPlaceholders(
      viewTemplatePart1() ~ viewTemplatePart2() ~ viewTemplatePart3()
        ~ viewTemplateTest(),
      widgetName,
      camelName,
      modName
    );
  }
  if (tier == "system") {
    return applyPlaceholders(
      systemTemplatePart1() ~ systemTemplatePart2(),
      widgetName,
      camelName,
      modName
    );
  }
  return applyPlaceholders(
    inlineTemplatePart1() ~ inlineTemplatePart2(),
    widgetName,
    camelName,
    modName
  );
}

string inlineTemplatePart1() {
  return
`/**
 * __SNAKE__.d - Reusable __NAME__ widget builder and configuration.
 */
module __MOD__;

import yguilib.events.event_id : EventId;
import yguilib.render.render_types : RectF;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.input_comp : PressAction;
import yguilib.widgets.layout_comp : AlignItems, JustifyContent;

/// Visual styling and sizing configuration for __NAME__.
struct __NAME__Style {
  float width = 160.0f;
  float height = 36.0f;
  float cornerRadius = 6.0f;
  float fontSize = 13.0f;
  ThemeColor bg = ThemeColor.fromRole(ColorRole.controlBg);
  ThemeColor border = ThemeColor.fromRole(ColorRole.controlBorder);
  ThemeColor text = ThemeColor.fromRole(ColorRole.text);
}

/// Fluent builder constructing a __NAME__ widget tree.
struct __NAME__Builder {
  ref __NAME__Builder name(string controlName) return {
    widgetName = controlName;
    return this;
  }

  ref __NAME__Builder caption(string text) return {
    labelText = text;
    return this;
  }

  ref __NAME__Builder style(in __NAME__Style s) return {
    cfg = s;
    return this;
  }

  /// Event sent by a click, Enter or Space (null = not clickable).
  ref __NAME__Builder event(EventId customEventId) return {
    actionEvent = customEventId;
    return this;
  }
`;
}

string inlineTemplatePart2() {
  return
`
  /// Builds the __NAME__ widget tree. parent may be null in isolated tests.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    const string rootName =
      (widgetName.length > 0) ? widgetName : "__CAMEL__";

    auto b = WidgetBuilder.make(ui)
      .parent(parent)
      .name(rootName)
      .rect(rect)
      .fixedSize(cfg.width, cfg.height)
      .paddingVh(4, 10)
      .flexRow()
      .gap(8.0f)
      .justify(JustifyContent.center)
      .alignItems(AlignItems.center)
      .roundBg(cfg.bg)
      .bgRadius(cfg.cornerRadius)
      .border(cfg.border)
      .borderWidth(1.0f);
    if (!actionEvent.isNull) {
      auto action = new PressAction();
      action.event = actionEvent;
      b.handleInput(true).focus(false).component(action);
    }
    auto root = b.build();

    WidgetBuilder.make(ui)
      .parent(root)
      .name(rootName ~ "Label")
      .autoSize()
      .text(labelText)
      .textColor(cfg.text)
      .fontSize(cfg.fontSize)
      .textAlign(TextLabel.Alignment.center)
      .build();

    return root;
  }

private:
  __NAME__Style cfg;
  string widgetName = null;
  string labelText = "__NAME__";
  EventId actionEvent;
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.layout_comp : SizingMode;

  auto ui = makeHeadlessUiSystem();
  const actionEv = ui.getEvents().register("test.__CAMEL__Action");
  __NAME__Builder b;
  auto root = b
    .name("test__NAME__")
    .caption("Sample")
    .event(actionEv)
    .build(ui, null, RectF(0, 0, 160, 36));

  assert(root !is null);
  assert(root.name == "test__NAME__");
  assert(root.getChildren().length == 1);
  assert(root.components.size !is null);
  assert(root.components.size.width.mode == SizingMode.fixed);
  assert(root.handleInput && root.components.focus !is null);
  assert(root.components.pressAction.event == actionEv);

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(root);
}
`;
}

string viewTemplatePart1() {
  return
`/**
 * __SNAKE__.d - Composite __NAME__ control:
 * model, view, controller and builder.
 *
 * The button sends "press" to the controller, which answers with the declared
 * event "activated"; ViewArguments maps that to the event of the user. The
 * user's controller then changes the model, and the view shows it.
 */
module __MOD__;

import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId, EventIdMap;
import yguilib.events.payload : ViewEventDef;
import yguilib.model : VersionedModel;
import yguilib.model_store : ModelReader;
import yguilib.render.render_types : RectF;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : isEffectivelyEnabled, Widget,
  WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : AlignItems;
import yguilib.widgets.widget_view : findWidgetView, passViewEvent,
  WidgetViewBase, WidgetViewControllerBase;

/// State shown by __NAME__.
final class __NAME__Model : VersionedModel {
  string getCaption() const {
    return fCaption;
  }

  void setCaption(string caption) {
    if (caption == fCaption) {
      return;
    }
    edit();
    fCaption = caption;
    commit();
  }

private:
  string fCaption;
}

/// Event ids of __NAME__.
struct __NAME__Events {
  /// Internal: the button was pressed.
  EventId press;
  /// Declared event sent from the root to user code.
  ViewEventDef!void activated;
}

enum __CAMEL__WidgetViewName = "__NAME__WidgetView";

/// Name of the __NAME__Model in ViewArguments.models.
enum __CAMEL__ModelParam = "model";

/// Visual styling for __NAME__.
struct __NAME__Style {
  float width = 220.0f;
  float height = 36.0f;
  float cornerRadius = 6.0f;
  float fontSize = 13.0f;
  ThemeColor bg = ThemeColor.fromRole(ColorRole.controlBg);
  ThemeColor border = ThemeColor.fromRole(ColorRole.controlBorder);
  ThemeColor text = ThemeColor.fromRole(ColorRole.text);
}

/// Shows the __NAME__Model of each bound __NAME__ root.
final class __NAME__WidgetView : WidgetViewBase {
  /// Sets the UiSystem used to subscribe bound entries in ModelStore.
  void setUiSystem(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    fUiSystem = uiSystem;
  }

  /// Binds a root built with a __NAME__Model argument to its label.
  void bind__NAME__(Widget root, Widget label) {
    assert(root !is null, "root must not be null");
    assert(label !is null, "label must not be null");
    auto model = cast(__NAME__Model)
      root.components.viewArgs.models[__CAMEL__ModelParam];
    assert(model !is null, "model argument is not a __NAME__Model");
    registerViewWidget(root);
    auto entry = new __NAME__Entry(model, label);
    entries[root] = entry;
    if (fUiSystem !is null && !model.getSlotId().isNull()) {
      fUiSystem.getModelStore().watchWidgetView(
        model.getSlotId(), root, &entry.syncVoid
      );
    }
  }

  override void unregisterViewWidget(Widget viewWidget) {
    entries.remove(viewWidget);
    super.unregisterViewWidget(viewWidget);
  }

  override void update() {
    foreach (e; entries) {
      e.sync();
    }
  }

private:
  UiSystem fUiSystem;
  __NAME__Entry[Widget] entries;
}

/// Turns "press" of bound roots into "activated".
final class __NAME__WidgetViewController : WidgetViewControllerBase {
  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    super(uiSystem);
    fEvents = uiSystem.getEvents().set!__NAME__Events();
  }

  override bool handleEvent(in AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view ||
        ev.getView().id != fEvents.press) {
      return false;
    }
    // It may have been disabled after the event was queued.
    Widget root = ev.getView().viewWidget;
    if (root !is null && isEffectivelyEnabled(root)) {
      passViewEvent(
        getUiSystem(), root,
        ViewAppEventBuilder(fEvents.activated.id)
          .widget(root)
          .viewWidget(root)
          .build()
      );
    }
    return true;
  }

private:
  const __NAME__Events fEvents;
}
`;
}

string viewTemplatePart2() {
  return
`
/// Registers the events, model type, view and controller of __NAME__ in ui,
/// once at startup. The caller pushes the result (UiSystem.pushController).
__NAME__WidgetViewController register__NAME__(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  ui.getEvents().registerSet!__NAME__Events("__CAMEL__");
  ui.getModels().register!__NAME__Model("__CAMEL__.model");
  auto view = new __NAME__WidgetView();
  view.setUiSystem(ui);
  auto ctrl = new __NAME__WidgetViewController(ui);
  ctrl.registerWidgetView(view);
  ui.getWidgetViews().register(view.getWidgetViewName(), view);
  ui.getWidgetViewControllers().register(ctrl.getControllerName(), ctrl);
  return ctrl;
}

/// Fluent builder constructing a composite __NAME__ widget tree.
struct __NAME__Builder {
  ref __NAME__Builder name(string controlName) return {
    widgetName = controlName;
    return this;
  }

  /// Model to show (required, not null).
  ref __NAME__Builder model(__NAME__Model m) return {
    assert(m !is null, "m must not be null");
    userModel = m;
    return this;
  }

  /// Event sent instead of __NAME__Events.activated.
  ref __NAME__Builder event(EventId customEventId) return {
    actionEvent = customEventId;
    return this;
  }

  ref __NAME__Builder style(in __NAME__Style s) return {
    cfg = s;
    return this;
  }

  /// Builds the composite widget. parent may be null in isolated tests.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    assert(userModel !is null, "__NAME__ needs a model");
    auto view = findWidgetView!__NAME__WidgetView(
      ui, __CAMEL__WidgetViewName
    );
    assert(view !is null, "call register__NAME__ first");
    const string rootName =
      (widgetName.length > 0) ? widgetName : "__CAMEL__";

    auto b = WidgetBuilder.make(ui)
      .parent(parent)
      .name(rootName)
      .rect(rect)
      .fixedSize(cfg.width, cfg.height)
      .paddingVh(4, 10)
      .flexRow()
      .gap(8.0f)
      .alignItems(AlignItems.center)
      .roundBg(cfg.bg)
      .bgRadius(cfg.cornerRadius)
      .border(cfg.border)
      .borderWidth(1.0f);
    addView(ui, b);
    Widget root = b.build();
    Widget label = buildParts(ui, root, rootName);
    view.bind__NAME__(root, label);
    return root;
  }
`;
}

string viewTemplatePart3() {
  return
`
private:
  __NAME__Style cfg;
  string widgetName = null;
  __NAME__Model userModel;
  EventId actionEvent;

  /// Adds the view with its declared event and model to root builder "b".
  void addView(UiSystem ui, WidgetBuilder b) {
    const ev = ui.getEvents().set!__NAME__Events();
    // Mapped to itself, so that the event gets the root as its view widget.
    EventIdMap renames;
    renames.set(ev.press, ev.press);
    b.viewEvents(renames)
      .viewName(__CAMEL__WidgetViewName)
      .declareEvent(ev.activated.id)
      .declareModel(
        __CAMEL__ModelParam, ui.getModels().idFromType!__NAME__Model()
      )
      .argModel(__CAMEL__ModelParam, userModel);
    if (!actionEvent.isNull) {
      b.argEvent(ev.activated.id, actionEvent);
    }
  }

  /// Builds the children of the root and returns the label.
  Widget buildParts(UiSystem ui, Widget root, string rootName) {
    Widget label = WidgetBuilder.make(ui)
      .parent(root)
      .name(rootName ~ "Label")
      .autoSize()
      .fractionWidth(1.0f)
      .text(userModel.getCaption())
      .textColor(cfg.text)
      .fontSize(cfg.fontSize)
      .build();

    ButtonBuilder btn;
    btn.name(rootName ~ "Btn")
      .text("OK")
      .sizing(SizeOptions().withAutoWidth().withFixedHeight(24.0f))
      .activation(ActivationOptions.fromAction(
        ui.getEvents().set!__NAME__Events().press
      ))
      .build(ui, root, RectF(0, 0, 0, 24));
    return label;
  }
}

private:

/// State of one bound __NAME__.
final class __NAME__Entry {
  this(__NAME__Model model, Widget label) {
    assert(model !is null, "model must not be null");
    assert(label !is null, "label must not be null");
    fReader = ModelReader!__NAME__Model(model);
    fLabel = label;
  }

  /// Shows the model if it changed; returns true if it did.
  bool sync() {
    if (!fReader.changed()) {
      return false;
    }
    fLabel.components.textLabel.caption = fReader.get().getCaption();
    fLabel.update(WidgetUpdateScope.content);
    return true;
  }

  void syncVoid() {
    sync();
  }

private:
  ModelReader!__NAME__Model fReader;
  Widget fLabel;
}
`;
}

string viewTemplateTest() {
  return
`
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto ctrl = register__NAME__(ui);
  const ev = ui.getEvents().set!__NAME__Events();
  const customEv = ui.getEvents().register("test.customEv");
  // A model change reaches the label via ModelStore watch.
  auto model = new __NAME__Model();
  auto hModel = ui.getModelStore().registerShared(model);
  hModel.mutate((m) { m.setCaption("First"); });

  __NAME__Builder b;
  auto root = b
    .name("test__NAME__")
    .model(model)
    .event(customEv)
    .build(ui, null, RectF(0, 0, 220, 36));
  assert(root.getChildren().length == 2);
  auto label = root.getChildren()[0].components.textLabel;
  assert(label.caption == "First");
  const user = root.components.viewArgs.events.lookup(ev.activated.id);
  assert(user !is null && *user == customEv);

  // A model change reaches the label when the loop runs.
  hModel.mutate((m) { m.setCaption("Second"); });
  ui.runQueuedEvents();
  assert(label.caption == "Second");

  // The internal event is consumed, others are not.
  const press = ViewAppEventBuilder(ev.press)
    .widget(root).viewWidget(root).build();
  assert(ctrl.handleEvent(press));
  const other = ViewAppEventBuilder(customEv)
    .widget(root).viewWidget(root).build();
  assert(!ctrl.handleEvent(other));

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(root);
}
`;
}

string systemTemplatePart1() {
  return
`/**
 * __SNAKE__.d - __NAME__ behavior:
 * a component any widget can have and the
 * WidgetSystem that animates such widgets.
 */
module __MOD__;

import std.algorithm.mutation : remove;
import std.algorithm.searching : canFind;
import yguilib.timers : invalidTimerId, TimerId, TimerIntervalMs, TimerMode;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext;
import yguilib.widgets.widget : isEffectivelyVisible, Widget,
  WidgetComponent, WidgetUpdateScope;

/// Enables the __NAME__ behavior of a widget. After setting isActive call
/// Widget.update with WidgetUpdateScope.visuals, so that a frame follows.
final class __NAME__Component : WidgetComponent {
  bool isActive;

  /// Seconds since the behavior became active.
  float getElapsedSec() const {
    return fElapsedSec;
  }

private:
  float fElapsedSec = 0.0f;
}
`;
}

string systemTemplatePart2() {
  return
`
/// Animates widgets with an active __NAME__Component. Register it with
/// UiSystem.registerWidgetSystem.
final class __NAME__System : WidgetSystem {
  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.preLayout;
  }

  override void onUnregister() {
    active = null;
    stopTimer(timerId);
    super.onUnregister();
  }

  /// Notices widgets that have become active.
  override void preLayout(ref WidgetSystemContext ctx) {
    foreach (ref vw; ctx.getPreLayoutWidgets()) {
      Widget w = vw.widget;
      if (isAnimated(w) && !active.canFind!((a, b) => a is b)(w)) {
        w.components.get!__NAME__Component().fElapsedSec = 0.0f;
        active ~= w;
      }
    }
    if (active.length > 0 && timerId == invalidTimerId) {
      timerId = startTimer(TimerIntervalMs.fps60, TimerMode.repeat);
    }
  }

  override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
    if (id == invalidTimerId || id != timerId) {
      return;
    }
    active = active.remove!(w => !isAnimated(w));
    foreach (w; active) {
      // TODO change the look of the widget here.
      w.components.get!__NAME__Component().fElapsedSec += dt;
      w.update(WidgetUpdateScope.visuals);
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

  static bool isAnimated(Widget w) {
    auto c = w.components.get!__NAME__Component();
    return c !is null && c.isActive && isEffectivelyVisible(w);
  }

  /// An idle system must not keep a timer: the event loop sleeps then.
  void stopTimerIfIdle() {
    if (active.length == 0) {
      stopTimer(timerId);
    }
  }
}

unittest {
  import yguilib.render.render_types : RectF;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.visible : VisibleWidget;

  auto ui = makeHeadlessUiSystem();
  auto sys = new __NAME__System();
  sys.onRegister(ui);
  auto comp = new __NAME__Component();
  auto w = WidgetBuilder.make(ui)
    .name("animated")
    .fixedSize(100, 30)
    .component(comp)
    .build();
  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.unclippedWidgets = [
    VisibleWidget(w, RectF(0, 0, 100, 30), false, RectF.init),
  ];

  // No timer while idle.
  sys.preLayout(ctx);
  assert(sys.timerId == invalidTimerId);

  comp.isActive = true;
  sys.preLayout(ctx);
  assert(sys.timerId != invalidTimerId);
  sys.onTimer(ctx, sys.timerId, 0.5f);
  assert(comp.getElapsedSec() == 0.5f);

  comp.isActive = false;
  sys.onTimer(ctx, sys.timerId, 0.5f);
  assert(sys.timerId == invalidTimerId);

  comp.isActive = true;
  sys.preLayout(ctx);
  sys.onWidgetReleased(w);
  assert(sys.timerId == invalidTimerId);
}
`;
}
