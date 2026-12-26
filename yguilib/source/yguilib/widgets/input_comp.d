module yguilib.widgets.input_comp;
import std.typecons : Nullable;
import yguilib.commands.registry : CommandRegistry, CommandStateModel;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : KeyChord;
import yguilib.internal.serhelpers : SerIgnore;
import yguilib.model : ModelTracker;
import yguilib.widgets.widget : Widget, WidgetComponent;

/**
 * participates in focus loop
 *
 * A widget is focusable when it has `Focus`, `skip` is false, it is not
 * released, and it and all its ancestors are visible and `inputEnabled`. Only
 * widgets inside the current focus scope (see `modalRoot`) count.
 */
final class Focus : WidgetComponent {
  /// currently in focus, mark one control with true to mark the first focused
  /// item. Only one widget can be focused between focusRoots
  /// Kept in sync by FocusSystem; a widget marked before any focus exists is
  /// focused by the first Tab in its scope.
  bool focused;
  /// Focused by keyboard or API, so that the focus shows. Written only by
  /// FocusSystem.
  bool focusVisible;
  /// does not participate in focus loop, cannot be focused
  bool skip;
  /// Focusable by a pointer press and by the API, but left out of the Tab and
  /// F6 cycles and not restored as the last focused member of a group.
  bool noTabStop;
  /// focus is cycling between all the widgets from this root to the next
  /// in hierarchy, marks the focus group start.
  /// A widget belongs to its nearest `focusRoot` ancestor-or-self inside the
  /// scope (the scope root is an implicit group). Tab/Shift+Tab cycle inside
  /// a group, F6/Shift+F6 move between non-empty groups. A hidden or
  /// disabled widget removes its whole subtree, nested groups included.
  /// The root itself is a member unless `skip` is set.
  bool focusRoot;
  /// disables other focus groups up the tree, e.g. when a modal popup/dialog
  /// is displayed it's root widget has Focus component with modalRoot = true,
  /// so that controls below it cannot be focused while it's visible.
  /// The scope is the last active (effectively visible and input-enabled)
  /// `modalRoot` in pre-order, else the window root.
  bool modalRoot;
  /// optional label to set focus to a named focus group (it does not reuse
  /// Widget name to have flexibility. Used with `focusRoot` (or on the scope
  /// root) by `FocusControl.focusGroupWithName`.
  string focusGroupName;
  /// View event id sent when this widget gains focus (null = none).
  EventId focusIn;
  /// View event id sent when this widget loses focus (null = none).
  EventId focusOut;
}

/**
 * Marks the default button of a dialog: a widget with a `PressAction` that
 * Enter presses while its dialog is shown, whatever is focused, except a
 * focused button that takes Enter itself (see `PressAction.yieldsEnter`).
 * Ignored while hidden or disabled, and outside of an active
 * `Focus.modalRoot`. Processed by `KeyActivationSystem`.
 */
final class DefaultButton : WidgetComponent {
}

/// Turns keys into view events while the widget is focused; the widget also
/// needs `Focus`.
final class KeyboardEvent : WidgetComponent {
  /// Sent without payload when Enter or Space is released after being pressed
  /// on the focused widget (null = none). Space works only after keyboard or
  /// API focus (`FocusControl.getFocusVisible`). It can share an id with
  /// `MouseEvent.click` if its handler ignores the payload.
  EventId activate;
}

/// Turns keys into view events for a control.
final class KeyEvents : WidgetComponent {
  /// Key and the view event it sends, without payload.
  static struct Binding {
    KeyChord chord;
    EventId event;
    /// False: a repeated key is consumed without an event.
    bool repeats;
  }
  Binding[] bindings;
  /// Sent for a key down that types a character, without Ctrl, Alt or Gui,
  /// that none of `bindings` matches (null = off), also when it repeats. The
  /// payload is a `Keycode` whose value is the code point typed in the current
  /// layout, so Shift gives upper case. The space counts; control, function,
  /// arrow and keypad keys do not. The key does not reach `anyKey`.
  EventId typed;
  /// Sent without payload for a key down that none of `bindings` matches,
  /// whatever its modifiers (null = off). A repeated key is consumed without
  /// an event. Keys that are only modifiers or locks (Shift, Ctrl, Alt, Gui,
  /// Caps Lock and so on) are ignored. With `capturesFocused` it also takes
  /// Tab and F6 from the focus navigation while the focus is inside.
  EventId anyKey;
  /// Takes the keys before controllers while the focus is inside.
  bool capturesFocused;
  /// Gets the keys while no other control claims them.
  bool worksUnfocused;
  /// Preferred over other unfocused controls; kept by the view.
  bool isPreferred;
  /// False: ignored, keys are not consumed.
  bool isActive = true;
  /// Widget that sends the event (null = the owner of the component).
  @SerIgnore Widget target;
}

