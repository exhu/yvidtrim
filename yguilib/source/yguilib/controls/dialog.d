/**
 * dialog.d - Modal dialog stack on the shared dialog layer
 * (`UiSystem.dialogLayer()`, built with `createDialogLayer` from
 * `yguilib.controls.ui_layers`) and reusable dialog parts: card, header with
 * a Close button, and a scrollable text dialog.
 *
 * Only one dialog is visible at a time: showing a dialog hides the current
 * top one, closing the top one shows the previous one again.
 *
 * While a dialog is shown, input events skip controllers that do not opt
 * in (`Controller.inputUnderModal`), and Esc becomes a `dialogCancelEvent`
 * (`yguilib.widget.dialog_layer_comp`) view event from the top dialog; its
 * owner decides whether to close it.
 *
 * ```
 * dialogLayer (backdrop, visible while the stack is non-empty)
 *  +-- card A (hidden: below the top)
 *  +-- card B (visible: top of the stack)
 * ```
 */
module yguilib.controls.dialog;

import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.common : orDefault;
import yguilib.controls.scrollable_textbox : ScrollableTextBoxBuilder,
  ScrollableTextBoxModel;
import yguilib.events.event_id : EventId, EventRegistry, nullEventId;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.dialog_layer_comp : DialogLayerComponent;
import yguilib.widget.drawing_components : BoxShadow;
import yguilib.widget.internal.dialog_layer_system : syncDialogLayer;

/// Temporary old name of `DialogEvents.close` (alias; removed with the
/// string names).
enum defaultDialogCloseEvent = "dialogClose";

/// Event set of the dialog controls (prefix `"yguilib.dialog"`), registered
/// by `registerControlEvents`. The Esc cancel event is
/// `DialogLayerEvents.cancel` (registered by `DialogLayerSystem`).
struct DialogEvents {
  /// Default view event emitted by a dialog header Close button.
  EventId close;
}

/// Registers `DialogEvents` in `registry` and the temporary alias of the
/// old string constant (removed with the string names).
void registerDialogEvents(EventRegistry registry) {
  const ev = registry.registerSet!DialogEvents("yguilib.dialog");
  registry.registerAlias(defaultDialogCloseEvent, ev.close);
}

/// Inner padding of a dialog card on every side.
enum float dialogCardPadding = 16.0f;

/// Gap between the children of a dialog card (header, body, ...).
enum float dialogCardGap = 10.0f;

/// Corner radius of a dialog card background.
enum float dialogCardRadius = 8.0f;

/// Height of a dialog header row.
enum float dialogHeaderHeight = 30.0f;

/// Default dialog card background colour.
enum ColorF defaultDialogCardBg = ColorF(0.11f, 0.13f, 0.17f, 0.98f);

/// Default dialog card border colour.
enum ColorF defaultDialogCardBorder = ColorF(0.32f, 0.38f, 0.48f, 1.0f);

/// Default dialog card drop shadow (right-bottom).
enum BoxShadow defaultDialogCardShadow = BoxShadow(
  PointF(4.0f, 6.0f), 16.0f, ColorF(0, 0, 0, 0.5f)
);

/// Default dialog header title colour.
enum ColorF defaultDialogTitleColor = ColorF(0.95f, 0.97f, 1.0f, 1.0f);

/**
 * Shows `dialog` as the only visible dialog: hides the current top dialog,
 * pushes `dialog` on the stack (moving it to the top if already stacked),
 * shows it and shows the dialog layer. `dialog` must be a direct child of
 * `ui.dialogLayer()`, which must exist (see `createDialogLayer`). Visibility
 * changes call `update(WidgetUpdateScope.layout)`.
 *
 * UX note: since only one dialog is visible at a time, a nested dialog hides
 * the dialog that opened it, so it must restate that context in its title
 * or text, e.g. "Select file name to store the exported video as..."
 * instead of "Select file...".
 */
void showDialog(UiSystem ui, Widget dialog) {
  assert(dialog !is null, "dialog must not be null");
  Widget layer = requireDialogLayer(ui);
  assert(!dialog.released, "dialog must not be released");
  assert(dialog.parent is layer, "dialog must be a child of the dialog layer");
  auto comp = layer.components.dialogLayer;
  comp.push(dialog);
  syncDialogLayer(layer, comp, null);
}

