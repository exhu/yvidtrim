/**
 * Tests of access keys (`AccessKey`) with controls in a running `UiSystemImpl`:
 * matching, activation, focus, and the letters shown while Alt is held (GL).
 */
module yguilib.internal.access_key_test;

version (unittest):

package(yguilib):

import yguilib.commands.registry : CommandDef, CommandInfo, KeyBinding;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.checkbox : CheckboxBuilder;
import yguilib.controls.checkbox_model : CheckboxStateModel;
import yguilib.controls.dialog : closeDialog, DialogCardBuilder, showDialog;
import yguilib.controls.message_box : MessageBoxBuilder, MessageBoxButtons,
  MessageBoxEvents, MessageBoxResult;
import yguilib.controls.options : ActivationOptions, ControlOptions;
import yguilib.controls.popup_menu : PopupMenu, PopupMenuBuilder,
  PopupMenuItem;
import yguilib.controls.register : registerStandardControls;
import yguilib.controls.text_input : TextInputBuilder;
import yguilib.controls.ui_layers : UiLayers, UiLayersBuilder;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.internal.theme_test : CountingSystem;
import yguilib.internal.uisystem_impl : UiSystemImpl;
import yguilib.model : ModelTracker;
import yguilib.render.internal.gl_test_util : GlTestWindow, bounds, PixelBox;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.input_comp : AccessKey, PressTrigger;
import yguilib.widgets.text_edit_comp : TextEditModel;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;

/// Records what no control consumed.
final class RecordingController : DefaultController {
  /// Ids of the view events and commands.
  EventId[] ids;
  /// Key down and text events.
  size_t inputs;

  this(UiSystemImpl ui) {
    assert(ui !is null, "ui must not be null");
    super(ui);
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.view) {
      ids ~= ev.getView().id;
    } else if (ev.getKind() == AppEvent.Kind.user) {
      ids ~= ev.getUser().id;
    } else if (ev.getKind() == AppEvent.Kind.keyDown ||
        ev.getKind() == AppEvent.Kind.textInput) {
      inputs++;
    }
    return super.handleEvent(ev);
  }
}

/// A window with the UI layers, the standard controls and helpers that send
/// keys through the event loop.
struct AccessKeyTestBed {
  GlTestWindow window;
  UiSystemImpl ui;
  UiLayers layers;
  RecordingController recorder;
  CountingSystem counter;

  @disable this();
  @disable this(this);

  this(string title) {
    window = GlTestWindow(title);
    ui = new UiSystemImpl(window.getWindow());
    counter = new CountingSystem();
    ui.registerWidgetSystem(counter);
    UiLayersBuilder lb;
    layers = lb.rootRect(RectF(0, 0, 320, 240)).build(ui);
    window.getWindow().rootWidget = layers.root;
    recorder = new RecordingController(ui);
    ui.pushController(recorder);
    registerStandardControls(ui);
    step();
  }

  void destroy() {
    window.endTargets();
    window.destroy();
  }

  void step() {
    ui.runQueuedSteps();
  }

  void send(AppEvent ev) {
    ui.sendAppEvent(ev);
    step();
  }

  void sendKey(AppEvent.Kind kind, in AppEvent.KeyData k) {
    send(AppEvent.keyEvent(kind, k));
  }

  /// Alt down as SDL may report it: without Alt in the modifiers.
  void altDown() {
    sendKey(AppEvent.Kind.keyDown, altKey(0));
  }

  /// Alt up with Alt still in the modifiers.
  void altUp() {
    sendKey(AppEvent.Kind.keyUp, altKey(Keymod.lalt));
  }

  void down(char key, ushort mods) {
    sendKey(AppEvent.Kind.keyDown, letterKey(key, mods, false));
  }

  void repeat(char key, ushort mods) {
    sendKey(AppEvent.Kind.keyDown, letterKey(key, mods, true));
  }

  void up(char key, ushort mods) {
    sendKey(AppEvent.Kind.keyUp, letterKey(key, mods, false));
  }

  void type(string text) {
    send(AppEvent.textEvent(
      AppEvent.Kind.textInput, AppEvent.TextData(0, text)
    ));
  }

  void loseWindowFocus() {
    send(AppEvent.windowEvent(
      AppEvent.Kind.windowFocusLost, AppEvent.WindowData(0, 0, 0)
    ));
  }

  /// Presses and releases `key`; returns the events that this sent.
  EventId[] tapWithMods(char key, ushort mods) {
    recorder.ids = null;
    down(key, mods);
    up(key, mods);
    return takeIds();
  }

