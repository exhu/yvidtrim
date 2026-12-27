/**
 * combobox.d - Select-only combobox: a push button showing the selected item
 * which opens a `PopupMenu` drop-down below it.
 *
 * The selection lives in a `ComboBoxModel`. Choosing another item commits the
 * model and then sends the changed event (`ComboBoxSelection` payload,
 * `viewWidget` = the combobox). Setup: push `registerComboBox(ui)` once (or
 * `registerStandardControls(ui)`), build the shared popup menu layer
 * (`createPopupMenuLayer`), then build boxes with `ComboBoxBuilder`.
 * A combobox with `inputEnabled == false` does not open.
 *
 * The box is a `ButtonBuilder` button showing the selected item, without a
 * component or system of its own: the drop-down chevron is an icon child in
 * the right padding of the button.
 */
module yguilib.controls.combobox;

import std.typecons : Nullable;
import yguilib.controller : HandleResult;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.options : ActivationOptions, ControlOptions,
  SizeOptions;
import yguilib.controls.internal.common : ControlBase, EventChoice,
  attachRenamedView, emitViewPayloadEvent, registerWidgetViewPair;
import yguilib.controls.internal.composite_view : ModelHandleBinding,
  findBuilderView, findEntry, findOwningView;
import yguilib.controls.popup_menu : MenuItem, PopupMenu, PopupMenuBuilder,
  PopupMenuItem;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, nullEventId;
import yguilib.events.payload : ViewEventDef;
import yguilib.internal.common : absOriginOf;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.model_store : ModelHandle, ModelReader, ModelSlotId;
import yguilib.render.render_types : PointF, RectF;
import yguilib.style : ComboBoxArrowStyle, ComboBoxStyle, IconStyle,
  PopupMenuStyle;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
import yguilib.widgets.layout_comp : Size, SizingMode;
import yguilib.widgets.state_look_comp : StateLook;
import yguilib.widgets.widget : isEffectivelyEnabled, Widget,
  WidgetUpdateScope;
import yguilib.widgets.widget_view : findWidgetView, WidgetViewBase,
  WidgetViewControllerBase;

/// Registered name of `ComboBoxWidgetView` in `UiRegistry`.
enum comboBoxWidgetViewName = "ComboBoxWidgetView";

/// Items and selection of a combobox.
final class ComboBoxModel : VersionedModel {
  string[] items;
  /// Index into `items`; ignored while `items` is empty.
  size_t selected;
}

/// Payload of the changed event.
struct ComboBoxSelection {
  size_t index;
}

/// Event set of the combobox (prefix `"yguilib.combobox"`), registered by
/// `registerControlEvents`.
struct ComboBoxEvents {
  /// Default view event sent after the user selects another item.
  ViewEventDef!ComboBoxSelection changed;
  /// Internal button action of a combobox before renaming.
  EventId pressInternal;
  /// Translated button action handled by `ComboBoxWidgetViewController`.
  EventId press;
  /// Drop-down action handled by `ComboBoxWidgetViewController`.
  EventId menuAction;
}

/// WidgetView holding the built comboboxes and syncing their captions.
final class ComboBoxWidgetView : WidgetViewBase {
  /// Returns the drop-down menu of combobox `w`, or null when `w` (allowed
  /// to be null) is not a registered combobox.
  PopupMenu findMenu(Widget w) {
    ComboBoxEntry e = findEntry(entries, w);
    return e is null ? null : e.menu;
  }

  override void unregisterViewWidget(Widget viewWidget) {
    if (ComboBoxEntry e = findEntry(entries, viewWidget)) {
      entries.remove(viewWidget);
      disposeMenu(e);
    }
    super.unregisterViewWidget(viewWidget);
  }

  override void update() {
    foreach (e; entries) {
      e.syncView();
    }
  }

private:
  ComboBoxEntry[Widget] entries;

  void addEntry(ComboBoxEntry e) {
    registerViewWidget(e.widget);
    entries[e.widget] = e;
    e.reader.changed();
    syncEntry(e);
    const ModelSlotId slot = e.handle.getSlotId();
    if (auto store = e.ui.getModelStore()) {
      if (!slot.isNull) {
        store.watchWidgetView(slot, e.widget, &e.syncView);
      }
    }
  }