/**
 * Closes `dialog` (top or not): removes it from the stack and hides it,
 * shows the new top dialog, and hides the dialog layer when the stack
 * becomes empty. A dialog that is not open is left unchanged. The dialog
 * layer must exist.
 */
void closeDialog(UiSystem ui, Widget dialog) {
  assert(dialog !is null, "dialog must not be null");
  Widget layer = requireDialogLayer(ui);
  auto comp = layer.components.dialogLayer;
  if (!comp.remove(dialog)) {
    return;
  }
  syncDialogLayer(layer, comp, null);
}

/// Closes every open dialog and hides the dialog layer. The dialog layer
/// must exist.
void closeAllDialogs(UiSystem ui) {
  Widget layer = requireDialogLayer(ui);
  auto comp = layer.components.dialogLayer;
  comp.clear();
  syncDialogLayer(layer, comp, null);
}

/// Returns the visible (top) dialog, or null when no dialog is open or no
/// dialog layer exists.
Widget activeDialog(UiSystem ui) {
  auto comp = dialogStackOf(ui);
  return comp is null ? null : comp.top();
}

/// Returns true if `dialog` is on the dialog stack (visible or hidden below
/// the top one); false when no dialog layer exists.
bool isDialogOpen(UiSystem ui, const Widget dialog) {
  assert(dialog !is null, "dialog must not be null");
  auto comp = dialogStackOf(ui);
  return comp !is null && comp.contains(dialog);
}

/**
 * Fluent builder for a dialog card: a fixed-size column flex container
 * (padding `dialogCardPadding`, gap `dialogCardGap`, children stretched)
 * with a rounded background (radius `dialogCardRadius`) and a 1px border.
 * It consumes clicks (`handleInput`) so they do not reach the layer
 * backdrop, and it is hidden until shown with `showDialog`.
 */
struct DialogCardBuilder {
  /// Sets the card widget name (default `"dialogCard"`).
  ref DialogCardBuilder name(string cardName) return {
    widgetName = cardName;
    return this;
  }

  /// Sets the fixed card size (default 480 x 320).
  ref DialogCardBuilder size(float width, float height) return {
    cardWidth = width;
    cardHeight = height;
    return this;
  }

  /// Sets the background colour.
  ref DialogCardBuilder bgColor(ColorF color) return {
    bg = color;
    return this;
  }

  /// Sets the border colour.
  ref DialogCardBuilder borderColor(ColorF color) return {
    border = color;
    return this;
  }

  /// Sets the drop shadow (colour alpha 0 disables it).
  ref DialogCardBuilder shadow(in BoxShadow boxShadow) return {
    cardShadow = boxShadow;
    return this;
  }

  /// Builds the hidden card under `parent` (normally `ui.dialogLayer()`;
  /// allowed to be null in tests).
  Widget build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    return WidgetBuilder.make(ui)
      .parent(parent)
      .name(orDefault(widgetName, "dialogCard"))
      .rect(RectF(0, 0, cardWidth, cardHeight))
      .visible(false)
      .fixedSize(cardWidth, cardHeight)
      .paddingAll(dialogCardPadding)
      .flexColumn()
      .gap(dialogCardGap)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.stretch)
      .roundBg(bg)
      .bgRadius(dialogCardRadius)
      .border(border)
      .borderWidth(1.0f)
      .boxShadow(cardShadow.offset, cardShadow.blur, cardShadow.color)
      .handleInput(true)
      .build();
  }

private:
  import yguilib.widget.layout_components : AlignItems, JustifyContent;

  string widgetName = null;
  float cardWidth = 480.0f;
  float cardHeight = 320.0f;
  ColorF bg = defaultDialogCardBg;
  ColorF border = defaultDialogCardBorder;
  BoxShadow cardShadow = defaultDialogCardShadow;
}

/**
 * Fluent builder for a dialog header row (height `dialogHeaderHeight`): a
 * left-aligned title label (named `<name>Title`) and a Close button
 * emitting a view event.
 */
struct DialogHeaderBuilder {
  /// Sets the header widget name (default `"dialogHeader"`).
  ref DialogHeaderBuilder name(string headerName) return {
    widgetName = headerName;
    return this;
  }

  /// Sets the title text.
  ref DialogHeaderBuilder title(string titleText) return {
    fTitle = titleText;
    return this;
  }