  /// Presses and releases left Alt+`key`; returns the events that this sent.
  EventId[] tap(char key) {
    return tapWithMods(key, Keymod.lalt);
  }

  EventId[] takeIds() {
    auto result = recorder.ids;
    recorder.ids = null;
    return result;
  }

  EventId evId(string name) {
    return ui.getEvents().register(name);
  }

  /// A button in row `row` of `parent`, sending `event`.
  Widget makeButton(Widget parent, int row, char key, EventId event) {
    ButtonBuilder b;
    return b.name("button").text("Copy").accessKey(key)
      .activation(ActivationOptions.fromAction(event))
      .build(ui, parent, rowRect(row));
  }

  static RectF rowRect(int row) {
    return RectF(10, 5 + row * 36, 120, 30);
  }
}

AppEvent.KeyData altKey(ushort mods) {
  return AppEvent.KeyData(0, Keycode.lalt, Scancode.lalt, mods, false);
}

/// `key` is a lower-case letter.
AppEvent.KeyData letterKey(char key, ushort mods, bool repeat) {
  return AppEvent.KeyData(
    0, cast(Keycode) key, cast(Scancode)(Scancode.a + (key - 'a')), mods,
    repeat
  );
}

// Exactly Alt matches, on both sides; one event per press, whatever the
// repeats. Lock keys do not matter.
unittest {
  auto t = AccessKeyTestBed("test_access_key_mods");
  scope (exit) t.destroy();
  const copy = t.evId("test.copy");
  auto button = t.makeButton(t.layers.content, 0, 'C', copy);
  t.step();
  assert(button.components.accessKey.key == 'c');

  assert(t.tap('c') == [copy]);
  assert(t.ui.getFocusedWidget() is button);
  assert(t.tapWithMods('c', Keymod.ralt) == [copy]);
  assert(t.tapWithMods('c', Keymod.lalt | Keymod.caps | Keymod.num) == [copy]);
  assert(t.recorder.inputs == 0, "the key must be consumed");
  foreach (mods; [
    Keymod.none, Keymod.lctrl | Keymod.lalt, Keymod.lshift | Keymod.lalt,
    Keymod.lgui | Keymod.lalt, Keymod.mode, Keymod.mode | Keymod.ralt
  ]) {
    assert(t.tapWithMods('c', cast(ushort) mods).length == 0);
  }
  assert(t.recorder.inputs == 6);
  assert(t.tap('d').length == 0);
  assert(t.recorder.inputs == 7, "a key without a control goes on");

  // Held: pressed look, no event until the release, which may come after Alt.
  t.down('c', Keymod.lalt);
  assert(button.components.pressState.byKey);
  t.repeat('c', Keymod.lalt);
  t.altUp();
  t.repeat('c', 0);
  assert(t.takeIds().length == 0 && t.recorder.inputs == 7);
  t.up('c', 0);
  assert(!button.components.pressState.byKey);
  assert(t.takeIds() == [copy]);
}

// AltGr has the scancode of the right Alt but is not Alt.
unittest {
  auto t = AccessKeyTestBed("test_access_key_altgr");
  scope (exit) t.destroy();
  auto button = t.makeButton(t.layers.content, 0, 'c', t.evId("test.copy"));
  t.step();
  t.sendKey(AppEvent.Kind.keyDown, AppEvent.KeyData(
    0, Keycode.mode, Scancode.ralt, 0, false
  ));
  assert(!button.components.accessKey.isShown);
  t.sendKey(AppEvent.Kind.keyDown, AppEvent.KeyData(
    0, Keycode.ralt, Scancode.ralt, 0, false
  ));
  assert(button.components.accessKey.isShown);
}