  /// Returns the entry whose menu panel is `panel`, or null.
  ComboBoxEntry findEntryByPanel(Widget panel) {
    foreach (e; entries) {
      if (e.menu.getRootWidget() is panel) {
        return e;
      }
    }
    return null;
  }

  static void disposeMenu(ComboBoxEntry e) {
    Widget panel = e.menu.getRootWidget();
    if (panel.getReleased()) {
      return;
    }
    e.menu.close();
    e.ui.releaseWidget(panel);
  }

  static void syncEntry(ComboBoxEntry e) {
    const ComboBoxModel m = e.handle.get();
    PopupMenuItem[] items;
    items.reserve(m.items.length);
    foreach (caption; m.items) {
      items ~= PopupMenuItem.item(caption, caption, "");
    }
    e.menu.items(items);
    const string caption = captionFromModel(m);
    auto label = e.widget.components.textLabel;
    if (label.caption != caption || label.sizeCaptions != m.items) {
      label.sizeCaptions = m.items.dup;
      label.caption = caption;
      e.widget.update(WidgetUpdateScope.content);
    }
  }
}

/// Controller opening drop-downs and applying selections.
final class ComboBoxWidgetViewController : WidgetViewControllerBase {
  @disable this();

  /// Constructs a `ComboBoxWidgetViewController` bound to `ui`.
  this(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    super(ui);
    fEvents = ui.getEvents().set!ComboBoxEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.view) {
      const id = ev.getView().id;
      if (id == fEvents.press) {
        return handlePress(ev);
      }
      if (id == fEvents.menuAction) {
        return handleMenuAction(ev);
      }
    }
    return super.handleEvent(ev);
  }

private:
  ComboBoxEvents fEvents;

  HandleResult handlePress(AppEvent ev) {
    Widget target = ev.getView().viewWidget;
    auto view = findOwningView!ComboBoxWidgetView(views, target);
    ComboBoxEntry e = view is null ? null : findEntry(view.entries, target);
    if (e is null) {
      return super.handleEvent(ev);
    }
    const ComboBoxModel m = e.handle.get();
    if (!isEffectivelyEnabled(target) || m.items.length == 0) {
      return HandleResult.consumed();
    }
    const PointF origin = absOriginOf(target);
    // The drop-down is at least as wide as the button.
    Widget panel = e.menu.getRootWidget();
    panel.components.size.minWidth = target.rect.width;
    panel.update(WidgetUpdateScope.layout);
    e.menu.open(PointF(origin.x, origin.y + target.rect.height));
    if (m.selected < m.items.length) {
      e.menu.setHighlighted(Nullable!size_t(m.selected));
    }
    return HandleResult.consumed();
  }

  HandleResult handleMenuAction(AppEvent ev) {
    ComboBoxEntry e;
    foreach (v; views) {
      if (auto cv = cast(ComboBoxWidgetView) v) {
        e = cv.findEntryByPanel(ev.getView().viewWidget);
        if (e !is null) {
          break;
        }
      }
    }
    if (e is null) {
      return super.handleEvent(ev);
    }
    const size_t index = ev.getView().payload.get!MenuItem().index;
    const ComboBoxModel m = e.handle.get();
    if (!isEffectivelyEnabled(e.widget) || index >= m.items.length
        || index == m.selected) {
      return HandleResult.consumed();
    }
    auto edit = e.handle.edit();
    edit.selected = index;
    e.handle.commit(edit);
    ComboBoxWidgetView.syncEntry(e);
    emitViewPayloadEvent(
      getUiSystem(), e.changedEvent, e.widget, ComboBoxSelection(index)
    );
    return HandleResult.consumed();
  }
}

/// Registers `ComboBoxWidgetView` and `ComboBoxWidgetViewController` in `ui`
/// and returns the controller to push onto the stack.
ComboBoxWidgetViewController registerComboBox(UiSystem ui) {
  return registerWidgetViewPair!(
    ComboBoxWidgetView,
    ComboBoxWidgetViewController
  )(ui);
}

