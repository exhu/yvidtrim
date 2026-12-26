/**
 * message_box.d - A ready-made dialog like the Win32 `MessageBox`:
 * `MessageBoxBuilder`, with its view and controller.
 *
 *     card     ViewComponent, ViewArguments, KeyEvents, auto size
 *      |- header   title, Close button (not built if Esc is ignored)
 *      |- body     icon (optional) and selectable message text
 *      `- buttons  one push button per `MessageBoxResult`
 *
 * `build` returns a hidden card for `showDialog`; it can be shown again.
 * Buttons, letter keys (Y N, A R I, T C, H; also with Alt, which underlines
 * them, see `AccessKey`), Esc and Close all end in one
 * `MessageBoxEvents.result` view event sent from the card, after the box is
 * closed; Help leaves it open. Enter presses the default button unless
 * another button has the focus. Ctrl+C copies the selected message text, or
 * else the title, message and button captions.
 */
module yguilib.controls.message_box;

import std.typecons : Nullable, nullable;
import yguilib.controller : HandleResult;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.dialog : closeDialog, DialogCardBuilder,
  DialogHeaderBuilder, isDialogOpen;
import yguilib.controls.internal.common : EventChoice, orDefault,
  registerWidgetViewPair;
import yguilib.controls.internal.composite_view : ensureViewWidgetRegistered,
  findBuilderView, findEntry, findOwningView;
import yguilib.controls.internal.message_box_icons : errorIcon, infoIcon,
  questionIcon, warningIcon;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.controls.resize_grip : ResizeGripBuilder,
  resizeGripWidgetViewName;
import yguilib.controls.selectable_text : SelectableTextBuilder;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId, nullEventId;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.events.payload : ViewEventDef;
import yguilib.render.render_types : RectF;
import yguilib.style : DialogStyle, IconStyle, MessageBoxStyle;
import yguilib.theme : ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.dialog_layer_comp : DialogLayerEvents;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
import yguilib.widgets.input_comp : KeyEvents;
import yguilib.widgets.layout_comp : AlignItems, Dimension, JustifyContent,
  SizingMode;
import yguilib.widgets.widget : ViewArguments, ViewComponent, Widget,
  WidgetUpdateScope;
import yguilib.widgets.widget_view : passViewEvent, WidgetViewBase,
  WidgetViewControllerBase;

/// Registered name of `MessageBoxWidgetView` in `UiRegistry`.
enum messageBoxWidgetViewName = "MessageBoxWidgetView";

/// Button set of a message box.
enum MessageBoxButtons {
  ok,
  okCancel,
  abortRetryIgnore,
  yesNoCancel,
  yesNo,
  retryCancel,
  cancelTryContinue,
}

/// Icon of a message box.
enum MessageBoxIcon { none, error, question, warning, info }

/// What the user chose; one per button.
enum MessageBoxResult {
  ok,
  cancel,
  abort,
  retry,
  ignore,
  yes,
  no,
  tryAgain,
  /// The Continue button.
  proceed,
  help,
}

/// Event set of the message box (prefix `"yguilib.messagebox"`), registered
/// by `registerControlEvents`.
struct MessageBoxEvents {
  /// Internal: a button or letter key chose the result of the same name.
  EventId pressOk;
  EventId pressCancel; /// ditto
  EventId pressAbort; /// ditto
  EventId pressRetry; /// ditto
  EventId pressIgnore; /// ditto
  EventId pressYes; /// ditto
  EventId pressNo; /// ditto
  EventId pressTryAgain; /// ditto
  EventId pressProceed; /// ditto
  EventId pressHelp; /// ditto
  /// Internal: Ctrl+C or Ctrl+Insert.
  EventId copy;
  /// Internal: the card was resized by its resize grip.
  EventId resized;
  /// Declared event: the user's choice, sent from the card.
  ViewEventDef!MessageBoxResult result;
}

/// WidgetView holding the bound message boxes.
final class MessageBoxWidgetView : WidgetViewBase {
  override void unregisterViewWidget(Widget viewWidget) {
    entries.remove(viewWidget);
    super.unregisterViewWidget(viewWidget);
  }

  /// True if `w` (allowed to be null) is a bound message box card.
  bool isBound(Widget w) {
    return findEntry(entries, w) !is null;
  }

private:
  MessageBoxEntry[Widget] entries;

  void bindBox(Widget card, MessageBoxEntry entry) {
    ensureViewWidgetRegistered(this, card);
    entries[card] = entry;
  }
}

/// Turns the internal events of bound message boxes into results, closing the
/// box, and copies its text.
final class MessageBoxWidgetViewController : WidgetViewControllerBase {
  @disable this();