// Hidden and disabled controls, also by an ancestor, do nothing; a dialog hides
// the keys of the window below it. A button that cannot be focused works.
unittest {
  auto t = AccessKeyTestBed("test_access_key_scope");
  scope (exit) t.destroy();
  const below = t.evId("test.below");
  const inside = t.evId("test.inside");
  auto button = t.makeButton(t.layers.content, 0, 'c', below);
  DialogCardBuilder cb;
  auto card = cb.name("card").size(200, 120).build(t.ui, t.layers.dialogLayer);
  ButtonBuilder b;
  auto dialogButton = b.name("inside").accessKey('c')
    .activation(ActivationOptions.fromAction(inside))
    .options(ControlOptions().withFocusable(false))
    .build(t.ui, card, t.rowRect(0));
  t.makeButton(t.layers.content, 1, 'x', below);
  t.step();

  assert(t.tap('c') == [below]);
  button.visible = false;
  button.update(WidgetUpdateScope.layout);
  assert(t.tap('c').length == 0);
  button.visible = true;
  button.update(WidgetUpdateScope.layout);
  t.layers.content.inputEnabled = false;
  t.layers.content.update(WidgetUpdateScope.visuals);
  assert(t.tap('c').length == 0);
  t.layers.content.inputEnabled = true;
  t.layers.content.update(WidgetUpdateScope.visuals);

  // Alt is held while the dialog opens and closes.
  t.altDown();
  auto shown = &button.components.accessKey.isShown;
  auto shownInside = &dialogButton.components.accessKey.isShown;
  assert(*shown && !*shownInside);
  showDialog(t.ui, card);
  t.step();
  assert(!*shown && *shownInside);
  assert(t.tap('c') == [inside]);
  assert(t.tap('x').length == 0);
  closeDialog(t.ui, card);
  t.step();
  assert(*shown && !*shownInside);

  // Disabled while the key is held.
  t.down('c', Keymod.lalt);
  button.inputEnabled = false;
  button.update(WidgetUpdateScope.visuals);
  t.up('c', Keymod.lalt);
  assert(t.takeIds().length == 0);
}

// A checkbox and a command button fire once, a `PressTrigger.press` button on
// key down. The key wins over a command binding.
unittest {
  static struct Commands {
    CommandDef save;
    CommandDef other;
  }

  auto t = AccessKeyTestBed("test_access_key_controls");
  scope (exit) t.destroy();
  auto reg = t.ui.getCommands();
  const cmds = reg.registerSet!Commands("test.access", [
    CommandInfo("save", "Save"), CommandInfo("other", "Other"),
  ]);
  KeyBinding kb;
  kb.chord = KeyChord(Keycode.k, Scancode.k, Keymod.alt);
  kb.command = cmds.other.id;
  reg.bindKey(kb);

  const toggled = t.evId("test.toggled");
  const pressed = t.evId("test.pressed");
  auto model = new CheckboxStateModel();
  CheckboxBuilder cb;
  auto box = cb.name("keep").text("Keep").accessKey('K').model(model)
    .activation(ActivationOptions.fromAction(toggled))
    .build(t.ui, t.layers.content, t.rowRect(0));
  CheckboxBuilder pb;
  auto plain = pb.name("plain").accessKey('p').model(new CheckboxStateModel())
    .activation(ActivationOptions.fromAction(toggled))
    .build(t.ui, t.layers.content, t.rowRect(1));
  ButtonBuilder sb;
  sb.name("save").text("Save").accessKey('s')
    .activation(ActivationOptions.fromCommand(cmds.save))
    .build(t.ui, t.layers.content, t.rowRect(2));
  ButtonBuilder tb;
  tb.name("press").text("Down").accessKey('d').trigger(PressTrigger.press)
    .activation(ActivationOptions.fromAction(pressed))
    .build(t.ui, t.layers.content, t.rowRect(3));
  t.step();

  assert(t.tap('k') == [toggled]);
  assert(t.ui.getFocusedWidget() is box);
  assert(t.tap('p') == [toggled], "the label without a caption is hidden");
  assert(t.ui.getFocusedWidget() is plain);
  assert(t.tap('s') == [cmds.save.id]);
  t.down('d', Keymod.lalt);
  assert(t.takeIds() == [pressed]);
  t.up('d', Keymod.lalt);
  assert(t.takeIds().length == 0);

  model.setEnabled(false);
  t.ui.sendAppEvent(AppEvent.makeNoRepeatUpdate());
  t.step();
  assert(t.tap('k') == [cmds.other.id]);
}

// Controls with the same key: each press focuses the next one, skipping what
// cannot be focused. A label and its control are one match.
unittest {
  auto t = AccessKeyTestBed("test_access_key_cycle");
  scope (exit) t.destroy();
  const ev = t.evId("test.ev");
  auto first = t.makeButton(t.layers.content, 0, 'c', ev);
  ButtonBuilder b;
  b.name("fixed").accessKey('c').activation(ActivationOptions.fromAction(ev))
    .options(ControlOptions().withFocusable(false))
    .build(t.ui, t.layers.content, t.rowRect(1));
  auto last = t.makeButton(t.layers.content, 2, 'c', ev);
  auto label = WidgetBuilder.make(t.ui)
    .parent(t.layers.content)
    .name("label")
    .rect(RectF(150, 5, 60, 20))
    .fixedSize(60, 20)
    .text("Copy")
    .component(AccessKey.focusing('c', last))
    .build();
  t.step();
  foreach (expected; [first, last, first, last]) {
    assert(t.tap('c').length == 0);
    assert(t.ui.getFocusedWidget() is expected);
  }

  first.visible = false;
  first.update(WidgetUpdateScope.layout);
  t.layers.content.getChildren()[1].visible = false;
  t.layers.content.getChildren()[1].update(WidgetUpdateScope.layout);
  assert(t.tap('c') == [ev], "only one is left");
  last.components.accessKey = null;
  t.ui.clearFocus();
  assert(t.tap('c').length == 0, "the label only focuses");
  assert(t.ui.getFocusedWidget() is last);
  assert(label.components.accessKey.target is last);
}