/// Closes the drop-down of combobox `w`; no-op when it is closed or `w`
/// (allowed to be null) is not a registered combobox.
void closeComboBoxMenu(UiSystem ui, Widget w) {
  assert(ui !is null, "ui must not be null");
  auto view = findWidgetView!ComboBoxWidgetView(ui, comboBoxWidgetViewName);
  if (view is null) {
    return;
  }
  if (PopupMenu menu = view.findMenu(w)) {
    menu.close();
  }
}

/// Fluent builder for comboboxes; `tracker` is required.
struct ComboBoxBuilder {
  /// Sets the widget name (default `"comboBox"`); the menu appends `Menu`.
  ref ComboBoxBuilder name(string widgetName) return {
    fBase.setName(widgetName);
    return this;
  }

  /**
   * Sets the sizing; unset axes take the `build` rect size. An auto width
   * fits the widest item, with the rect width as the minimum unless `s` sets
   * one.
   */
  ref ComboBoxBuilder sizing(SizeOptions s) return {
    fBase.setSizing(s);
    return this;
  }

  /// Sets visibility, focus, anchor and tooltip of the box.
  ref ComboBoxBuilder options(ControlOptions o) return {
    fOptions = o;
    return this;
  }

  /// Sets the visual style.
  ref ComboBoxBuilder style(in ComboBoxStyle s) return {
    fStyle = s;
    return this;
  }

  /// Sets the model directly (auto-registered as widget-owned if needed).
  ref ComboBoxBuilder model(ComboBoxModel m) return {
    fModel.setModel(m);
    return this;
  }

  /// Sets the model handle (auto-registered as widget-owned if standalone).
  ref ComboBoxBuilder modelHandle(ModelHandle!ComboBoxModel h) return {
    fModel.setHandle(h);
    return this;
  }

  /// Sets the tracked model (a new tracker sharing `t`'s model).
  ref ComboBoxBuilder tracker(ref ModelTracker!ComboBoxModel t) return {
    fModel.setTracker(t);
    return this;
  }

  /// Sets the changed event (default `ComboBoxEvents.changed`; null sends
  /// none).
  ref ComboBoxBuilder changedEvent(EventId id) return {
    fChanged.setId(id);
    return this;
  }

  /// Sets an optional `UiRegistry` override; null falls back to `ui`.
  ref ComboBoxBuilder registry(UiRegistry reg) return {
    fRegistry = reg;
    return this;
  }

  /// Builds the combobox; `parent` may be null. The popup menu layer must
  /// already exist.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    const ComboBoxModel rawModel = fModel.requireRaw("model() is required");
    assert(rect.width > 0.0f && rect.height > 0.0f, "rect must have a size");
    const ev = ui.getEvents().set!ComboBoxEvents();
    const string rootName = fBase.resolvedName();
    ButtonBuilder bb;
    Widget w = bb.name(rootName)
      .style(fStyle.button)
      .text(captionFromModel(rawModel))
      .sizing(SizeOptions.fromSize(sizeFor(rect)))
      .options(fOptions)
      .activation(ActivationOptions.fromAction(ev.pressInternal))
      .build(ui, parent, rect);
    auto handle = fModel.requireForWidget(ui, w, "model() is required");
    w.components.pressAction.yieldsEnter = true;
    w.components.textLabel.sizeCaptions = handle.get().items.dup;
    buildArrow(ui, w);
    attachRenamedView(w, comboBoxWidgetViewName, ev.pressInternal, ev.press);

    PopupMenu menu = buildMenu(ui, rootName ~ "Menu", rect.width);
    if (auto view = findBuilderView!ComboBoxWidgetView(
      ui, fRegistry, comboBoxWidgetViewName
    )) {
      auto e = new ComboBoxEntry(ui, w, menu, handle);
      e.changedEvent = fChanged.resolve(ui.getEvents(), ev.changed.id);
      view.addEntry(e);
    }
    return w;
  }

