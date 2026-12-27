/**
 * dialog.d - Modal dialog stack on the shared dialog layer
 * (`UiSystem.getDialogLayer()`, built with `createDialogLayer` from
 * `yguilib.controls.ui_layers`) and reusable dialog parts: card, header with
 * a Close button, and a scrollable text dialog.
 *
 * Only one dialog is visible at a time: showing a dialog hides the current
 * top one, closing the top one shows the previous one again.
 *
 * While a dialog is shown, `dialogInputContext` (`blocksLower = true`) is
 * pushed on the input context stack, so raw input events skip controllers
 * and only dialog/global bindings fire; composite controls inside dialogs
 * rely on `WidgetSystem`s (scoped to the active modal) plus
 * `AppEvent.Kind.view` events. Esc becomes a `dialogCancelEvent`
 * (`yguilib.widgets.dialog_layer_comp`) view event from the top dialog; its
 * owner decides whether to close it.
 *
 * ```
 * dialogLayer (backdrop, visible while the stack is non-empty)
 *  +-- card A (hidden: below the top)
 *  +-- card B (visible: top of the stack)
 * ```
 */
module yguilib.controls.dialog;

import yguilib.commands.context : dialogInputContext;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.controls.internal.common : EventChoice, FaceSpec, applyFace,
  orDefault;
import yguilib.controls.popup_menu : PopupMenu;
import yguilib.controls.resize_grip : ResizeGripBuilder,
  resizeGripWidgetViewName;
import yguilib.controls.scrollable_textbox : ScrollableTextBoxBuilder,
  ScrollableTextBoxModel;
import yguilib.events.event_id : EventId, EventRegistry, nullEventId;
import yguilib.model : ModelTracker;
import yguilib.model_store : ModelHandle;
import yguilib.render.render_types : ColorF, RectF, ReliefFill;
import yguilib.style : BoxShadow, DialogStyle, IconStyle, reliefRaised;
import yguilib.theme : isThemeColorArg, ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.dialog_layer_comp : DialogLayerComponent;
import yguilib.widgets.icon_comp : VectorIcon;
import yguilib.widgets.internal.dialog_layer_system : syncDialogLayer;

/// Event set of the dialog controls (prefix `"yguilib.dialog"`), registered
/// by `registerControlEvents`. The Esc cancel event is
/// `DialogLayerEvents.cancel` (registered by `DialogLayerSystem`).
struct DialogEvents {
  /// Default view event emitted by a dialog header Close button.
  EventId close;
}

/// The X of a dialog Close button.
enum closeIcon = VectorIcon("", "M6 6L18 18M18 6L6 18");

/**
 * A square dialog Close button of side `side` that shows `closeIcon` and
 * emits the view event `id`. Build it with a `side` x `side` rect.
 */
ButtonBuilder dialogCloseButton(string name, EventId id, float side) {
  ButtonBuilder btn;
  btn.name(name)
    .icon(closeIcon,
      IconStyle(look.closeIconSize, look.closeIconStrokeWidth))
    .style(look.closeButtonStyle())
    .radius(look.headerButtonRadius)
    .padding(look.closeButtonPadding.top, look.closeButtonPadding.left)
    .sizing(SizeOptions.fixed(side, side))
    .activation(ActivationOptions.fromAction(id));
  return btn;
}