// The label of a text field focuses it, and the letter is not typed. An edited
// field commits before the event of a pressed button.
unittest {
  auto t = AccessKeyTestBed("test_access_key_text");
  scope (exit) t.destroy();
  const edited = t.evId("test.edited");
  const ok = t.evId("test.ok");
  auto tracker = ModelTracker!TextEditModel(new TextEditModel());
  TextInputBuilder tb;
  auto field = tb.name("field").tracker(tracker).editedEvent(edited)
    .contextMenu(false).build(t.ui, t.layers.content, t.rowRect(0));
  auto label = WidgetBuilder.make(t.ui)
    .parent(t.layers.content)
    .name("label")
    .rect(t.rowRect(1))
    .fixedSize(120, 30)
    .text("Title")
    .component(AccessKey.focusing('t', field))
    .build();
  t.makeButton(t.layers.content, 2, 'o', ok);
  t.step();
  auto edit = field.components.textEdit;

  t.altDown();
  assert(label.components.accessKey.isShown);
  t.down('t', Keymod.lalt);
  assert(t.ui.getFocusedWidget() is field);
  t.type("t");
  t.altUp();
  t.repeat('t', 0);
  t.type("t");
  assert(edit.getDisplayText() == "");
  // The next key is typed even before the letter goes up.
  t.down('a', 0);
  t.type("a");
  t.up('t', 0);
  t.down('t', 0);
  t.type("t");
  assert(edit.getDisplayText() == "at" && edit.isEditing());
  t.takeIds();

  assert(t.tap('o') == [edited, ok]);

  // Losing the window focus forgets the held letter.
  t.down('t', Keymod.lalt);
  t.loseWindowFocus();
  t.ui.focusWidget(field);
  t.type("x");
  assert(edit.isEditing());
}

// An open popup menu and a captured viewport turn the keys off. Alt going up
// while a menu is open is noticed.
unittest {
  auto t = AccessKeyTestBed("test_access_key_menu");
  scope (exit) t.destroy();
  auto button = t.makeButton(t.layers.content, 0, 'c', t.evId("test.copy"));
  auto view = WidgetBuilder.make(t.ui)
    .parent(t.layers.content)
    .name("viewport")
    .rect(t.rowRect(2))
    .viewportCapture("", false)
    .build();
  PopupMenuBuilder mb;
  PopupMenuItem item;
  item.label = "Item";
  PopupMenu menu = mb.name("menu").items([item]).build(t.ui);
  t.step();
  auto shown = &button.components.accessKey.isShown;

  t.altDown();
  assert(*shown);
  menu.open(PointF(150, 100));
  t.step();
  assert(!*shown);
  assert(t.tap('c').length == 0);
  menu.close();
  t.step();
  assert(*shown);
  menu.open(PointF(150, 100));
  t.altUp();
  menu.close();
  t.step();
  assert(!*shown);

  t.ui.enterCapturedMode(view);
  t.altDown();
  assert(!*shown);
  assert(t.tap('c').length == 0);
  t.ui.leaveCapturedMode();
  // Leaving by a call renders nothing by itself.
  t.layers.content.update(WidgetUpdateScope.visuals);
  t.step();
  assert(*shown);
}

// Alt shows and hides the letters; so do Alt+Tab and another modifier. Alt
// without access keys repaints nothing.
unittest {
  auto t = AccessKeyTestBed("test_access_key_reveal");
  scope (exit) t.destroy();
  t.step();
  const int before = t.counter.renders;
  t.altDown();
  t.altUp();
  assert(t.counter.renders == before);

  auto button = t.makeButton(t.layers.content, 0, 'c', t.evId("test.copy"));
  auto off = t.makeButton(t.layers.content, 1, 'd', t.evId("test.copy"));
  off.inputEnabled = false;
  t.step();
  auto shown = &button.components.accessKey.isShown;
  const int layouts = t.counter.layouts;
  const int renders = t.counter.renders;
  assert(!*shown);
  t.altDown();
  assert(*shown && !off.components.accessKey.isShown);
  assert(t.counter.renders == renders + 1);
  t.altUp();
  assert(!*shown);
  assert(t.counter.renders == renders + 2 && t.counter.layouts == layouts);

  t.altDown();
  t.loseWindowFocus();
  assert(!*shown);
  t.altDown();
  t.sendKey(AppEvent.Kind.keyDown, AppEvent.KeyData(
    0, Keycode.lctrl, Scancode.lctrl, Keymod.lalt, false
  ));
  assert(!*shown, "Ctrl+Alt is no access key");
  t.sendKey(AppEvent.Kind.keyUp, AppEvent.KeyData(
    0, Keycode.lctrl, Scancode.lctrl, Keymod.lalt | Keymod.lctrl, false
  ));
  assert(*shown);

  // Released while shown.
  t.ui.releaseWidget(button);
  t.altUp();
}