  this(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    super(ui);
    fEvents = ui.getEvents().set!MessageBoxEvents();
    fDialogEvents = ui.getEvents().set!DialogLayerEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    const EventId id = ev.getView().id;
    const Nullable!MessageBoxResult pressed = resultFromPress(fEvents, id);
    if (pressed.isNull && id != fEvents.copy && id != fEvents.resized &&
        id != fDialogEvents.cancel) {
      return super.handleEvent(ev);
    }
    MessageBoxEntry e = entryAbove(ev.getView().widget);
    if (e is null) {
      return super.handleEvent(ev);
    }
    // A second press may be queued behind the one that closed the box.
    if (!isDialogOpen(getUiSystem(), e.card)) {
      return HandleResult.consumed();
    }
    if (id == fEvents.resized) {
      enableResizeReflow(e);
    } else if (id == fEvents.copy) {
      getUiSystem().setClipboardText(e.copyText());
    } else if (!pressed.isNull) {
      choose(e, pressed.get);
    } else if (!e.dismiss.isNull) {
      choose(e, e.dismiss.get);
    }
    return HandleResult.consumed();
  }

private:
  const MessageBoxEvents fEvents;
  const DialogLayerEvents fDialogEvents;

  /// Returns the bound box holding `w` (allowed to be null), or null.
  MessageBoxEntry entryAbove(Widget w) {
    for (; w !is null; w = w.getParent()) {
      auto view = findOwningView!MessageBoxWidgetView(views, w);
      if (view !is null && view.isBound(w)) {
        return findEntry(view.entries, w);
      }
    }
    return null;
  }

  static void enableResizeReflow(MessageBoxEntry e) {
    if (e.hasReflowed) {
      return;
    }
    e.hasReflowed = true;
    auto textSz = e.text.components.size;
    textSz.maxWidth = float.infinity;
    textSz.width = Dimension(1.0f, SizingMode.fraction);
    textSz.minWidth = 1.0f;
    e.text.update(WidgetUpdateScope.layout);

    auto bodySz = e.body.components.size;
    bodySz.height = Dimension(1.0f, SizingMode.fraction);
    bodySz.minHeight = 1.0f;
    e.body.update(WidgetUpdateScope.layout);
  }

  void choose(MessageBoxEntry e, MessageBoxResult result) {
    if (result != MessageBoxResult.help) {
      closeDialog(getUiSystem(), e.card);
      e.clearSelection();
    }
    passViewEvent(
      getUiSystem(), e.card,
      ViewAppEventBuilder(fEvents.result.id)
        .widget(e.card)
        .viewWidget(e.card)
        .payload(result)
        .build()
    );
  }
}

/// Registers the message box view and controller in `ui` and returns the
/// controller; the caller pushes it (`UiSystem.pushController`).
MessageBoxWidgetViewController registerMessageBox(UiSystem ui) {
  return registerWidgetViewPair!(
    MessageBoxWidgetView,
    MessageBoxWidgetViewController
  )(ui);
}

/// Fluent builder of a message box. `registerMessageBox` must have been
/// called.
struct MessageBoxBuilder {
  /// Sets the widget name prefix (default `"messageBox"`): `<prefix>Card`,
  /// `<prefix>Text`, `<prefix>OkBtn` and so on.
  ref MessageBoxBuilder namePrefix(string prefix) return {
    fPrefix = prefix;
    return this;
  }

  /// Sets the header title.
  ref MessageBoxBuilder title(string value) return {
    fTitle = value;
    return this;
  }

  /// Sets the message; it may have line breaks and is wrapped.
  ref MessageBoxBuilder message(string value) return {
    fMessage = value;
    return this;
  }

  /// Sets the button set (default OK).
  ref MessageBoxBuilder buttons(MessageBoxButtons value) return {
    fButtons = value;
    return this;
  }

  /// Sets the icon (default none).
  ref MessageBoxBuilder icon(MessageBoxIcon value) return {
    fIcon = value;
    return this;
  }

  /// Adds a Help button after the others.
  ref MessageBoxBuilder helpButton(bool on) return {
    fHelp = on;
    return this;
  }

  /// Makes button `n` (1 to 4, Help counted as the last one) the default
  /// one; the first is used when there is no button `n`.
  ref MessageBoxBuilder defaultButton(int n) return {
    assert(n >= 1 && n <= 4, "default button must be 1 to 4");
    fDefault = n;
    return this;
  }

  /// Sets the view event sent with the result (default
  /// `MessageBoxEvents.result`); null sends none.
  ref MessageBoxBuilder event(EventId id) return {
    fEvent.setId(id);
    return this;
  }

  /// Enables or disables the bottom-right resize grip (default true).
  ref MessageBoxBuilder resizable(bool on) return {
    fResizable = on;
    return this;
  }