/**
 * Shows `dialog` as the only visible dialog: hides the current top dialog,
 * pushes `dialog` on the stack (moving it to the top if already stacked),
 * shows it and shows the dialog layer. `dialog` must be a direct child of
 * `ui.getDialogLayer()`, which must exist (see `createDialogLayer`). Visibility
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
  assert(!dialog.getReleased(), "dialog must not be released");
  assert(dialog.getParent()
    is layer, "dialog must be a child of the dialog layer");
  closeOpenPopupMenu(ui);
  if (ui.getCapturedWidget() !is null) {
    ui.leaveCapturedMode();
  }
  auto comp = layer.components.dialogLayer;
  comp.push(dialog);
  syncDialogLayer(layer, comp, null);
  if (!ui.hasInputContext(dialogInputContext)) {
    ui.pushInputContext(dialogInputContext, true);
  }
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
  if (comp.getTop() is null) {
    ui.popInputContext(dialogInputContext);
  }
}

/// Closes every open dialog and hides the dialog layer. The dialog layer
/// must exist.
void closeAllDialogs(UiSystem ui) {
  Widget layer = requireDialogLayer(ui);
  auto comp = layer.components.dialogLayer;
  comp.clear();
  syncDialogLayer(layer, comp, null);
  ui.popInputContext(dialogInputContext);
}

/// Returns the visible (top) dialog, or null when no dialog is open or no
/// dialog layer exists.
Widget activeDialog(UiSystem ui) {
  auto comp = dialogStackOf(ui);
  return comp is null ? null : comp.getTop();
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
 * (padding `DialogStyle.cardPadding`, gap `DialogStyle.cardGap`, children
 * stretched) with a background and a border (width
 * `DialogStyle.cardBorderWidth`), both rounded by `DialogStyle.cardRadius`.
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

  /// Sizes the card to its flex content instead: at least `minWidth`
  /// wide, as tall as its children.
  ref DialogCardBuilder autoSize(float minWidth) return {
    fAutoSize = true;
    cardWidth = minWidth;
    return this;
  }

  /// Sets minimum width and height constraints on the card's `Size`.
  ref DialogCardBuilder minSize(float minW, float minH) return {
    fMinWidth = minW;
    fMinHeight = minH;
    return this;
  }

  /// Sets maximum width and height constraints on the card's `Size`.
  ref DialogCardBuilder maxSize(float maxW, float maxH) return {
    fMaxWidth = maxW;
    fMaxHeight = maxH;
    return this;
  }

  /// Sets the background colour.
  ref DialogCardBuilder bgColor(C)(C color) return if (isThemeColorArg!C) {
    bg = color;
    return this;
  }

  /// Sets the border colour.
  ref DialogCardBuilder borderColor(C)(C color) return if (isThemeColorArg!C) {
    border = color;
    return this;
  }

  /// Sets the drop shadow (colour alpha 0 disables it).
  ref DialogCardBuilder shadow(in BoxShadow boxShadow) return {
    cardShadow = boxShadow;
    return this;
  }

  /// Builds the hidden card under `parent` (normally `ui.getDialogLayer()`;
  /// allowed to be null in tests).
  Widget build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    Size size = Size.fixed(cardWidth, cardHeight);
    if (fAutoSize) {
      size = Size.autoSize();
      size.minWidth = cardWidth;
    }
    if (fMinWidth > 0.0f) {
      size.minWidth = fMinWidth;
    }
    if (fMinHeight > 0.0f) {
      size.minHeight = fMinHeight;
    }
    size.maxWidth = fMaxWidth;
    size.maxHeight = fMaxHeight;
    auto b = WidgetBuilder.make(ui)
      .parent(parent)
      .name(orDefault(widgetName, "dialogCard"))
      .rect(RectF(0, 0, cardWidth, cardHeight))
      .visible(false)
      .component(size)
      .paddingAll(look.cardPadding)
      .flexColumn()
      .gap(look.cardGap)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.stretch);
    applyFace(b, FaceSpec(
      bg, border, look.cardBorderWidth, look.cardRadius,
      reliefRaised, ReliefFill.none
    ));
    return b.boxShadow(cardShadow.offset, cardShadow.blur, cardShadow.color)
      .handleInput(true)
      .build();
  }

private:
  import yguilib.widgets.layout_comp : AlignItems, JustifyContent, Size;

  string widgetName = null;
  float cardWidth = look.cardWidth;
  float cardHeight = look.cardHeight;
  float fMinWidth = 0.0f;
  float fMinHeight = 0.0f;
  float fMaxWidth = float.infinity;
  float fMaxHeight = float.infinity;
  bool fAutoSize;
  ThemeColor bg = look.cardBg;
  ThemeColor border = look.cardBorder;
  BoxShadow cardShadow = look.cardShadow;
}

/**
 * Fluent builder for a dialog header row (height
 * `DialogStyle.headerHeight`): a left-aligned title label (named
 * `<name>Title`), an optional extra button (`<name>ExtraBtn`) and a Close
 * button, both emitting a view event.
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
    fClose.setId(id);
    return this;
  }

  /// Adds a button before the Close button that emits the view event `id`; a
  /// null `id` builds none (the default).
  ref DialogHeaderBuilder extraButton(string text, EventId id) return {
    fExtraText = text;
    fExtraEvent = id;
    return this;
  }

  /// Builds the header under `card` (a dialog card) and returns it.
  Widget build(UiSystem ui, Widget card) {
    import yguilib.widgets.drawing_comp : TextLabel;
    import yguilib.widgets.layout_comp : AlignItems, JustifyContent;

    assert(ui !is null, "ui must not be null");
    assert(card !is null, "card must not be null");
    const string headerName = orDefault(widgetName, "dialogHeader");
    auto header = WidgetBuilder.make(ui)
      .parent(card)
      .name(headerName)
      .rect(RectF(0, 0, innerWidthOf(card), look.headerHeight))
      .fractionWidth(1.0f)
      .fixedHeight(look.headerHeight)
      .flexRow()
      .gap(look.headerGap)
      .justify(JustifyContent.spaceBetween)
      .alignItems(AlignItems.center)
      .build();

    WidgetBuilder.make(ui)
      .parent(header)
      .name(headerName ~ "Title")
      .rect(RectF(0, 0, innerWidthOf(card), look.titleHeight))
      .fractionWidth(1.0f)
      .minWidth(1.0f)
      .autoHeight()
      .text(fTitle)
      .textColor(look.titleColor)
      .fontSize(look.titleFontSize)
      .textAlign(TextLabel.Alignment.left)
      .build();

    if (!fExtraEvent.isNull) {
      headerButton(headerName ~ "ExtraBtn", fExtraText, fExtraEvent)
        .sizing(SizeOptions()
          .withAutoWidth()
          .withMinWidth(look.headerButtonMinWidth)
          .withFixedHeight(look.headerButtonHeight))
        .build(ui, header,
          RectF(0, 0, look.headerButtonMinWidth, look.headerButtonHeight));
    }
    const EventId closeId = fClose.resolve(
      ui.getEvents(), ui.getEvents().set!DialogEvents().close
    );
    if (!closeId.isNull) {
      const string btnName = orDefault(closeName, headerName ~ "CloseBtn");
      dialogCloseButton(btnName, closeId, look.closeButtonSize)
        .build(ui, header,
          RectF(0, 0, look.closeButtonSize, look.closeButtonSize));
    }
    return header;
  }

private:
  string widgetName = null;
  string fTitle = "";
  string closeName = null;
  EventChoice fClose;
  string fExtraText;
  EventId fExtraEvent;

  /// A text button with the look of the header buttons, without a size.
  static ButtonBuilder headerButton(string name, string text, EventId id) {
    ButtonBuilder btn;
    btn.name(name)
      .text(text)
      .radius(look.headerButtonRadius)
      .padding(look.headerButtonPadding.top, look.headerButtonPadding.left)
      .fontSize(look.headerButtonFontSize)
      .activation(ActivationOptions.fromAction(id));
    return btn;
  }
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

  /// Enables or disables the bottom-right resize grip (default true).
  ref TextDialogBuilder resizable(bool on) return {
    fResizable = on;
    return this;
  }

  /// Sets the minimum size when resizing (0 uses `DialogStyle` defaults).
  ref TextDialogBuilder minSize(float minW, float minH) return {
    fMinWidth = minW;
    fMinHeight = minH;
    return this;
  }

  /// Sets the Close button view event (default `DialogEvents.close`); null
  /// builds no Close button.
  ref TextDialogBuilder closeEvent(EventId id) return {
    fClose.setId(id);
    return this;
  }

  /// Adds a header button before the Close button (see
  /// `DialogHeaderBuilder.extraButton`).
  ref TextDialogBuilder headerButton(string text, EventId id) return {
    fExtraText = text;
    fExtraEvent = id;
    return this;
  }

  /// Sets the initial text when no model tracker is bound.
  ref TextDialogBuilder text(string initialText) return {
    textBoxBuilder.text(initialText);
    return this;
  }

  /// Binds the text box to an existing `ModelHandle`.
  ref TextDialogBuilder modelHandle(
    ModelHandle!ScrollableTextBoxModel handle
  ) return {
    textBoxBuilder.modelHandle(handle);
    return this;
  }

  /// Binds the text box to an existing tracked model.
  ref TextDialogBuilder modelTracker(
    ref ModelTracker!ScrollableTextBoxModel tracker
  ) return {
    textBoxBuilder.modelTracker(tracker);
    return this;
  }

  /// Builds the hidden dialog under `parent` (normally `ui.getDialogLayer()`;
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
      .closeButtonName(prefix ~ "CloseBtn")
      .extraButton(fExtraText, fExtraEvent)
      .closeEvent(fClose.resolve(
        ui.getEvents(), ui.getEvents().set!DialogEvents().close
      ));
    dw.header = hb.build(ui, dw.card);
    const float pad = 2.0f * look.cardPadding;
    const float bodyHeight = cardHeight - pad - look.headerHeight -
      look.cardGap;
    dw.textBox = textBoxBuilder
      .name(prefix ~ "TextBox")
      .event(nullEventId)
      .sizing(SizeOptions()
        .withFractionWidth(1.0f)
        .withFractionHeight(1.0f)
        .withMinWidth(1.0f)
        .withMinHeight(1.0f))
      .build(ui, dw.card, RectF(0, 0, cardWidth - pad, bodyHeight));
    if (fResizable &&
        ui.getWidgetViews().findByName(resizeGripWidgetViewName) !is null) {
      ResizeGripBuilder grip;
      grip.name(prefix ~ "ResizeGrip")
        .minSize(fMinWidth, fMinHeight)
        .build(ui, dw.card);
    }
    return dw;
  }

private:
  string fPrefix = null;
  string fTitle = "";
  EventChoice fClose;
  string fExtraText;
  EventId fExtraEvent;
  float cardWidth = look.textCardWidth;
  float cardHeight = look.textCardHeight;
  float fMinWidth = 0.0f;
  float fMinHeight = 0.0f;
  bool fResizable = true;
  ScrollableTextBoxBuilder textBoxBuilder;
}

private:

/// Look of the built-in dialog parts.
enum look = DialogStyle.init;

/// Returns the dialog layer (asserting it exists and has a dialog stack).
Widget requireDialogLayer(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  Widget layer = ui.getDialogLayer();
  assert(layer !is null, "dialog layer must exist (see createDialogLayer)");
  assert(layer.components.dialogLayer !is null,
    "dialog layer lacks DialogLayerComponent");
  assert(layer.components.switcher !is null,
    "dialog layer lacks SwitcherComponent");
  return layer;
}

/// Closes any open popup menu on `ui.getPopupMenuLayer()`, if one exists.
void closeOpenPopupMenu(UiSystem ui) {
  Widget menuLayer = ui.getPopupMenuLayer();
  if (menuLayer is null || menuLayer.getReleased()) {
    return;
  }
  auto menuComp = menuLayer.components.popupMenuLayer;
  if (menuComp is null) {
    return;
  }
  if (auto openMenu = cast(PopupMenu) menuComp.activeOwner) {
    openMenu.close();
  }
}

/// Returns the dialog stack, or null when no dialog layer exists.
DialogLayerComponent dialogStackOf(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  Widget layer = ui.getDialogLayer();
  return layer is null ? null : layer.components.dialogLayer;
}

/// Returns the content width of `card` (its width minus the card padding).
float innerWidthOf(const Widget card) {
  import std.algorithm.comparison : max;

  return max(0.0f, card.rect.width - 2.0f * look.cardPadding);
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
      if (!d.getReleased()) {
        assert(d.visible == (d is expected));
      }
    }
    assert(h.layer.visible == (expected !is null));
    assert(activeDialog(h.ui) is expected);
    assert(h.ui.hasInputContext(dialogInputContext) == (expected !is null));
    assert(h.ui.hasBlockingInputContext() == (expected !is null));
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
  import yguilib.widgets.drawing_comp : Border;
  import yguilib.widgets.layout_comp : AlignItems, FlexDirection,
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
  assert(card.getParent() is h.layer);
  assert(card.name == "card");
  assert(!card.visible);
  assert(card.handleInput);
  assert(card.rect == RectF(0, 0, 300, 200));
  auto sz = card.components.size;
  assert(sz.width.mode == SizingMode.fixed && sz.width.value == 300.0f);
  assert(sz.height.mode == SizingMode.fixed && sz.height.value == 200.0f);
  auto flex = card.components.flexContainer;
  assert(flex.direction == FlexDirection.column);
  assert(flex.gap == look.cardGap);
  assert(flex.alignItems == AlignItems.stretch);
  assert(sz.padding.top == look.cardPadding);
  assert(sz.padding.left == look.cardPadding);
  assert(card.components.background.color == bg);
  assert(card.components.background.cornerRadius == look.cardRadius);
  assert(card.components.border.color == border);
  assert(card.components.border.width == 1.0f);
  assert(card.components.border.style == Border.Style.round);
  assert(card.components.border.cornerRadius == look.cardRadius);

  DialogCardBuilder defaults;
  auto plain = defaults.build(h.ui, h.layer);
  assert(plain.name == "dialogCard");
  assert(plain.components.background.color == look.cardBg);
  assert(plain.components.background.shadow == look.cardShadow);

  DialogCardBuilder flat;
  auto noShadow = flat.shadow(BoxShadow.init).build(h.ui, h.layer);
  assert(!noShadow.components.background.shadow.isVisible());
}

// DialogHeaderBuilder: title and Close button emitting the given event.
unittest {
  auto h = makeHarness();
  const settingsClose = h.ui.getEvents().register("test.settingsClose");
  DialogHeaderBuilder hb;
  auto header = hb.name("hdr")
    .title("Settings")
    .closeEvent(settingsClose)
    .build(h.ui, h.a);
  assert(header.getParent() is h.a);
  assert(header.name == "hdr");
  assert(header.getChildren().length == 2);
  auto titleLabel = header.getChildren()[0];
  assert(titleLabel.name == "hdrTitle");
  assert(titleLabel.components.textLabel.caption == "Settings");
  auto btn = header.getChildren()[1];
  assert(btn.name == "hdrCloseBtn");
  assert(btn.components.pressAction.event == settingsClose);
  assert(btn.components.icon.getIcon() == closeIcon);
  assert(btn.rect.width == btn.rect.height);

  DialogHeaderBuilder noCloseId;
  auto bare = noCloseId.name("bare2").closeEvent(nullEventId).build(h.ui, h.b);
  assert(bare.getChildren().length == 1);

  // An extra button comes before the Close button.
  const extraId = h.ui.getEvents().register("test.extra");
  DialogHeaderBuilder withExtra;
  auto extra = withExtra.name("ext")
    .extraButton("More", extraId)
    .build(h.ui, h.b);
  assert(extra.getChildren().length == 3);
  assert(extra.getChildren()[1].name == "extExtraBtn");
  assert(extra.getChildren()[1].components.pressAction.event == extraId);
  assert(extra.getChildren()[2].name == "extCloseBtn");

  // Default: `DialogEvents.close`.
  DialogHeaderBuilder dflt;
  auto withDefault = dflt.name("dflt").build(h.ui, h.b);
  assert(withDefault.getChildren()[1].components.pressAction
    .event == h.ui.getEvents().set!DialogEvents().close);
}

// dialogCloseButton: red danger styling and X icon sink on press.
unittest {
  auto h = makeHarness();
  const closeId = h.ui.getEvents().register("test.closeSink");
  auto btn = dialogCloseButton("closeBtn", closeId, look.closeButtonSize)
    .build(h.ui, h.a, RectF(0, 0, look.closeButtonSize, look.closeButtonSize));

  assert(btn.components.size.padding == look.closeButtonPadding);
  auto sl = btn.components.stateLook;
  assert(sl.style.normal == look.closeButtonColors);
  assert(sl.style.pressed == look.closeButtonPressed);
  assert(btn.components.background.color == look.closeButtonColors.bg);
  assert(btn.components.border.color == look.closeButtonColors.border);
  assert(btn.components.textLabel.color == look.closeButtonColors.text);
  assert(btn.contentOffset.y == 0.0f);

  const palette = h.ui.getTheme().getPalette();
  sl.isPressed = true;
  sl.step(btn, 1.0f, palette);
  assert(sl.getPressProgress() == 1.0f);
  assert(btn.contentOffset.y == look.closeButtonStyle().sinkPx);
  assert(btn.components.background.color == look.closeButtonPressed.bg);

  sl.isPressed = false;
  sl.step(btn, 1.0f, palette);
  assert(sl.getPressProgress() == 0.0f);
  assert(btn.contentOffset.y == 0.0f);
  assert(btn.components.background.color == look.closeButtonColors.bg);
}

// TextDialogBuilder: card, header and a fill-size text box under the card.
unittest {
  import yguilib.widgets.layout_comp : SizingMode;

  auto h = makeHarness();
  TextDialogBuilder tb;
  auto dw = tb.namePrefix("help")
    .title("Keyboard Shortcuts")
    .size(640.0f, 480.0f)
    .closeEvent(h.ui.getEvents().register("test.helpClose"))
    .text("line 1\nline 2")
    .build(h.ui, h.layer);
  assert(dw.card.name == "helpCard");
  assert(dw.card.getParent() is h.layer);
  assert(!dw.card.visible);
  assert(dw.header.name == "helpHeader");
  assert(dw.header.getParent() is dw.card);
  assert(dw.header.getChildren()[$ - 1].name == "helpCloseBtn");
  assert(dw.textBox.name == "helpTextBox");
  assert(dw.textBox.getParent() is dw.card);
  auto sz = dw.textBox.components.size;
  assert(sz.width.mode == SizingMode.fraction && sz.width.value == 1.0f);
  assert(sz.height.mode == SizingMode.fraction && sz.height.value == 1.0f);

  showDialog(h.ui, dw.card);
  assert(activeDialog(h.ui) is dw.card);
  assert(dw.card.visible && h.layer.visible);
}

// TextDialogBuilder attaches a resize grip when ResizeGrip is registered.
unittest {
  import yguilib.controls.resize_grip : registerResizeGrip;

  auto h = makeHarness();
  registerResizeGrip(h.ui);

  TextDialogBuilder tb;
  auto dw = tb.namePrefix("info").title("Info").build(h.ui, h.layer);
  assert(dw.card.getChildren()[0] is dw.header);
  assert(dw.card.getChildren()[$ - 1].name == "infoResizeGrip");

  TextDialogBuilder fixedTb;
  auto fixedDw = fixedTb.namePrefix("fixed")
    .resizable(false)
    .build(h.ui, h.layer);
  assert(fixedDw.card.getChildren()[$ - 1] is fixedDw.textBox);
}