private:
  ComboBoxStyle fStyle;
  ModelHandleBinding!ComboBoxModel fModel;
  ControlBase fBase = ControlBase.withDefaultName("comboBox");
  ControlOptions fOptions;
  EventChoice fChanged;
  UiRegistry fRegistry;

  Size sizeFor(RectF rect) {
    Size sz = fBase.sizing.resolveFixedRect(rect);
    if (!fBase.sizing.hasCustomSize() && !fBase.sizing.hasMinWidth() &&
        sz.width.mode == SizingMode.auto_) {
      sz.minWidth = rect.width;
    }
    return sz;
  }

  /**
   * Builds the chevron of box `w`: an icon child in its right padding, which
   * grows for it. Its own `StateLook` with the button style shows the
   * disabled colour and sinks it with the caption: its vertical padding, which
   * it takes out of the padding of `w`, is the room of the sink.
   */
  void buildArrow(UiSystem ui, Widget w) {
    import std.algorithm.comparison : max, min;

    const ComboBoxArrowStyle arrow = fStyle.arrow;
    const float side = max(arrow.width, arrow.height);
    Size boxSize = w.components.size;
    const float sinkRoom =
      max(0.0f, min(fStyle.button.sinkPx, boxSize.padding.bottom));
    boxSize.padding.right += arrow.gap + side;

    auto icon = new IconComponent();
    icon.style = IconStyle(side, arrow.strokeWidth);
    icon.setIcon(chevronIcon(arrow));
    Widget chevron = WidgetBuilder.make(ui)
      .parent(w)
      .name(w.name ~ "Arrow")
      .fixedWidth(side)
      .paddingVertical(sinkRoom)
      .anchorRight(-(arrow.gap + side))
      .anchorTop(-sinkRoom)
      .anchorBottom(-sinkRoom)
      .text("")
      .component(icon)
      .build();
    auto look = new StateLook();
    look.style = fStyle.button;
    chevron.components.stateLook = look;
    look.reset(chevron);
  }

  PopupMenu buildMenu(UiSystem ui, string menuName, float width) {
    PopupMenuStyle menuStyle = fStyle.menu;
    menuStyle.minWidth = width;
    menuStyle.cursorOffset = PointF(0.0f, 0.0f);
    PopupMenuBuilder mb;
    const ComboBoxModel model = fModel.requireRaw("model() is required");
    foreach (caption; model.items) {
      mb.item(caption, caption, "");
    }
    return mb.name(menuName)
      .style(menuStyle)
      .actionEvent(ui.getEvents().set!ComboBoxEvents().menuAction)
      .closedEvent(nullEventId)
      .build(ui);
  }
}

private:

/// State of one built combobox.
final class ComboBoxEntry {
  @disable this();

  this(
    UiSystem ui,
    Widget widget,
    PopupMenu menu,
    ModelHandle!ComboBoxModel handle
  ) {
    assert(ui !is null);
    assert(widget !is null);
    assert(menu !is null);
    this.ui = ui;
    this.widget = widget;
    this.menu = menu;
    this.handle = handle;
    reader = handle.reader();
  }

  void syncView() {
    if (reader.changed()) {
      ComboBoxWidgetView.syncEntry(this);
    }
  }

  UiSystem ui;
  Widget widget;
  PopupMenu menu;
  ModelHandle!ComboBoxModel handle;
  ModelReader!ComboBoxModel reader;
  EventId changedEvent;
}

/// The chevron of `arrow`, pointing down, in the middle of a square view box.
VectorIcon chevronIcon(in ComboBoxArrowStyle arrow) {
  import std.algorithm.comparison : max;
  import std.format : format;

  const float side = max(arrow.width, arrow.height);
  const float half = arrow.strokeWidth * 0.5f;
  const float left = (side - arrow.width) * 0.5f + half;
  const float right = left + arrow.width - arrow.strokeWidth;
  const float top = (side - arrow.height) * 0.5f + half;
  const float bottom = top + arrow.height - arrow.strokeWidth;
  const string path = format!"M%.3f %.3fL%.3f %.3fL%.3f %.3f"(
    left, top, (left + right) * 0.5f, bottom, right, top
  );
  return VectorIcon("", path, side);
}