  /**
   * Builds the hidden card under `parent` (normally
   * `ui.getDialogLayer()`; allowed to be null in tests). Dialogs are shown
   * by name, so boxes existing at the same time need their own
   * `namePrefix`.
   */
  Widget build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    auto view = findBuilderView!MessageBoxWidgetView(
      ui, null, messageBoxWidgetViewName
    );
    assert(view !is null, "call registerMessageBox first");
    const events = ui.getEvents().set!MessageBoxEvents();
    const string prefix = orDefault(fPrefix, "messageBox");
    const MessageBoxResult[] results = resultsFromButtons(fButtons, fHelp);
    const Nullable!MessageBoxResult dismiss = dismissFromButtons(fButtons);

    assert(parent is null || !hasChildNamed(parent, prefix ~ "Card"),
      "another message box has this namePrefix");
    Widget card = buildCard(ui, parent, prefix);
    buildHeader(ui, card, prefix, events, dismiss);
    BodyWidgets bodyW = buildBody(ui, card, prefix);
    buildButtons(ui, card, prefix, events, results);
    if (fResizable &&
        ui.getWidgetViews().findByName(resizeGripWidgetViewName) !is null) {
      ResizeGripBuilder grip;
      grip.name(prefix ~ "ResizeGrip")
        .minSize(look.minWidth, DialogStyle.init.minResizeHeight)
        .event(events.resized)
        .build(ui, card);
    }

    addView(ui, card, events);
    auto entry = new MessageBoxEntry(card, bodyW.row, bodyW.text);
    entry.title = fTitle;
    entry.message = fMessage;
    entry.results = results;
    entry.dismiss = dismiss;
    view.bindBox(card, entry);
    return card;
  }

private:
  struct BodyWidgets {
    Widget row;
    Widget text;
  }

  string fPrefix;
  string fTitle = "";
  string fMessage = "";
  MessageBoxButtons fButtons;
  MessageBoxIcon fIcon;
  bool fHelp;
  int fDefault = 1;
  bool fResizable = true;
  EventChoice fEvent;

  Widget buildCard(UiSystem ui, Widget parent, string prefix) {
    DialogCardBuilder cb;
    return cb.name(prefix ~ "Card")
      .autoSize(look.minWidth)
      .build(ui, parent);
  }

  void buildHeader(
    UiSystem ui,
    Widget card,
    string prefix,
    in MessageBoxEvents events,
    Nullable!MessageBoxResult dismiss
  ) {
    DialogHeaderBuilder hb;
    hb.name(prefix ~ "Header")
      .title(fTitle)
      .closeButtonName(prefix ~ "CloseBtn")
      .closeEvent(dismiss.isNull
        ? nullEventId : pressFromResult(events, dismiss.get))
      .build(ui, card);
  }

  /// Returns the body row and text widget.
  BodyWidgets buildBody(UiSystem ui, Widget card, string prefix) {
    Widget row = makeRow(ui, card, prefix ~ "Body", look.iconGap)
      .alignItems(AlignItems.center)
      .build();
    if (fIcon != MessageBoxIcon.none) {
      Widget icon = WidgetBuilder.make(ui)
        .parent(row)
        .name(prefix ~ "Icon")
        .fixedSize(look.iconSize, look.iconSize)
        // Holds the icon colour.
        .text("")
        .textColor(colorFromIcon(fIcon))
        .build();
      icon.components.icon = new IconComponent();
      icon.components.icon.style = IconStyle(
        look.iconSize, look.iconStrokeWidth
      );
      icon.components.icon.setIcon(glyphFromIcon(fIcon));
    }
    SelectableTextBuilder tb;
    Widget text = tb.name(prefix ~ "Text")
      .text(fMessage)
      .color(look.textColor)
      .sizing(SizeOptions().withMaxWidth(look.textMaxWidth))
      .build(ui, row, RectF(0, 0, 0, 0));
    return BodyWidgets(row, text);
  }

  void buildButtons(
    UiSystem ui,
    Widget card,
    string prefix,
    in MessageBoxEvents events,
    in MessageBoxResult[] results
  ) {
    Widget row = makeRow(ui, card, prefix ~ "Buttons", look.buttonGap)
      .justify(JustifyContent.end)
      .build();
    const size_t chosen = fDefault <= results.length ? fDefault - 1 : 0;
    foreach (i, result; results) {
      ButtonBuilder b;
      b.name(prefix ~ nameFromResult(result) ~ "Btn")
        .text(captionFromResult(result))
        .sizing(SizeOptions()
          .withAutoWidth()
          .withMinWidth(look.buttonMinWidth)
          .withFixedHeight(look.buttonHeight))
        .activation(
          ActivationOptions.fromAction(pressFromResult(events, result)))
        .defaultButton(i == chosen);
      const Keycode letter = letterFromResult(result);
      if (letter != Keycode.unknown) {
        b.accessKey(cast(char) letter);
      }
      b.build(ui, row, RectF(0, 0, look.buttonMinWidth, look.buttonHeight));
    }
  }

  static bool hasChildNamed(Widget parent, string name) {
    import std.algorithm.searching : canFind;

    return parent.getChildren().canFind!(c => c.name == name);
  }

  static WidgetBuilder makeRow(
    UiSystem ui, Widget card, string name, float gap
  ) {
    return WidgetBuilder.make(ui)
      .parent(card)
      .name(name)
      .autoSize()
      .flexRow()
      .gap(gap);
  }

  /// Makes `card` the root of the view and adds its keys.
  void addView(UiSystem ui, Widget card, in MessageBoxEvents events) {
    card.components.view = new ViewComponent();
    card.components.view.widgetViewName = messageBoxWidgetViewName;
    card.components.view.declaredEvents ~= events.result.id;
    card.components.viewArgs = new ViewArguments();
    card.components.viewArgs.events.set(
      events.result.id, fEvent.resolve(ui.getEvents(), events.result.id)
    );
    card.components.keyEvents = keysFromButtons(events, fButtons, fHelp);
    card.update(WidgetUpdateScope.parentView);
  }
}