/**
 * Alt+key shortcut of a control. Put it on the widget whose `TextLabel` shows
 * the key: while Alt is held, the letter is underlined there. A key that is not
 * in the caption works without a hint. Processed by `AccessKeySystem`.
 *
 * It works while the target is visible, enabled and inside the focus scope (see
 * `Focus.modalRoot`), so each dialog has its own set of keys. If several
 * controls in the scope share a key, it moves the focus between them and
 * activates none.
 */
final class AccessKey : WidgetComponent {
  /// What the key does with the target.
  enum Action {
    /// Focuses it (if it can be focused) and presses it as Enter does.
    activate,
    /// Only focuses it, e.g. for the label of a text field.
    focus,
  }
  /// Lower-case ASCII letter or digit.
  char key = '\0';
  Action action;
  /// The control (null = the owner of the component).
  @SerIgnore Widget target;
  /// The key works now and Alt is held: the letter is underlined. Written only
  /// by `AccessKeySystem`.
  bool isShown;

  /// Returns a component that activates `target` (null = its owner). `key` is
  /// an ASCII letter or digit.
  static AccessKey activating(char key, Widget target) {
    return fromAction(key, Action.activate, target);
  }

  /// Returns a component that focuses `target` (null = its owner). `key` is an
  /// ASCII letter or digit.
  static AccessKey focusing(char key, Widget target) {
    return fromAction(key, Action.focus, target);
  }

  /// Returns true if `key` can be an access key: an ASCII letter or digit.
  static bool isValidKey(char key) nothrow @safe @nogc {
    import std.ascii : isAlphaNum;

    return isAlphaNum(key);
  }

private:
  static AccessKey fromAction(char key, Action action, Widget target) {
    import std.ascii : toLower;

    assert(isValidKey(key), "an access key is an ASCII letter or digit");
    auto comp = new AccessKey();
    comp.key = cast(char) toLower(key);
    comp.action = action;
    comp.target = target;
    return comp;
  }
}

/**
 * Whether a widget or a control inside it is pressed, for a pressed look. Put
 * it on the view root; `InputSystem` and `KeyActivationSystem` set the nearest
 * one at or above the pressed widget and request an update when it changes.
 * The view reads it in its `update()`.
 */
final class PressState : WidgetComponent {
  /// The primary button is held and the pointer is over the pressed widget.
  /// Written only by `InputSystem`.
  bool byMouse;
  /// The activation key of the focused widget or of the default button is
  /// held. Written only by `KeyActivationSystem`.
  bool byKey;

  bool isPressed() const nothrow @safe @nogc {
    return byMouse || byKey;
  }
}

/**
 * Whether the pointer is over a widget or a control inside it, for a hovered
 * look. A widget without one at or above it shows no hover. `InputSystem` sets
 * the nearest one at or above the topmost input widget under the pointer (none
 * if that is disabled) and requests an update when it changes.
 */
final class HoverState : WidgetComponent {
  /// Written only by `InputSystem`.
  bool isHovered;

package(yguilib):
  /// Set on every enter and cleared by `StateLookSystem`, which so notices an
  /// enter and leave within one loop step.
  bool wasEntered;
}

/// When a `PressAction` fires.
enum PressTrigger { release, press }

/// Auto-repeat of a `PressTrigger.press` action while it is held.
struct PressRepeat {
  bool enabled = false;
  /// Delay before the first repeated event.
  uint delayMs = 400;
  /// Interval between subsequent repeated events.
  uint intervalMs = 80;
}

/**
 * What a press of the widget does, by the primary mouse button (needs
 * `Widget.handleInput`) or by Enter/Space (needs `Focus`; Space only after
 * keyboard or API focus). Unlike `MouseEvent.click` and
 * `KeyboardEvent.activate` it can fire a command, fire on press and repeat.
 * Repeating pauses while the pointer is dragged off only if there is a
 * `PressState`. Processed by `PressActionSystem`.
 */