// The underline is under the letter, below the baseline, in the color of the
// caption, and gone after Alt.
unittest {
  auto t = AccessKeyTestBed("test_access_key_underline");
  scope (exit) t.destroy();
  enum int left = 20;
  enum int top = 40;
  // Without descenders, so that only the underline is below the baseline.
  auto label = WidgetBuilder.make(t.ui)
    .parent(t.layers.content)
    .name("label")
    .rect(RectF(left, top, 200, 40))
    .fixedSize(200, 40)
    .bg(ColorF(0, 0, 0, 1))
    .text("Hidden dumb")
    .textColor(ColorF(1, 0, 0, 1))
    .fontSize(16)
    .component(AccessKey.activating('d', null))
    .build();
  t.step();
  auto r = t.window.getRenderer();
  auto font = r.font(16, null);
  const int below = top + font.getAscent();
  PixelBox underline() {
    return bounds(left, below, 200, 12, 0);
  }

  assert(underline().empty());
  t.altDown();
  assert(label.components.accessKey.isShown);
  const PixelBox box = underline();
  assert(!box.empty());
  assert(box.y0 == below + 1 && box.y1 == below + 1);
  const int x0 = left + cast(int) r.measureTextWithFont("Hidden ", font).x;
  const int x1 = left + cast(int) r.measureTextWithFont("Hidden d", font).x;
  assert(box.x0 == x0 && box.x1 == x1 - 1);
  t.altUp();
  assert(underline().empty());

  // A key that is not in the caption has no hint.
  label.components.accessKey = AccessKey.activating('z', null);
  t.altDown();
  assert(label.components.accessKey.isShown && underline().empty());
}

// Alt+letter in a message box gives the same result as the plain letter, for
// every button set. OK and Cancel have neither.
unittest {
  import std.traits : EnumMembers;

  /// Records the results of the message boxes.
  static final class ResultController : DefaultController {
    MessageBoxResult[] results;
    MessageBoxEvents events;

    this(UiSystemImpl ui) {
      assert(ui !is null, "ui must not be null");
      super(ui);
      events = ui.getEvents().set!MessageBoxEvents();
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (events.result.matches(ev)) {
        results ~= events.result.payload(ev);
        return HandleResult.consumed();
      }
      return super.handleEvent(ev);
    }
  }

  auto t = AccessKeyTestBed("test_access_key_message_box");
  scope (exit) t.destroy();
  auto ctrl = new ResultController(t.ui);
  t.ui.pushController(ctrl);

  foreach (buttons; EnumMembers!MessageBoxButtons) {
    MessageBoxBuilder b;
    Widget card = b.buttons(buttons).helpButton(true)
      .build(t.ui, t.layers.dialogLayer);

    /// Shows the box and returns the results of pressing `key`.
    MessageBoxResult[] resultsFromKey(char key, ushort mods) {
      showDialog(t.ui, card);
      t.step();
      ctrl.results = null;
      t.tapWithMods(key, mods);
      closeDialog(t.ui, card);
      t.step();
      return ctrl.results;
    }

    size_t working = 0;
    foreach (i; 0 .. 26) {
      const char key = cast(char)('a' + i);
      const plain = resultsFromKey(key, Keymod.none);
      assert(resultsFromKey(key, Keymod.lalt) == plain);
      assert(plain.length <= 1);
      working += plain.length;
    }
    Widget row;
    foreach (child; card.getChildren()) {
      if (child.name == "messageBoxButtons") {
        row = child;
        break;
      }
    }
    assert(row !is null);
    size_t withKey = 0;
    foreach (button; row.getChildren()) {
      const bool isPlain = button.name == "messageBoxOkBtn" ||
        button.name == "messageBoxCancelBtn";
      assert((button.components.accessKey is null) == isPlain, button.name);
      withKey += !isPlain;
    }
    assert(working == withKey);
    t.ui.releaseWidget(card);
  }
}