private:

/// Look of the message box.
enum look = MessageBoxStyle.init;

/// State of one bound message box.
final class MessageBoxEntry {
  @disable this();

  this(Widget card, Widget bodyRow, Widget text) {
    assert(card !is null, "card must not be null");
    assert(bodyRow !is null, "bodyRow must not be null");
    assert(text !is null && text.components.textView !is null,
      "text must be a text view");
    this.card = card;
    this.body = bodyRow;
    this.text = text;
  }

  Widget card;
  Widget body;
  Widget text;
  bool hasReflowed;
  string title;
  string message;
  const(MessageBoxResult)[] results;
  /// Result of Esc; null ignores it.
  Nullable!MessageBoxResult dismiss;

  /// The selected message text, or else title, message and captions.
  string copyText() const {
    import std.algorithm.iteration : map;
    import std.array : join;

    const view = text.components.textView;
    if (view.hasSelection()) {
      return view.getSelectedText();
    }
    return title ~ "\n\n" ~ message ~ "\n\n" ~
      results.map!captionFromResult.join("  ");
  }

  void clearSelection() {
    if (text.components.textView.select(0, 0)) {
      text.update(WidgetUpdateScope.visuals);
    }
  }
}

/// Buttons of `buttons` from left to right, with Help last if `help`.
MessageBoxResult[] resultsFromButtons(MessageBoxButtons buttons, bool help) {
  alias R = MessageBoxResult;
  R[] res;
  final switch (buttons) {
  case MessageBoxButtons.ok:
    res = [R.ok];
    break;
  case MessageBoxButtons.okCancel:
    res = [R.ok, R.cancel];
    break;
  case MessageBoxButtons.abortRetryIgnore:
    res = [R.abort, R.retry, R.ignore];
    break;
  case MessageBoxButtons.yesNoCancel:
    res = [R.yes, R.no, R.cancel];
    break;
  case MessageBoxButtons.yesNo:
    res = [R.yes, R.no];
    break;
  case MessageBoxButtons.retryCancel:
    res = [R.retry, R.cancel];
    break;
  case MessageBoxButtons.cancelTryContinue:
    res = [R.cancel, R.tryAgain, R.proceed];
    break;
  }
  if (help) {
    res ~= R.help;
  }
  return res;
}

/// Result of Esc and Close: Cancel if present, OK for an OK-only box, else
/// none.
Nullable!MessageBoxResult dismissFromButtons(MessageBoxButtons buttons) {
  import std.algorithm.searching : canFind;

  if (buttons == MessageBoxButtons.ok) {
    return nullable(MessageBoxResult.ok);
  }
  if (resultsFromButtons(buttons, false).canFind(MessageBoxResult.cancel)) {
    return nullable(MessageBoxResult.cancel);
  }
  return Nullable!MessageBoxResult.init;
}

string captionFromResult(MessageBoxResult result) {
  final switch (result) {
  case MessageBoxResult.ok:
    return "OK";
  case MessageBoxResult.cancel:
    return "Cancel";
  case MessageBoxResult.abort:
    return "Abort";
  case MessageBoxResult.retry:
    return "Retry";
  case MessageBoxResult.ignore:
    return "Ignore";
  case MessageBoxResult.yes:
    return "Yes";
  case MessageBoxResult.no:
    return "No";
  case MessageBoxResult.tryAgain:
    return "Try Again";
  case MessageBoxResult.proceed:
    return "Continue";
  case MessageBoxResult.help:
    return "Help";
  }
}

/// The member name of `result` in PascalCase.
string nameFromResult(MessageBoxResult result) {
  import std.ascii : toUpper;
  import std.conv : to;

  const string name = result.to!string;
  return cast(char) toUpper(name[0]) ~ name[1 .. $];
}