/// Button caption: the selected item, empty when out of range.
string captionFromModel(const ComboBoxModel m) {
  return m.selected < m.items.length ? m.items[m.selected] : "";
}

version (unittest) {
  import yguilib.controls.ui_layers : createPopupMenuLayer;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.layout_comp : Anchor, Dimension;
  import yguilib.window : Window;

  /// Combobox `[".mp4", ".webm"]` with its pushed controller.
  final class ComboFixture {
    UiSystemImpl ui;
    ComboBoxWidgetViewController ctrl;
    ModelTracker!ComboBoxModel tracker;
    Widget root;
    Widget box;
    PopupMenu menu;

    /// `window` is allowed to be null (headless).
    this(Window window) {
      ui = new UiSystemImpl(window);
      ctrl = registerComboBox(ui);
      ui.pushController(ctrl);
      root = ui.makeWidget();
      root.rect = RectF(0, 0, 400, 300);
      createPopupMenuLayer(ui, root);
      auto m = new ComboBoxModel();
      m.items = [".mp4", ".webm"];
      tracker = ModelTracker!ComboBoxModel(m);
      ComboBoxBuilder b;
      box = b.name("box")
        .tracker(tracker)
        .build(ui, root, RectF(10, 20, 90, 28));
      menu = findWidgetView!ComboBoxWidgetView(ui, comboBoxWidgetViewName)
        .findMenu(box);
      ui.takeQueuedForTest();
    }

    void press() {
      const id = ui.getEvents().set!ComboBoxEvents().press;
      ctrl.handleEvent(
        ViewAppEventBuilder(id).widget(box).viewWidget(box).build()
      );
    }

    void key(Keycode kc, Scancode sc) {
      menu.handleCapturedInput(AppEvent.keyEvent(
        AppEvent.Kind.keyDown,
        AppEvent.KeyData(1, kc, sc, Keymod.none, false)
      ));
    }

    /// Delivers queued events to the controller; returns the changed ones.
    AppEvent[] pump() {
      const changed = ui.getEvents().set!ComboBoxEvents().changed.id;
      AppEvent[] result;
      foreach (ev; ui.takeQueuedForTest()) {
        if (ev.getView().id == changed) {
          result ~= ev;
        } else {
          ctrl.handleEvent(ev);
        }
      }
      foreach (ev; ui.takeQueuedForTest()) {
        if (ev.getView().id == changed) {
          result ~= ev;
        }
      }
      return result;
    }
  }
}

// Build: names, caption and view wiring.
unittest {
  auto f = new ComboFixture(null);
  assert(f.box.name == "box");
  assert(f.box.components.pressAction.yieldsEnter);
  assert(f.box.components.focus !is null);
  assert(f.box.components.textLabel.caption == ".mp4");
  assert(f.menu !is null && !f.menu.isOpen());
  assert(f.menu.getRootWidget().name == "boxMenu");
  assert(f.menu.getItemCount() == 2);
}

// Open highlights the selection; Down + Enter commits and sends `changed`;
// reselecting and Esc send nothing.
unittest {
  auto f = new ComboFixture(null);
  f.press();
  assert(f.menu.isOpen() && f.menu.getHighlighted().get == 0);
  f.key(Keycode.down, Scancode.down);
  f.key(Keycode.return_, Scancode.return_);
  AppEvent[] changed = f.pump();
  assert(!f.menu.isOpen());
  assert(f.tracker.getModel().selected == 1);
  assert(f.box.components.textLabel.caption == ".webm");
  assert(changed.length == 1);
  assert(changed[0].getView().viewWidget is f.box);
  assert(changed[0].getView().payload.get!ComboBoxSelection().index == 1);

  f.press();
  assert(f.menu.getHighlighted().get == 1);
  f.key(Keycode.return_, Scancode.return_);
  assert(f.pump().length == 0);

  f.press();
  f.key(Keycode.escape, Scancode.escape);
  assert(!f.menu.isOpen() && f.pump().length == 0);
}