final class PressAction : WidgetComponent {
  /// View event without payload; null for none.
  EventId event;
  /// Command fired (`CommandSource.button`) instead of `event`; null for none.
  /// The widget mirrors its enabled state. Set it with `bindCommand`.
  EventId command;
  /// Registry `command` belongs to; null without a command.
  CommandRegistry commandRegistry;
  /// Watches the state of `command`; null without a command.
  Nullable!(ModelTracker!CommandStateModel) commandTracker;
  /// True if `command` is checkable: `StateLook.isChecked` follows it.
  bool isCheckable = false;
  PressTrigger trigger = PressTrigger.release;
  /// Needs `PressTrigger.press`.
  PressRepeat repeat;
  /// True: Enter presses the `DefaultButton` of the dialog, if it has one,
  /// instead of this focused widget; Space still presses this one.
  bool yieldsEnter = false;

  /// Fires `id` of `registry` instead of an event.
  void bindCommand(CommandRegistry registry, EventId id) {
    assert(registry !is null, "registry must not be null");
    assert(!id.isNull, "id must not be null");
    assert(event.isNull, "a PressAction has either a command or an event");
    command = id;
    commandRegistry = registry;
    isCheckable = registry.isCheckable(id);
    commandTracker =
      ModelTracker!CommandStateModel(registry.getStateModel());
  }
}

import yguilib.events.app_event : AppEvent;

/// Cursor capture mode applied while a button pressed on a widget is held.
enum CursorCapture {
  /// No capture: drag/release outside the window are not tracked.
  none,
  /// Captures the mouse to the window (SDL_CaptureMouse) while pressed so
  /// drag and release events are tracked outside window bounds.
  capture,
  /// Hides the cursor and enables relative mouse mode while pressed: drag
  /// events carry unbounded deltas in relX/relY while local/window
  /// coordinates stay at the press point; the cursor is warped back to the
  /// press point on release. Implies `capture`.
  lock,
}

final class MouseEvent : WidgetComponent {
  /// Parameter struct for `AppEventViewValue.pack`.
  struct PackParams {
    float localX = 0.0f;
    float localY = 0.0f;
    ubyte buttons = 0;
    bool inside = false;
    float relX = 0.0f;
    float relY = 0.0f;
    float windowX = 0.0f;
    float windowY = 0.0f;
    ubyte clicks = 0;

    PackParams* withLocalPos(float x, float y) {
      localX = x;
      localY = y;
      return &this;
    }

    PackParams* withButtons(ubyte b) {
      buttons = b;
      return &this;
    }

    PackParams* withInside(bool v) {
      inside = v;
      return &this;
    }

    PackParams* withRelPos(float x, float y) {
      relX = x;
      relY = y;
      return &this;
    }

    PackParams* withWindowPos(float x, float y) {
      windowX = x;
      windowY = y;
      return &this;
    }

    PackParams* withClicks(ubyte count) {
      clicks = count;
      return &this;
    }
  }

  /// Typed payload passed in `AppEvent.ViewData.payload` to avoid heap
  /// allocations during frequent mouse events.
  struct AppEventViewValue {
    /// Mouse button index (1=left, 2=middle, 3=right), 0 for motion.
    ubyte buttons;
    /// True if the cursor is inside the widget's hit area.
    bool inside;
    /// Clicks in a row of a button event: 1 for a single click, 2 for a double
    /// one; 0 if the event is not from a button.
    ubyte clicks;
    /// Cursor X in widget-local space (origin = widget rect left-top).
    float localX = 0.0f;
    /// Cursor Y in widget-local space (origin = widget rect left-top).
    float localY = 0.0f;
    /// Relative X motion since last mouse event.
    float relX = 0.0f;
    /// Relative Y motion since last mouse event.
    float relY = 0.0f;
    /// Cursor X in window space.
    float windowX = 0.0f;
    /// Cursor Y in window space.
    float windowY = 0.0f;
    /// Scale ratio of a `pinch` event; 1 otherwise.
    float pinchScale = 1.0f;

    /// Constructs from cursor coordinates and button state.
    static AppEventViewValue packLocal(
      float localX,
      float localY,
      ubyte buttons,
      bool inside
    ) {
      PackParams p;
      p.localX = localX;
      p.localY = localY;
      p.buttons = buttons;
      p.inside = inside;
      return pack(p);
    }

    /// Constructs from `PackParams`.
    static AppEventViewValue pack(in PackParams p) {
      AppEventViewValue val;
      val.buttons = p.buttons;
      val.inside = p.inside;
      val.localX = p.localX;
      val.localY = p.localY;
      val.relX = p.relX;
      val.relY = p.relY;
      val.windowX = p.windowX;
      val.windowY = p.windowY;
      val.clicks = p.clicks;
      return val;
    }
  }