/// The internal event choosing `result`.
EventId pressFromResult(
  in MessageBoxEvents events, MessageBoxResult result
) {
  final switch (result) {
  case MessageBoxResult.ok:
    return events.pressOk;
  case MessageBoxResult.cancel:
    return events.pressCancel;
  case MessageBoxResult.abort:
    return events.pressAbort;
  case MessageBoxResult.retry:
    return events.pressRetry;
  case MessageBoxResult.ignore:
    return events.pressIgnore;
  case MessageBoxResult.yes:
    return events.pressYes;
  case MessageBoxResult.no:
    return events.pressNo;
  case MessageBoxResult.tryAgain:
    return events.pressTryAgain;
  case MessageBoxResult.proceed:
    return events.pressProceed;
  case MessageBoxResult.help:
    return events.pressHelp;
  }
}

/// The result `id` chooses, or null if it is no press event.
Nullable!MessageBoxResult resultFromPress(
  in MessageBoxEvents events, EventId id
) {
  import std.traits : EnumMembers;

  foreach (result; EnumMembers!MessageBoxResult) {
    if (pressFromResult(events, result) == id) {
      return nullable(result);
    }
  }
  return Nullable!MessageBoxResult.init;
}

/// Letter key of `result`, alone or with Alt; `Keycode.unknown` if it has
/// none. OK and Cancel have none: they have Enter and Esc, and the C of Cancel
/// would clash with Continue.
Keycode letterFromResult(MessageBoxResult result) {
  final switch (result) {
  case MessageBoxResult.ok:
  case MessageBoxResult.cancel:
    return Keycode.unknown;
  case MessageBoxResult.abort:
    return Keycode.a;
  case MessageBoxResult.retry:
    return Keycode.r;
  case MessageBoxResult.ignore:
    return Keycode.i;
  case MessageBoxResult.yes:
    return Keycode.y;
  case MessageBoxResult.no:
    return Keycode.n;
  case MessageBoxResult.tryAgain:
    return Keycode.t;
  case MessageBoxResult.proceed:
    return Keycode.c;
  case MessageBoxResult.help:
    return Keycode.h;
  }
}

/// Keys of the card: the letters of its buttons and the copy keys.
KeyEvents keysFromButtons(
  in MessageBoxEvents events, MessageBoxButtons buttons, bool help
) {
  auto keys = new KeyEvents();
  // Works with nothing focused, as when the box opens.
  keys.worksUnfocused = true;
  keys.bindings = [
    KeyEvents.Binding(
      KeyChord(Keycode.c, Scancode.c, Keymod.ctrl), events.copy, false
    ),
    KeyEvents.Binding(
      KeyChord(Keycode.insert, Scancode.insert, Keymod.ctrl),
      events.copy, false
    ),
  ];
  foreach (result; resultsFromButtons(buttons, help)) {
    const Keycode letter = letterFromResult(result);
    if (letter != Keycode.unknown) {
      // By keycode: the letter of the current layout.
      keys.bindings ~= KeyEvents.Binding(
        KeyChord(letter, Scancode.unknown, Keymod.none),
        pressFromResult(events, result), false
      );
    }
  }
  return keys;
}

VectorIcon glyphFromIcon(MessageBoxIcon icon) {
  final switch (icon) {
  case MessageBoxIcon.none:
    return VectorIcon.init;
  case MessageBoxIcon.error:
    return errorIcon;
  case MessageBoxIcon.question:
    return questionIcon;
  case MessageBoxIcon.warning:
    return warningIcon;
  case MessageBoxIcon.info:
    return infoIcon;
  }
}

ThemeColor colorFromIcon(MessageBoxIcon icon) {
  final switch (icon) {
  case MessageBoxIcon.none:
  case MessageBoxIcon.info:
    return look.infoColor;
  case MessageBoxIcon.error:
    return look.errorColor;
  case MessageBoxIcon.question:
    return look.questionColor;
  case MessageBoxIcon.warning:
    return look.warningColor;
  }
}

////// TESTS /////