// Disabled does not open; external model changes update the caption.
unittest {
  auto f = new ComboFixture(null);
  f.box.inputEnabled = false;
  f.press();
  assert(!f.menu.isOpen());

  auto edit = f.tracker.edit();
  edit.selected = 1;
  f.tracker.commit(edit);
  findWidgetView!ComboBoxWidgetView(f.ui, comboBoxWidgetViewName).update();
  assert(f.box.components.textLabel.caption == ".webm");
}

// `closeComboBoxMenu` closes; releasing the box releases its open menu.
unittest {
  auto f = new ComboFixture(null);
  f.press();
  closeComboBoxMenu(f.ui, f.box);
  assert(!f.menu.isOpen());

  f.press();
  Widget panel = f.menu.getRootWidget();
  f.ui.releaseWidget(f.box);
  assert(panel.getReleased());
  assert(f.ui.getActiveControllerOrNull() is f.ctrl);
}

// ComboBoxBuilder fluent sizing overrides
unittest {
  auto f = new ComboFixture(null);
  ComboBoxBuilder fb;
  Widget fw = fb
    .name("fracCombo")
    .tracker(f.tracker)
    .sizing(SizeOptions().withFractionWidth(1.0f))
    .build(f.ui, null, RectF(0, 0, 120, 28));
  assert(fw.components.size !is null);
  assert(fw.components.size.width == Dimension(1.0f, SizingMode.fraction));
  assert(fw.components.size.height == Dimension(28.0f, SizingMode.fixed));

  // An auto width takes the rect width as its default minimum.
  ComboBoxBuilder ab;
  Widget aw = ab.tracker(f.tracker)
    .sizing(SizeOptions().withAutoWidth())
    .build(f.ui, null, RectF(0, 0, 120, 28));
  assert(aw.name == "comboBox");
  assert(aw.components.size.width.mode == SizingMode.auto_);
  assert(aw.components.size.minWidth == 120.0f);
  ComboBoxBuilder mb;
  Widget mw = mb.tracker(f.tracker)
    .sizing(SizeOptions().withAutoWidth().withMinWidth(40.0f))
    .build(f.ui, null, RectF(0, 0, 120, 28));
  assert(mw.components.size.minWidth == 40.0f);
}

// ComboBoxBuilder control options
unittest {
  auto f = new ComboFixture(null);
  auto anchor = new Anchor();
  ComboBoxBuilder b;
  Widget w = b.name("optCombo")
    .tracker(f.tracker)
    .options(ControlOptions()
      .withVisible(false)
      .withFocusable(false)
      .withAnchor(anchor)
      .withTooltipText("Container"))
    .build(f.ui, f.root, RectF(0, 0, 120, 28));
  assert(!w.visible && w.components.focus is null);
  assert(w.components.anchor is anchor);
  assert(w.components.tooltip.text == "Container");
  assert(f.box.visible && f.box.components.tooltip is null);
}

version (unittest) {
  /// `ComboFixture` laid out in the window of a `GlTestWindow`.
  final class ComboWindowFixture {
    ComboFixture f;
    Window window;

    this(Window window) {
      assert(window !is null);
      this.window = window;
      f = new ComboFixture(window);
      window.rootWidget = f.root;
      frame();
    }

    void frame() {
      f.ui.getSystemPipeline().updateAndRender(window);
    }

    void setItems(string[] items) {
      auto edit = f.tracker.edit();
      edit.items = items;
      f.tracker.commit(edit);
      findWidgetView!ComboBoxWidgetView(
        f.ui, comboBoxWidgetViewName
      ).update();
      frame();
    }

    void select(size_t index) {
      auto edit = f.tracker.edit();
      edit.selected = index;
      f.tracker.commit(edit);
      findWidgetView!ComboBoxWidgetView(
        f.ui, comboBoxWidgetViewName
      ).update();
      frame();
    }
  }
}