  /// Sets the Close button widget name (default `<name>CloseBtn`).
  ref DialogHeaderBuilder closeButtonName(string buttonName) return {
    closeName = buttonName;
    return this;
  }

  /// Sets the view event emitted by the Close button (default
  /// `DialogEvents.close`); null builds no Close button.
  ref DialogHeaderBuilder closeEvent(EventId id) return {
    fCloseCustom = true;
    fCloseEvent = id;
    fCloseName = null;
    return this;
  }

  /// Temporary string form of `closeEvent` (removed with the string names):
  /// the name must be registered when built; empty builds no Close button.
  ref DialogHeaderBuilder closeEvent(string eventName) return {
    fCloseCustom = true;
    fCloseEvent = nullEventId;
    fCloseName = eventName;
    return this;
  }

  /// Builds the header under `card` (a dialog card) and returns it.
  Widget build(UiSystem ui, Widget card) {
    import yguilib.widget.drawing_components : TextLabel;
    import yguilib.widget.layout_components : AlignItems, JustifyContent;

    assert(ui !is null, "ui must not be null");
    assert(card !is null, "card must not be null");
    const string headerName = orDefault(widgetName, "dialogHeader");
    auto header = WidgetBuilder.make(ui)
      .parent(card)
      .name(headerName)
      .rect(RectF(0, 0, innerWidthOf(card), dialogHeaderHeight))
      .fractionWidth(1.0f)
      .fixedHeight(dialogHeaderHeight)
      .flexRow()
      .gap(12.0f)
      .justify(JustifyContent.spaceBetween)
      .alignItems(AlignItems.center)
      .build();

    WidgetBuilder.make(ui)
      .parent(header)
      .name(headerName ~ "Title")
      .rect(RectF(0, 0, innerWidthOf(card), 24.0f))
      .fractionWidth(1.0f)
      .minWidth(1.0f)
      .autoHeight()
      .text(fTitle)
      .textColor(defaultDialogTitleColor)
      .fontSize(16.0f)
      .textAlign(TextLabel.Alignment.left)
      .build();

    const EventId closeId = fCloseCustom
      ? ui.events().resolveId(fCloseEvent, fCloseName, nullEventId)
      : ui.events().set!DialogEvents().close;
    if (!closeId.isNull) {
      ButtonBuilder btn;
      btn.name(orDefault(closeName, headerName ~ "CloseBtn"))
        .text("Close")
        .fixedSize(76.0f, 28.0f)
        .radius(4.0f)
        .padding(4.0f, 10.0f)
        .fontSize(12.5f)
        .action(closeId)
        .build(ui, header, RectF(0, 0, 76, 28));
    }
    return header;
  }

private:
  string widgetName = null;
  string fTitle = "";
  string closeName = null;
  bool fCloseCustom;
  EventId fCloseEvent;
  string fCloseName;
}

/// Widgets of a dialog built by `TextDialogBuilder`.
struct TextDialogWidgets {
  /// Dialog card (the widget to pass to `showDialog`).
  Widget card;
  /// Header row (title and Close button).
  Widget header;
  /// Scrollable text box filling the rest of the card.
  Widget textBox;
}

/**
 * Fluent builder for a text dialog: a dialog card with a header (title and
 * Close button) and a read-only `ScrollableTextBox` filling the remaining
 * space. Widgets are named from a prefix: `<prefix>Card`, `<prefix>Header`,
 * `<prefix>CloseBtn` and `<prefix>TextBox`.
 */
struct TextDialogBuilder {
  /// Sets the widget name prefix (default `"textDialog"`).
  ref TextDialogBuilder namePrefix(string prefix) return {
    fPrefix = prefix;
    return this;
  }

  /// Sets the header title text.
  ref TextDialogBuilder title(string titleText) return {
    fTitle = titleText;
    return this;
  }

  /// Sets the fixed card size (default 640 x 480).
  ref TextDialogBuilder size(float width, float height) return {
    cardWidth = width;
    cardHeight = height;
    return this;
  }

  /// Sets the Close button view event (default `DialogEvents.close`); null
  /// builds no Close button.
  ref TextDialogBuilder closeEvent(EventId id) return {
    fCloseCustom = true;
    fCloseEvent = id;
    fCloseName = null;
    return this;
  }