version (unittest) {
  import std.traits : EnumMembers;
  import yguilib.controls.dialog : activeDialog, showDialog;
  import yguilib.controls.ui_layers : createDialogLayer;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.internal.key_events_system : KeyEventsSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;

  /// A headless UI with a dialog layer and the registered controller.
  private final class MessageBoxFixture {
    UiSystemImpl ui;
    MessageBoxWidgetViewController ctrl;
    MessageBoxEvents events;
    Widget root;
    Widget layer;
    KeyEventsSystem keys;

    this() {
      ui = new UiSystemImpl(null);
      ctrl = registerMessageBox(ui);
      events = ui.getEvents().set!MessageBoxEvents();
      root = WidgetBuilder.make(ui)
        .name("root")
        .rect(RectF(0, 0, 640, 480))
        .build();
      layer = createDialogLayer(ui, root);
      keys = new KeyEventsSystem();
      keys.onRegister(ui);
      ui.takeQueuedForTest();
    }

    static Widget find(Widget w, string name) {
      if (w.name == name) {
        return w;
      }
      foreach (child; w.getChildren()) {
        if (auto found = find(child, name)) {
          return found;
        }
      }
      return null;
    }

    static VisibleWidget[] visibleFrom(Widget w) {
      VisibleWidget[] res = [VisibleWidget(w, w.rect, false, RectF.init)];
      foreach (child; w.getChildren()) {
        if (child.visible) {
          res ~= visibleFrom(child);
        }
      }
      return res;
    }

    /// Delivers queued events; returns those the controller did not consume.
    AppEvent[] pump() {
      AppEvent[] result;
      for (auto evs = ui.takeQueuedForTest(); evs.length > 0;
          evs = ui.takeQueuedForTest()) {
        foreach (ev; evs) {
          if (ev.getKind() == AppEvent.Kind.view &&
              !ctrl.handleEvent(ev).consume) {
            result ~= ev;
          }
        }
      }
      return result;
    }

    /// Presses the button `name` of `card`.
    void press(Widget card, string name) {
      Widget btn = find(card, name);
      assert(btn !is null, name);
      passViewEvent(ui, btn, ViewAppEventBuilder(
        btn.components.pressAction.event
      ).widget(btn).build());
    }

    /// Sends a key down through `KeyEventsSystem`; returns true if taken.
    bool key(Keycode kc, Scancode sc, ushort mods) {
      WidgetSystemContext ctx;
      ctx.host = ui;
      ctx.root = root;
      ctx.visibleWidgets = visibleFrom(root);
      const ev = AppEvent.keyEvent(
        AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, mods, false)
      );
      return keys.handleCaptureEvent(ev, ctx).consumed ||
        keys.handleEvent(ev, ctx).consumed;
    }

    /// Sends the Esc cancel event of `card`.
    void escape(Widget card) {
      const cancel = ui.getEvents().set!DialogLayerEvents().cancel;
      passViewEvent(
        ui, card, ViewAppEventBuilder(cancel).widget(card).build()
      );
    }

    /// Pumps and returns the only result sent by `card`.
    MessageBoxResult takeResult(Widget card) {
      auto evs = pump();
      assert(evs.length == 1);
      assert(events.result.matches(evs[0]));
      assert(evs[0].getView().widget is card);
      return events.result.payload(evs[0]);
    }
  }
}

// Every button set: its buttons, their results, and closing on each.
unittest {
  auto f = new MessageBoxFixture();
  foreach (buttons; EnumMembers!MessageBoxButtons) {
    MessageBoxBuilder b;
    Widget card = b.buttons(buttons).helpButton(true).build(f.ui, f.layer);
    assert(!card.visible);
    const results = resultsFromButtons(buttons, true);
    Widget row = f.find(card, "messageBoxButtons");
    assert(row.getChildren().length == results.length);
    foreach (i, result; results) {
      const name = "messageBox" ~ nameFromResult(result) ~ "Btn";
      assert(row.getChildren()[i].name == name);
      showDialog(f.ui, card);
      f.press(card, name);
      assert(f.takeResult(card) == result);
      // Help leaves the box open.
      const bool open = result == MessageBoxResult.help;
      assert(isDialogOpen(f.ui, card) == open);
    }
    f.ui.releaseWidget(card);
  }
}

// A queued second press of a closed box sends nothing.
unittest {
  auto f = new MessageBoxFixture();
  MessageBoxBuilder b;
  Widget card = b.build(f.ui, f.layer);
  showDialog(f.ui, card);
  f.press(card, "messageBoxOkBtn");
  f.press(card, "messageBoxOkBtn");
  assert(f.takeResult(card) == MessageBoxResult.ok);
}

// Esc and Close: Cancel, OK of an OK-only box, else ignored without a Close
// button.
unittest {
  auto f = new MessageBoxFixture();
  foreach (buttons; EnumMembers!MessageBoxButtons) {
    MessageBoxBuilder b;
    Widget card = b.buttons(buttons).helpButton(true).build(f.ui, f.layer);
    const dismiss = dismissFromButtons(buttons);
    showDialog(f.ui, card);
    f.escape(card);
    Widget close = f.find(card, "messageBoxCloseBtn");
    if (dismiss.isNull) {
      assert(close is null);
      assert(f.pump().length == 0);
      assert(activeDialog(f.ui) is card);
    } else {
      assert(f.takeResult(card) == dismiss.get);
      assert(!isDialogOpen(f.ui, card));
      showDialog(f.ui, card);
      f.press(card, "messageBoxCloseBtn");
      assert(f.takeResult(card) == dismiss.get);
    }
    f.ui.releaseWidget(card);
  }
  assert(dismissFromButtons(MessageBoxButtons.ok).get == MessageBoxResult.ok);
  assert(dismissFromButtons(MessageBoxButtons.yesNo).isNull);
  assert(dismissFromButtons(MessageBoxButtons.abortRetryIgnore).isNull);
}

