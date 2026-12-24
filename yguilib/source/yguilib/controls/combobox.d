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
 */
module yguilib.controls.combobox;

import std.typecons : Nullable;
import yguilib.controller : HandleResult;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.internal.common : EventChoice, emitViewPayloadEvent,
  orDefault, registerWidgetViewPair;
import yguilib.controls.internal.composite_view : findEntry, findOwningView,
  resolveBuilderRegistry;
import yguilib.controls.popup_menu : MenuItem, PopupMenu, PopupMenuBuilder,
  PopupMenuItem;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, nullEventId;
import yguilib.events.payload : ViewEventDef;
import yguilib.internal.common : absOriginOf;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.render.render_types : PointF, RectF;
import yguilib.style : ComboBoxStyle, PopupMenuStyle;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.combobox_comp : ComboBoxComponent;
import yguilib.widgets.layout_comp : Dimension, FluentBuilderSizing, Size,
  SizingMode;
import yguilib.widgets.widget : isEffectivelyEnabled, ViewComponent, Widget,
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

  override bool update() {
    bool changed = false;
    foreach (e; entries) {
      if (e.tracker.update()) {
        syncEntry(e);
        changed = true;
      }
    }
    return changed;
  }

private:
  ComboBoxEntry[Widget] entries;

  void addEntry(ComboBoxEntry e) {
    registerViewWidget(e.widget);
    entries[e.widget] = e;
    e.tracker.update();
    syncEntry(e);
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
    const ComboBoxModel m = e.tracker.getModel();
    PopupMenuItem[] items;
    items.reserve(m.items.length);
    foreach (caption; m.items) {
      items ~= PopupMenuItem.item(caption, caption, "");
    }
    e.menu.items(items);
    const string caption = captionFromModel(m);
    auto combo = e.widget.components.comboBox;
    if (e.widget.components.textLabel.caption != caption
        || combo.captions != m.items) {
      combo.captions = m.items.dup;
      e.widget.components.textLabel.caption = caption;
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
    const ComboBoxModel m = e.tracker.getModel();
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
    return HandleResult.consumedUpdate();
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
    const ComboBoxModel m = e.tracker.getModel();
    if (!isEffectivelyEnabled(e.widget) || index >= m.items.length
        || index == m.selected) {
      return HandleResult.consumed();
    }
    auto edit = e.tracker.edit();
    edit.selected = index;
    e.tracker.commit(edit);
    // `commit` marks the version as seen by this tracker: sync here.
    ComboBoxWidgetView.syncEntry(e);
    emitViewPayloadEvent(
      getUiSystem(), e.changedEvent, e.widget, ComboBoxSelection(index)
    );
    return HandleResult.consumedUpdate();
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
    fName = widgetName;
    return this;
  }

  /// Sizes the width to the widest item (the `build` rect width is the
  /// minimum) instead of fixing it.
  ref ComboBoxBuilder autoWidth() return {
    fAutoWidth = true;
    fSizeSpec.setAutoWidth();
    return this;
  }

  mixin FluentBuilderSizing!ComboBoxBuilder;

  /// Sets the visual style.
  ref ComboBoxBuilder style(in ComboBoxStyle s) return {
    fStyle = s;
    return this;
  }

  /// Sets the tracked model (a new tracker sharing `t`'s model).
  ref ComboBoxBuilder tracker(ref ModelTracker!ComboBoxModel t) return {
    fTracker = ModelTracker!ComboBoxModel.from(t);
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
    assert(!fTracker.isNull, "tracker() is required");
    assert(rect.width > 0.0f && rect.height > 0.0f, "rect must have a size");
    const ev = ui.getEvents().set!ComboBoxEvents();
    const string rootName = orDefault(fName, "comboBox");
    ButtonBuilder bb;
    Widget w = bb.name(rootName)
      .style(fStyle.button)
      .text(captionFromModel(fTracker.get.getModel()))
      .size(sizeFor(rect))
      .action(ev.pressInternal)
      .build(ui, parent, rect);
    auto viewComp = new ViewComponent();
    viewComp.widgetViewName = comboBoxWidgetViewName;
    viewComp.renameIds.set(ev.pressInternal, ev.press);
    w.components.view = viewComp;
    w.components.comboBox = new ComboBoxComponent();
    w.components.comboBox.captions = fTracker.get.getModel().items.dup;
    w.components.comboBox.arrow = fStyle.arrow;
    w.update(WidgetUpdateScope.parentView);

    PopupMenu menu = buildMenu(ui, rootName ~ "Menu", rect.width);
    UiRegistry reg = resolveBuilderRegistry(ui, fRegistry);
    if (auto view = findWidgetView!ComboBoxWidgetView(
      reg, comboBoxWidgetViewName
    )) {
      auto e = new ComboBoxEntry(ui, w, menu, fTracker.get);
      e.changedEvent = fChanged.resolve(ui.getEvents(), ev.changed.id);
      view.addEntry(e);
    }
    return w;
  }

private:
  ComboBoxStyle fStyle;
  Nullable!(ModelTracker!ComboBoxModel) fTracker;
  string fName;
  EventChoice fChanged;
  UiRegistry fRegistry;
  bool fAutoWidth;

  Size sizeFor(RectF rect) {
    const Dimension defW = fAutoWidth
      ? Dimension(0.0f, SizingMode.auto_)
      : Dimension(rect.width, SizingMode.fixed);
    Size sz = fSizeSpec.resolve(defW, Dimension(rect.height, SizingMode.fixed));
    if (fAutoWidth && !fSizeSpec.hasCustomSize() && !fSizeSpec.hasMinWidth()) {
      sz.minWidth = rect.width;
    }
    return sz;
  }

  PopupMenu buildMenu(UiSystem ui, string menuName, float width) {
    PopupMenuStyle menuStyle = fStyle.menu;
    menuStyle.minWidth = width;
    menuStyle.cursorOffset = PointF(0.0f, 0.0f);
    PopupMenuBuilder mb;
    foreach (caption; fTracker.get.getModel().items) {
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
    ref ModelTracker!ComboBoxModel source
  ) {
    assert(ui !is null);
    assert(widget !is null);
    assert(menu !is null);
    this.ui = ui;
    this.widget = widget;
    this.menu = menu;
    tracker = ModelTracker!ComboBoxModel.from(source);
  }

  UiSystem ui;
  Widget widget;
  PopupMenu menu;
  ModelTracker!ComboBoxModel tracker;
  EventId changedEvent;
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

  /// Headless combobox `[".mp4", ".webm"]` with its pushed controller.
  final class ComboFixture {
    UiSystemImpl ui;
    ComboBoxWidgetViewController ctrl;
    ModelTracker!ComboBoxModel tracker;
    Widget root;
    Widget box;
    PopupMenu menu;

    this() {
      ui = new UiSystemImpl(null);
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
  auto f = new ComboFixture();
  assert(f.box.name == "box");
  assert(f.box.components.pressAction !is null);
  assert(f.box.components.focus !is null);
  assert(f.box.components.textLabel.caption == ".mp4");
  assert(f.menu !is null && !f.menu.isOpen());
  assert(f.menu.getRootWidget().name == "boxMenu");
  assert(f.menu.getItemCount() == 2);
}

// Open highlights the selection; Down + Enter commits and sends `changed`;
// reselecting and Esc send nothing.
unittest {
  auto f = new ComboFixture();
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
  auto f = new ComboFixture();
  f.box.inputEnabled = false;
  f.press();
  assert(!f.menu.isOpen());

  auto edit = f.tracker.edit();
  edit.selected = 1;
  f.tracker.commit(edit);
  assert(f.ctrl.updateView());
  assert(f.box.components.textLabel.caption == ".webm");
}

// `closeComboBoxMenu` closes; releasing the box releases its open menu.
unittest {
  auto f = new ComboFixture();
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
  auto f = new ComboFixture();
  ComboBoxBuilder fb;
  Widget fw = fb
    .name("fracCombo")
    .tracker(f.tracker)
    .fractionWidth(1.0f)
    .build(f.ui, null, RectF(0, 0, 120, 28));
  assert(fw.components.size !is null);
  assert(fw.components.size.width == Dimension(1.0f, SizingMode.fraction));
  assert(fw.components.size.height == Dimension(28.0f, SizingMode.fixed));
}

// An auto-width box reserves room for the chevron beside the widest item.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow;
  import yguilib.widgets.internal.layout_content_size : calcContentSize,
    widestCaption;

  auto f = new ComboFixture();
  auto gw = GlTestWindow("test_combobox_auto_width");
  scope(exit) gw.destroy();
  auto r = gw.getRenderer();
  ComboBoxBuilder b;
  Widget w = b.name("autoBox")
    .tracker(f.tracker)
    .autoWidth()
    .build(f.ui, null, RectF(0, 0, 20, 28));
  const auto combo = w.components.comboBox;
  const float text = widestCaption(
    w.components.textLabel, r, combo.captions, 0.0f
  );
  const PointF size = calcContentSize(w, r);
  assert(text > 0.0f);
  assert(size.x == text + combo.arrow.gap + combo.arrow.width);
  assert(size.y >= combo.arrow.height);
}