  /// view.value contains button index, inside flag, and local coordinates.
  EventId mouseDown;
  /// Sent on mouse button release to the widget that previously received
  /// mouseDown.
  EventId mouseUp;
  /// Sent after mouseUp when the primary button is released over the widget
  /// it was pressed on, not covered by another hittable widget. Same payload
  /// as mouseUp. A double click sends it twice, with `clicks` 1 and then 2.
  EventId click;
  /// mouse entered widget abs rect, mouseMove is sent together with enter/leave
  /// events
  EventId mouseEnter;
  /// mouse was over the widget abs rect and left
  EventId mouseLeave;
  /// mouse is moving over widget abs rect.
  /// NOTE: mouseMove is not sent when outside the widget even after mouseDown.
  EventId mouseMove;
  /// Sent on mouse motion while a button pressed on this widget is held down
  /// (continues firing even when cursor moves outside the widget).
  EventId mouseDrag;
  /// Sent on mouse wheel scroll over the widget (or a descendant);
  /// relX/relY carry wheel x/y deltas.
  EventId mouseWheel;
  /// Sent on a pinch over the widget (or a descendant), routed like
  /// `mouseWheel`; `pinchScale` is the ratio since the previous event and
  /// relX/relY the motion of the fingers' centroid.
  EventId pinch;
  /// Cursor capture mode while a button pressed on this widget is held
  /// down; see `CursorCapture`.
  CursorCapture cursorCapture = CursorCapture.none;
}

/**
 * Marks a widget (such as a 3D viewport or game canvas) as supporting
 * persistent viewport capture mode (`UiSystem.enterCapturedMode`).
 */
final class ViewportCapture : WidgetComponent {
  /// Input context name pushed while captured; empty uses
  /// `capturedInputContext` (`"captured"`).
  string contextName;
  /// When true, a left-button press on this widget requests entering
  /// captured mode.
  bool captureOnClick;
  /// View event id sent to this widget when capture starts (null = none).
  EventId captureEntered;
  /// View event id sent to this widget when capture ends (null = none).
  EventId captureLeft;
}

unittest {
  // packLocal
  auto localVal = MouseEvent.AppEventViewValue.packLocal(12.5f, 34.0f, 1, true);
  assert(localVal.localX == 12.5f);
  assert(localVal.localY == 34.0f);
  assert(localVal.buttons == 1);
  assert(localVal.inside);
  assert(localVal.relX == 0.0f);
  assert(localVal.relY == 0.0f);
  assert(localVal.windowX == 0.0f);
  assert(localVal.windowY == 0.0f);
  assert(localVal.clicks == 0);

  // pack with PackParams fluent builder and round-trip via ViewPayload
  import yguilib.events.payload : ViewPayload;

  MouseEvent.PackParams params;
  params.withLocalPos(10.0f, 20.0f)
    .withButtons(2)
    .withInside(false)
    .withRelPos(-3.5f, 4.5f)
    .withWindowPos(100.0f, 200.0f)
    .withClicks(2);
  auto packed = MouseEvent.AppEventViewValue.pack(params);
  ViewPayload vp;
  vp.set(packed);
  auto unpacked = vp.get!(MouseEvent.AppEventViewValue)();
  assert(unpacked.localX == 10.0f);
  assert(unpacked.localY == 20.0f);
  assert(unpacked.buttons == 2);
  assert(!unpacked.inside);
  assert(unpacked.relX == -3.5f);
  assert(unpacked.relY == 4.5f);
  assert(unpacked.windowX == 100.0f);
  assert(unpacked.windowY == 200.0f);
  assert(unpacked.clicks == 2);

  // Focus, DefaultButton, KeyboardEvent defaults
  auto focus = new Focus();
  assert(!focus.focused && !focus.skip && !focus.focusRoot);
  auto defBtn = new DefaultButton();
  assert(defBtn !is null);
  auto kb = new KeyboardEvent();
  assert(kb.activate.isNull);
  assert(new KeyEvents().anyKey.isNull);
  assert(new KeyEvents().typed.isNull);
  auto vc = new ViewportCapture();
  assert(vc.contextName.length == 0);
  assert(!vc.captureOnClick);
  assert(vc.captureEntered.isNull);
  assert(vc.captureLeft.isNull);
}