// Letter keys work with nothing focused, only for the shown buttons.
unittest {
  auto f = new MessageBoxFixture();
  foreach (buttons; EnumMembers!MessageBoxButtons) {
    MessageBoxBuilder b;
    Widget card = b.buttons(buttons).helpButton(true).build(f.ui, f.layer);
    const results = resultsFromButtons(buttons, true);
    foreach (result; EnumMembers!MessageBoxResult) {
      import std.algorithm.searching : canFind;

      const Keycode letter = letterFromResult(result);
      if (letter == Keycode.unknown) {
        continue;
      }
      showDialog(f.ui, card);
      const bool shown = results.canFind(result);
      assert(f.key(letter, Scancode.unknown, Keymod.none) == shown);
      if (shown) {
        assert(f.takeResult(card) == result);
      }
    }
    f.ui.releaseWidget(card);
  }
}

// Enter presses the chosen default button; a missing one means the first.
unittest {
  auto f = new MessageBoxFixture();
  string defaultOf(int n, bool help) {
    MessageBoxBuilder b;
    Widget card = b.buttons(MessageBoxButtons.yesNoCancel)
      .helpButton(help)
      .defaultButton(n)
      .build(f.ui, f.layer);
    string res;
    foreach (btn; f.find(card, "messageBoxButtons").getChildren()) {
      if (btn.components.defaultButton !is null) {
        assert(res is null);
        res = btn.name;
      }
    }
    f.ui.releaseWidget(card);
    return res;
  }

  assert(defaultOf(1, false) == "messageBoxYesBtn");
  assert(defaultOf(2, false) == "messageBoxNoBtn");
  assert(defaultOf(3, false) == "messageBoxCancelBtn");
  assert(defaultOf(4, true) == "messageBoxHelpBtn");
  assert(defaultOf(4, false) == "messageBoxYesBtn");
}

// Enter with nothing focused gives the result of the default button.
unittest {
  import yguilib.widgets.internal.key_activation_system :
    KeyActivationSystem;
  import yguilib.widgets.internal.press_action_system :
    PressActionSystem;

  auto f = new MessageBoxFixture();
  MessageBoxBuilder b;
  Widget card = b.buttons(MessageBoxButtons.yesNo)
    .defaultButton(2)
    .build(f.ui, f.layer);
  showDialog(f.ui, card);
  auto sys = new KeyActivationSystem();
  sys.onRegister(f.ui);
  auto actions = new PressActionSystem();
  actions.onRegister(f.ui);
  sys.setPressActions(actions);
  WidgetSystemContext ctx;
  ctx.host = f.ui;
  ctx.root = f.root;
  ctx.visibleWidgets = f.visibleFrom(f.root);
  foreach (kind; [AppEvent.Kind.keyDown, AppEvent.Kind.keyUp]) {
    sys.handleCaptureEvent(AppEvent.keyEvent(kind, AppEvent.KeyData(
      1, Keycode.return_, Scancode.return_, 0, false
    )), ctx);
  }
  assert(f.takeResult(card) == MessageBoxResult.no);
}

// Ctrl+C copies the selection, else the whole box; a result clears the
// selection, Help does not.
unittest {
  auto f = new MessageBoxFixture();
  MessageBoxBuilder b;
  Widget card = b.title("Title")
    .message("first\nsecond")
    .buttons(MessageBoxButtons.okCancel)
    .helpButton(true)
    .build(f.ui, f.layer);
  auto text = f.find(card, "messageBoxText").components.textView;
  showDialog(f.ui, card);

  assert(f.key(Keycode.c, Scancode.c, Keymod.lctrl));
  assert(f.pump().length == 0);
  assert(f.ui.getClipboardText() ==
    "Title\n\nfirst\nsecond\n\nOK  Cancel  Help");

  text.select(0, 5);
  assert(f.key(Keycode.insert, Scancode.insert, Keymod.rctrl));
  f.pump();
  assert(f.ui.getClipboardText() == "first");

  f.press(card, "messageBoxHelpBtn");
  assert(f.takeResult(card) == MessageBoxResult.help);
  assert(text.hasSelection());
  f.press(card, "messageBoxOkBtn");
  assert(f.takeResult(card) == MessageBoxResult.ok);
  assert(!text.hasSelection());
}