  /// Temporary string form of `closeEvent` (removed with the string names):
  /// the name must be registered when built; empty builds no Close button.
  ref TextDialogBuilder closeEvent(string eventName) return {
    fCloseCustom = true;
    fCloseEvent = nullEventId;
    fCloseName = eventName;
    return this;
  }

  /// Sets the initial text when no model tracker is bound.
  ref TextDialogBuilder text(string initialText) return {
    textBoxBuilder.text(initialText);
    return this;
  }

  /// Binds the text box to an existing tracked model.
  ref TextDialogBuilder modelTracker(
    ref ModelTracker!ScrollableTextBoxModel tracker
  ) return {
    textBoxBuilder.modelTracker(tracker);
    return this;
  }

  /// Builds the hidden dialog under `parent` (normally `ui.dialogLayer()`;
  /// allowed to be null in tests).
  TextDialogWidgets build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    const string prefix = orDefault(fPrefix, "textDialog");
    TextDialogWidgets dw;
    DialogCardBuilder cb;
    dw.card = cb.name(prefix ~ "Card")
      .size(cardWidth, cardHeight)
      .build(ui, parent);
    DialogHeaderBuilder hb;
    hb.name(prefix ~ "Header")
      .title(fTitle)
      .closeButtonName(prefix ~ "CloseBtn");
    if (fCloseCustom && fCloseName !is null) {
      hb.closeEvent(fCloseName);
    } else if (fCloseCustom) {
      hb.closeEvent(fCloseEvent);
    }
    dw.header = hb.build(ui, dw.card);
    const float pad = 2.0f * dialogCardPadding;
    const float bodyHeight = cardHeight - pad - dialogHeaderHeight -
      dialogCardGap;
    dw.textBox = textBoxBuilder
      .name(prefix ~ "TextBox")
      .event("")
      .build(ui, dw.card, RectF(0, 0, cardWidth - pad, bodyHeight), ui);
    attachFlexFillSize(dw.textBox);
    return dw;
  }

private:
  string fPrefix = null;
  string fTitle = "";
  bool fCloseCustom;
  EventId fCloseEvent;
  string fCloseName;
  float cardWidth = 640.0f;
  float cardHeight = 480.0f;
  ScrollableTextBoxBuilder textBoxBuilder;
}

/**
 * Makes `w` fill its flex parent: fraction width and height 1.0 with a 1px
 * minimum, so it takes the space left by its siblings. Replaces any `Size`
 * component and requests a layout update.
 */
void attachFlexFillSize(Widget w) {
  import yguilib.widget.layout_components : Dimension, Size, SizingMode;

  assert(w !is null, "w must not be null");
  auto sz = new Size();
  sz.width = Dimension(1.0f, SizingMode.fraction);
  sz.height = Dimension(1.0f, SizingMode.fraction);
  sz.minWidth = 1.0f;
  sz.minHeight = 1.0f;
  w.components.size = sz;
  w.update(WidgetUpdateScope.layout);
}

private:

/// Returns the dialog layer (asserting it exists and has a dialog stack).
Widget requireDialogLayer(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  Widget layer = ui.dialogLayer();
  assert(layer !is null, "dialog layer must exist (see createDialogLayer)");
  assert(layer.components.dialogLayer !is null,
    "dialog layer lacks DialogLayerComponent");
  assert(layer.components.switcher !is null,
    "dialog layer lacks SwitcherComponent");
  return layer;
}

/// Returns the dialog stack, or null when no dialog layer exists.
DialogLayerComponent dialogStackOf(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  Widget layer = ui.dialogLayer();
  return layer is null ? null : layer.components.dialogLayer;
}

/// Returns the content width of `card` (its width minus the card padding).
float innerWidthOf(const Widget card) {
  import std.algorithm.comparison : max;

  return max(0.0f, card.rect.width - 2.0f * dialogCardPadding);
}

////// TESTS /////