// An auto-width box fits the widest item beside the chevron: selecting another
// item keeps the width, new items change it.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow;
  import yguilib.widgets.internal.layout_content_size : widestCaption;

  auto gw = GlTestWindow("test_combobox_auto_width");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  auto screen = new ComboWindowFixture(gw.getWindow());
  auto f = screen.f;
  ComboBoxBuilder b;
  Widget w = b.name("autoBox")
    .tracker(f.tracker)
    .sizing(SizeOptions().withAutoWidth())
    .build(f.ui, f.root, RectF(10, 100, 20, 28));

  float widthFromItems(string[] items) {
    const auto size = w.components.size;
    const float text = widestCaption(
      w.components.textLabel, gw.getRenderer(), items, 0.0f
    );
    assert(text > 0.0f);
    // The border is 1 wide on each side.
    return text + size.padding.left + size.padding.right + 2.0f;
  }

  const ComboBoxArrowStyle arrow;
  assert(w.components.size.padding.right
    == w.components.size.padding.left + arrow.gap + arrow.width);
  screen.setItems(["a", "a much longer item"]);
  const float width = w.rect.width;
  assert(width == widthFromItems(["a much longer item"]));
  screen.select(1);
  assert(w.components.textLabel.caption == "a much longer item");
  assert(w.rect.width == width);
  screen.select(0);
  assert(w.rect.width == width);

  screen.setItems(["a", "an even longer item than before"]);
  assert(w.rect.width == widthFromItems(["an even longer item than before"]));
  assert(w.rect.width > width);
}

// The chevron is stroked in the caption colour in the right padding, pointing
// down; it is disabled and enabled with the box or an ancestor.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, near;
  import yguilib.render.render_types : ColorF;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.internal.widget_painter : WidgetPainterSystem;

  auto gw = GlTestWindow("test_combobox_chevron");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  auto screen = new ComboWindowFixture(gw.getWindow());
  auto f = screen.f;
  ComboBoxStyle style;
  style.arrow = ComboBoxArrowStyle(20, 12, 4, 8);
  ComboBoxBuilder b;
  Widget w = b.name("bigBox")
    .tracker(f.tracker)
    .style(style)
    .build(f.ui, f.root, RectF(10, 100, 140, 40));
  screen.frame();
  Widget chevron = w.getChildren()[0];
  assert(chevron.name == "bigBoxArrow" && !chevron.handleInput);

  auto r = gw.getRenderer();
  r.clearFrame(ColorF(0, 0, 0, 1));
  auto collector = new VisibleWidgetsCollector;
  auto widgets = collector.collectVisibleWithViewport(w, 320, 240, false);
  auto painter = new WidgetPainterSystem;
  painter.drawTree(widgets, r);
  r.flush();

  // The chevron spans x 117..133, y 116..124.
  assert(near(125, 123, 0, 0, 0, 16)); // tip
  assert(near(118, 117, 0, 0, 0, 16)); // left end
  assert(near(132, 117, 0, 0, 0, 16)); // right end
  assert(near(125, 116, 250, 251, 252, 8));  // open top
  assert(near(117, 124, 250, 251, 252, 8));  // below the left arm

  const normal = style.button.normal.text;
  const disabled = style.button.disabled.text;
  assert(chevron.components.textLabel.color == normal);
  foreach (Widget off; [w, f.root]) {
    off.inputEnabled = false;
    off.update(WidgetUpdateScope.visuals);
    screen.frame();
    assert(chevron.components.textLabel.color == disabled);
    off.inputEnabled = true;
    off.update(WidgetUpdateScope.visuals);
    screen.frame();
    assert(chevron.components.textLabel.color == normal);
  }
}

// Committing ComboBoxModel updates caption and menu items via ModelStore
// without calling updateView().
unittest {
  import yguilib.uisystem : runQueuedEvents;

  auto f = new ComboFixture(null);
  auto handle = ModelHandle!ComboBoxModel(f.tracker.getSharedModel());
  handle.mutate((ComboBoxModel m) {
    m.items = [".mkv", ".avi", ".mov"];
    m.selected = 2;
  });
  runQueuedEvents(f.ui);
  assert(f.box.components.textLabel.caption == ".mov");
  assert(f.menu.getItemCount() == 3);
}