// A custom event carries the result; a null one sends nothing but closes.
unittest {
  auto f = new MessageBoxFixture();
  const chosen = f.ui.getEvents().register("test.chosen");
  MessageBoxBuilder b;
  Widget card = b.namePrefix("custom").event(chosen).build(f.ui, f.layer);
  assert(card.name == "customCard");
  showDialog(f.ui, card);
  f.press(card, "customOkBtn");
  auto evs = f.pump();
  assert(evs.length == 1 && evs[0].getView().id == chosen);
  assert(evs[0].getView().widget is card);
  assert(evs[0].getView().payload.get!MessageBoxResult() ==
    MessageBoxResult.ok);

  MessageBoxBuilder n;
  Widget silent = n.event(nullEventId).build(f.ui, f.layer);
  showDialog(f.ui, silent);
  f.press(silent, "messageBoxOkBtn");
  assert(f.pump().length == 0 && !isDialogOpen(f.ui, silent));
}

// Each icon has its glyph and colour; every widget is named; a released box
// is forgotten.
unittest {
  auto f = new MessageBoxFixture();
  auto view = findBuilderView!MessageBoxWidgetView(
    f.ui, null, messageBoxWidgetViewName
  );
  foreach (icon; EnumMembers!MessageBoxIcon) {
    MessageBoxBuilder b;
    Widget card = b.icon(icon).build(f.ui, f.layer);
    Widget w = f.find(card, "messageBoxIcon");
    if (icon == MessageBoxIcon.none) {
      assert(w is null);
    } else {
      assert(w.components.icon.getIcon() == glyphFromIcon(icon));
      assert(!w.components.icon.getFillPath().isEmpty());
      assert(w.components.textLabel.color == colorFromIcon(icon));
    }
    foreach (ref vw; f.visibleFrom(card)) {
      assert(vw.widget.name.length > 0);
    }
    assert(view.isBound(card));
    f.ui.releaseWidget(card);
    assert(!view.isBound(card));
  }
}

// The box fits a short message and wraps a long one at the style width.
unittest {
  import std.array : replicate;
  import yguilib.widgets.internal.layout_system : LayoutSystem;

  auto f = new MessageBoxFixture();

  Widget layOut(string prefix, string message) {
    MessageBoxBuilder b;
    Widget card = b.namePrefix(prefix)
      .message(message)
      .icon(MessageBoxIcon.info)
      .build(f.ui, f.layer);
    auto view = f.find(card, prefix ~ "Text").components.textView;
    view.measurer = (string s) => s.length * 10.0f;
    showDialog(f.ui, card);
    auto layout = new LayoutSystem();
    foreach (_; 0 .. 2) {
      WidgetSystemContext ctx;
      ctx.root = card;
      ctx.unclippedWidgets = f.visibleFrom(card);
      layout.layout(ctx);
    }
    return card;
  }

  Widget small = layOut("small", "Done");
  assert(small.rect.width == look.minWidth);
  Widget text = f.find(small, "smallText");
  assert(text.rect.width == 40.0f && text.rect.height == 20.0f);

  Widget large = layOut("large", "word ".replicate(40));
  text = f.find(large, "largeText");
  assert(text.rect.width <= look.textMaxWidth);
  assert(text.rect.width > 300.0f && text.rect.height >= 100.0f);
  assert(large.rect.width > small.rect.width);
  assert(large.rect.width <= large.components.size.maxWidth);
  assert(large.rect.height > small.rect.height);
}

// Resizing a MessageBox switches its text and body to fill the resized card.
unittest {
  import yguilib.controls.resize_grip : registerResizeGrip, ResizeGripEvents,
    ResizeGripSize;
  import yguilib.widgets.input_comp : MouseEvent;

  auto f = new MessageBoxFixture();
  auto gripCtrl = registerResizeGrip(f.ui);
  const gripEvents = f.ui.getEvents().set!ResizeGripEvents();

  MessageBoxBuilder b;
  Widget card = b.namePrefix("rz")
    .title("Notice")
    .message("Long message text")
    .build(f.ui, f.layer);
  Widget grip = f.find(card, "rzResizeGrip");
  assert(grip !is null);
  assert(card.getChildren()[$ - 1] is grip);

  showDialog(f.ui, card);
  card.rect = RectF(100, 100, 360, 200);
  const down = MouseEvent.AppEventViewValue.pack(
    MouseEvent.PackParams(0, 0, 1, true, 0, 0, 455, 295)
  );
  const drag = MouseEvent.AppEventViewValue.pack(
    MouseEvent.PackParams(0, 0, 1, true, 0, 0, 555, 345)
  );
  gripCtrl.handleEvent(
    ViewAppEventBuilder(gripEvents.mouseDown).widget(grip).payload(down).build()
  );
  gripCtrl.handleEvent(
    ViewAppEventBuilder(gripEvents.mouseDrag).widget(grip).payload(drag).build()
  );
  f.pump();

  Widget text = f.find(card, "rzText");
  Widget bodyRow = f.find(card, "rzBody");
  assert(text.components.size.maxWidth == float.infinity);
  assert(text.components.size.width.mode == SizingMode.fraction);
  assert(bodyRow.components.size.height.mode == SizingMode.fraction);
}