version (unittest) {
  import yguilib.controls.ui_layers : createDialogLayer;
  import yguilib.uisystem : makeHeadlessUiSystem;

  struct DialogHarness {
    UiSystem ui;
    Widget root;
    Widget layer;
    Widget a;
    Widget b;
    Widget c;
  }

  Widget makeTestCard(UiSystem ui, Widget layer, string cardName) {
    DialogCardBuilder cb;
    return cb.name(cardName).size(200.0f, 100.0f).build(ui, layer);
  }

  DialogHarness makeHarness() {
    DialogHarness h;
    h.ui = makeHeadlessUiSystem();
    h.root = WidgetBuilder.make(h.ui)
      .name("root")
      .rect(RectF(0, 0, 640, 480))
      .build();
    h.layer = createDialogLayer(h.ui, h.root);
    h.a = makeTestCard(h.ui, h.layer, "a");
    h.b = makeTestCard(h.ui, h.layer, "b");
    h.c = makeTestCard(h.ui, h.layer, "c");
    return h;
  }

  /// Asserts which of a, b, c is visible (`expected` is null for none).
  void assertOnlyVisible(ref DialogHarness h, Widget expected) {
    foreach (d; [h.a, h.b, h.c]) {
      if (!d.released) {
        assert(d.visible == (d is expected));
      }
    }
    assert(h.layer.visible == (expected !is null));
    assert(activeDialog(h.ui) is expected);
  }
}

// Show A, show B (A hidden), close B (A shown), close A (layer hidden).
unittest {
  auto h = makeHarness();
  assertOnlyVisible(h, null);
  assert(!isDialogOpen(h.ui, h.a));

  showDialog(h.ui, h.a);
  assertOnlyVisible(h, h.a);
  assert(isDialogOpen(h.ui, h.a));

  showDialog(h.ui, h.b);
  assertOnlyVisible(h, h.b);
  assert(isDialogOpen(h.ui, h.a) && isDialogOpen(h.ui, h.b));

  closeDialog(h.ui, h.b);
  assertOnlyVisible(h, h.a);
  assert(!isDialogOpen(h.ui, h.b));

  closeDialog(h.ui, h.a);
  assertOnlyVisible(h, null);
  assert(!isDialogOpen(h.ui, h.a));

  // Closing a dialog that is not open changes nothing.
  closeDialog(h.ui, h.a);
  assertOnlyVisible(h, null);
}

// Closing a non-top dialog keeps the top; re-showing moves it to the top.
unittest {
  auto h = makeHarness();
  showDialog(h.ui, h.a);
  showDialog(h.ui, h.b);
  showDialog(h.ui, h.c);
  assertOnlyVisible(h, h.c);

  closeDialog(h.ui, h.b);
  assertOnlyVisible(h, h.c);
  assert(!isDialogOpen(h.ui, h.b));
  closeDialog(h.ui, h.c);
  assertOnlyVisible(h, h.a);

  // Re-show A (already stacked, top): no change; then B, then A again.
  showDialog(h.ui, h.a);
  assertOnlyVisible(h, h.a);
  showDialog(h.ui, h.b);
  showDialog(h.ui, h.a);
  assertOnlyVisible(h, h.a);
  assert(h.layer.components.dialogLayer.dialogs() == [h.b, h.a]);
  closeDialog(h.ui, h.a);
  assertOnlyVisible(h, h.b);

  closeAllDialogs(h.ui);
  assertOnlyVisible(h, null);
  assert(!isDialogOpen(h.ui, h.b));
}

// Releasing stacked dialogs drops them and re-shows the new top.
unittest {
  auto h = makeHarness();
  showDialog(h.ui, h.a);
  showDialog(h.ui, h.b);
  showDialog(h.ui, h.c);

  // Release a hidden (non-top) dialog: the top stays.
  h.ui.releaseWidget(h.a);
  assertOnlyVisible(h, h.c);
  assert(h.layer.components.dialogLayer.dialogs() == [h.b, h.c]);

  // Release the top: the previous one is shown again.
  h.ui.releaseWidget(h.c);
  assertOnlyVisible(h, h.b);

  h.ui.releaseWidget(h.b);
  assertOnlyVisible(h, null);

  // Without a dialog layer the queries report nothing.
  h.ui.releaseWidget(h.layer);
  assert(activeDialog(h.ui) is null);
  assert(!isDialogOpen(h.ui, h.root));
}

// DialogCardBuilder: fixed size, padding, gap, rounded bg, border, hidden.
unittest {
  import yguilib.widget.layout_components : AlignItems, FlexDirection,
    SizingMode;

  auto h = makeHarness();
  const ColorF bg = ColorF(0.2f, 0.2f, 0.2f, 1.0f);
  const ColorF border = ColorF(0.5f, 0.5f, 0.5f, 1.0f);
  DialogCardBuilder cb;
  auto card = cb.name("card")
    .size(300.0f, 200.0f)
    .bgColor(bg)
    .borderColor(border)
    .build(h.ui, h.layer);
  assert(card.parent is h.layer);
  assert(card.name == "card");
  assert(!card.visible);
  assert(card.handleInput);
  assert(card.rect == RectF(0, 0, 300, 200));
  auto sz = card.components.size;
  assert(sz.width.mode == SizingMode.fixed && sz.width.value == 300.0f);
  assert(sz.height.mode == SizingMode.fixed && sz.height.value == 200.0f);
  auto flex = card.components.flexContainer;
  assert(flex.direction == FlexDirection.column);
  assert(flex.gap == dialogCardGap);
  assert(flex.alignItems == AlignItems.stretch);
  assert(sz.padding.top == dialogCardPadding);
  assert(sz.padding.left == dialogCardPadding);
  assert(card.components.background.color == bg);
  assert(card.components.background.cornerRadius == dialogCardRadius);
  assert(card.components.border.color == border);
  assert(card.components.border.width == 1.0f);

  DialogCardBuilder defaults;
  auto plain = defaults.build(h.ui, h.layer);
  assert(plain.name == "dialogCard");
  assert(plain.components.background.color == defaultDialogCardBg);
  assert(plain.components.background.shadow == defaultDialogCardShadow);

  DialogCardBuilder flat;
  auto noShadow = flat.shadow(BoxShadow.init).build(h.ui, h.layer);
  assert(!noShadow.components.background.shadow.isVisible());
}

// DialogHeaderBuilder: title and Close button emitting the given event.
unittest {
  import yguilib.controls.button : ButtonComponent;

  auto h = makeHarness();
  const settingsClose = h.ui.events().register("test.settingsClose");
  DialogHeaderBuilder hb;
  auto header = hb.name("hdr")
    .title("Settings")
    .closeEvent(settingsClose)
    .build(h.ui, h.a);
  assert(header.parent is h.a);
  assert(header.name == "hdr");
  assert(header.children.length == 2);
  auto titleLabel = header.children[0];
  assert(titleLabel.name == "hdrTitle");
  assert(titleLabel.components.textLabel.caption == "Settings");
  auto btn = header.children[1];
  assert(btn.name == "hdrCloseBtn");
  assert(btn.components.get!ButtonComponent().actionEvent == settingsClose);

  DialogHeaderBuilder noClose;
  auto bare = noClose.name("bare").closeEvent("").build(h.ui, h.b);
  assert(bare.children.length == 1);
  DialogHeaderBuilder noCloseId;
  bare = noCloseId.name("bare2").closeEvent(nullEventId).build(h.ui, h.b);
  assert(bare.children.length == 1);

  // Default: `DialogEvents.close`.
  DialogHeaderBuilder dflt;
  auto withDefault = dflt.name("dflt").build(h.ui, h.b);
  assert(withDefault.children[1].components.get!ButtonComponent()
    .actionEvent == h.ui.events().set!DialogEvents().close);
}

// TextDialogBuilder: card, header and a fill-size text box under the card.
unittest {
  import yguilib.widget.layout_components : SizingMode;

  auto h = makeHarness();
  TextDialogBuilder tb;
  auto dw = tb.namePrefix("help")
    .title("Keyboard Shortcuts")
    .size(640.0f, 480.0f)
    .closeEvent(h.ui.events().register("test.helpClose"))
    .text("line 1\nline 2")
    .build(h.ui, h.layer);
  assert(dw.card.name == "helpCard");
  assert(dw.card.parent is h.layer);
  assert(!dw.card.visible);
  assert(dw.header.name == "helpHeader");
  assert(dw.header.parent is dw.card);
  assert(dw.header.children[$ - 1].name == "helpCloseBtn");
  assert(dw.textBox.name == "helpTextBox");
  assert(dw.textBox.parent is dw.card);
  auto sz = dw.textBox.components.size;
  assert(sz.width.mode == SizingMode.fraction && sz.width.value == 1.0f);
  assert(sz.height.mode == SizingMode.fraction && sz.height.value == 1.0f);

  showDialog(h.ui, dw.card);
  assert(activeDialog(h.ui) is dw.card);
  assert(dw.card.visible && h.layer.visible);
}
