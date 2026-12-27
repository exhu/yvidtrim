/**
 * input_modes_controller.d - Page 16 controller driving the captured-viewport
 * tactical arena, inventory/spellbook contexts, gamepad axes, and interactive
 * key rebinding with JSON override export/import.
 */
module guidemo.pages.input_modes_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage;
import guidemo.pages.input_modes_page : InputModesCommands, InputModesOverlay,
  InputModesPage, InputModesPageEvents, InputModesPageModel, arenaHeight,
  arenaSpellCount, arenaWidth, inventoryInputContext, rebindInputContext,
  rebindableCommandCount, spellbookPageCount, spellsInputContext;
import yguilib.commands.bindings_json : exportBindingOverridesJson,
  importBindingOverridesJson;
import yguilib.commands.context : InputMode, capturedInputContext;
import yguilib.commands.registry : CommandPayload, CommandPhase,
  CommandSource, InputBinding, InputTrigger;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.events.gamepad : GamepadAxis, GamepadButton;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.events.mouse : MouseButton, MouseChord;
import yguilib.events.payload : ViewEventDef;
import yguilib.model_store : ModelHandle;
import yguilib.timers : TimerId, TimerMode, invalidTimerId;
import yguilib.widgets.input_comp : MouseEvent;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext;

/// Parameters for constructing `InputModesPageController`.
alias InputModesPageControllerParams =
  PageControllerParams!(InputModesPage, ModelHandle!InputModesPageModel);

/// Controller driving Page 16 (Input Modes showcase).
final class InputModesPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref InputModesPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fCommands = params.page.getCommands();
    fEvents = params.ui.getEvents().set!InputModesPageEvents();
    fRebindCapture = new RebindCaptureSystem(
      fEvents.rebindCaptured, fEvents.rebindCancelled
    );
    params.ui.registerWidgetSystem(fRebindCapture);
    fDemo = params.getDemo();
    fPage = params.getModels();
    page = params.page;
    auto store = params.ui.getModelStore();
    foreach (slot; [
      fDemo.getSlotId(),
      fPage.getSlotId(),
      params.ui.getInputState().getSlotId(),
      params.ui.getCommands().getBindingsModel().getSlotId(),
    ]) {
      if (!slot.isNull) {
        store.watchController(slot, this);
      }
    }
    syncPageStatus(fDemo, DemoPage.inputModes, page.formatStatus());
  }

  invariant {
    assert(page !is null);
    assert(fRebindCapture !is null);
  }

  override void onPop() {
    cleanupActiveModes();
    getUiSystem().unregisterWidgetSystem(fRebindCapture);
    super.onPop();
  }

  override void onModelsChanged() {
    if (!isPageActive(fDemo.get(), DemoPage.inputModes)) {
      cleanupActiveModes();
    }
    syncPageStatus(fDemo, DemoPage.inputModes, page.formatStatus());
  }

  override Effects onTimer(TimerId id, float dt) {
    if (id != animTimer) {
      return Effects();
    }
    const float dtSec = clampFloat(dt, 0.0f, 0.1f);
    stepArenaSimulation(dtSec);
    if (!needsAnimation()) {
      stopAnimTimer();
    }
    return Effects();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (!isPageActive(fDemo.get(), DemoPage.inputModes)) {
      return super.handleEvent(ev);
    }
    const auto kind = ev.getKind();
    if (kind == AppEvent.Kind.keyDown) {
      return handleKeyDown(ev);
    }
    if (kind == AppEvent.Kind.gamepadAxisMotion) {
      return handleGamepadAxis(ev);
    }
    if (kind == AppEvent.Kind.view) {
      return handleViewEvent(ev);
    }
    return super.handleEvent(ev);
  }

private:
  enum float playerSpeed = 210.0f;
  enum float padAimSpeed = 280.0f;
  enum float stickDeadzone = 0.15f;
  enum float arenaMargin = 20.0f;

  HandleResult handleKeyDown(in AppEvent ev) {
    const auto k = ev.getKeyData();
    if (k.repeat) {
      return super.handleEvent(ev);
    }
    const KeyChord enterKey = KeyChord(
      Keycode.return_, Scancode.return_, Keymod.none
    );
    if (enterKey.matches(k) &&
        getUiSystem().getFocusedWidget() is page.getArenaViewport() &&
        getUiSystem().getCapturedWidget() is null) {
      getUiSystem().enterCapturedMode(page.getArenaViewport());
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

  HandleResult handleGamepadAxis(in AppEvent ev) {
    const auto a = ev.getGamepadAxis();
    const float val = absFloat(a.normalized) < stickDeadzone
      ? 0.0f
      : a.normalized;
    bool changed = false;
    switch (a.axis) {
    case GamepadAxis.leftX:
      changed = fPage.get().padLeftX != val;
      if (changed) {
        fPage.mutate((m) { m.padLeftX = val; });
      }
      break;
    case GamepadAxis.leftY:
      changed = fPage.get().padLeftY != val;
      if (changed) {
        fPage.mutate((m) { m.padLeftY = val; });
      }
      break;
    case GamepadAxis.rightX:
      changed = fPage.get().padRightX != val;
      if (changed) {
        fPage.mutate((m) { m.padRightX = val; });
      }
      break;
    case GamepadAxis.rightY:
      changed = fPage.get().padRightY != val;
      if (changed) {
        fPage.mutate((m) { m.padRightY = val; });
      }
      break;
    default:
      return super.handleEvent(ev);
    }
    if (changed) {
      ensureAnimTimer();
    }
    return HandleResult.consumed();
  }

  HandleResult handleViewEvent(in AppEvent ev) {
    const EventId id = ev.getView().id;
    if (id == fEvents.viewportEnter) {
      setCapturedState(true);
      return HandleResult.consumed();
    }
    if (id == fEvents.viewportLeave) {
      setCapturedState(false);
      return HandleResult.consumed();
    }
    if (id == fEvents.viewportMove) {
      return handleViewportRelativeMove(ev);
    }
    if (id == fEvents.enterCaptureBtn) {
      closeActiveOverlay();
      getUiSystem().enterCapturedMode(page.getArenaViewport());
      return HandleResult.consumed();
    }
    if (handleOverlayButtonEvents(id)) {
      return HandleResult.consumed();
    }
    if (fEvents.rebindCaptured.matches(ev)) {
      if (fPage.get().rebindTargetIndex >= 0) {
        applyRebindTrigger(fEvents.rebindCaptured.payload(ev));
      }
      return HandleResult.consumed();
    }
    if (id == fEvents.rebindCancelled) {
      cancelRebindListening(true);
      return HandleResult.consumed();
    }
    if (handleRebindButtonEvents(id)) {
      return HandleResult.consumed();
    }
    if (handleArenaCommandEvent(ev)) {
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

  HandleResult handleViewportRelativeMove(in AppEvent ev) {
    const auto val = ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
    if (val.relX == 0.0f && val.relY == 0.0f) {
      return HandleResult.consumed();
    }
    fPage.mutate((m) {
      m.aimX = clampFloat(
        m.aimX + val.relX, arenaMargin, arenaWidth - arenaMargin
      );
      m.aimY = clampFloat(
        m.aimY + val.relY, arenaMargin, arenaHeight - arenaMargin
      );
    });
    return HandleResult.consumed();
  }

  bool handleOverlayButtonEvents(EventId id) {
    if (id == fEvents.openInventoryBtn) {
      toggleInventory();
      return true;
    }
    if (id == fEvents.openSpellsBtn) {
      toggleSpells();
      return true;
    }
    if (id == fEvents.closeInventoryBtn) {
      closeInventory();
      return true;
    }
    if (id == fEvents.useItemBtn) {
      useInventoryItem("Use Item", CommandSource.button, CommandPhase.press);
      return true;
    }
    if (id == fEvents.closeSpellsBtn) {
      closeSpells();
      return true;
    }
    if (id == fEvents.prevSpellPageBtn) {
      stepSpellPage(-1, "Prev Spell Page", CommandSource.button);
      return true;
    }
    if (id == fEvents.nextSpellPageBtn) {
      stepSpellPage(1, "Next Spell Page", CommandSource.button);
      return true;
    }
    return false;
  }

  bool handleRebindButtonEvents(EventId id) {
    foreach (i; 0 .. rebindableCommandCount) {
      if (id == fEvents.rebindAt(i)) {
        beginRebindListening(i);
        return true;
      }
    }
    if (id == fEvents.resetDefaultsBtn) {
      cancelRebindListening(false);
      getUiSystem().getCommands().resetAllBindings();
      fPage.mutate((m) { m.rebindStatus = "All bindings reset to defaults."; });
      return true;
    }
    if (id == fEvents.exportJsonBtn) {
      exportOverrides();
      return true;
    }
    if (id == fEvents.importJsonBtn) {
      importOverrides();
      return true;
    }
    return false;
  }

  bool handleArenaCommandEvent(in AppEvent ev) {
    if (handleMovementCommand(ev)) {
      return true;
    }
    if (handleCombatCommand(ev)) {
      return true;
    }
    return handlePanelCommand(ev);
  }

  bool handleMovementCommand(in AppEvent ev) {
    CommandPayload p;
    if (fCommands.moveUp.matches(ev)) {
      p = fCommands.moveUp.payload(ev);
      setMoveFlag(0, p.phase == CommandPhase.press, "moveUp", p);
      return true;
    }
    if (fCommands.moveDown.matches(ev)) {
      p = fCommands.moveDown.payload(ev);
      setMoveFlag(1, p.phase == CommandPhase.press, "moveDown", p);
      return true;
    }
    if (fCommands.moveLeft.matches(ev)) {
      p = fCommands.moveLeft.payload(ev);
      setMoveFlag(2, p.phase == CommandPhase.press, "moveLeft", p);
      return true;
    }
    if (fCommands.moveRight.matches(ev)) {
      p = fCommands.moveRight.payload(ev);
      setMoveFlag(3, p.phase == CommandPhase.press, "moveRight", p);
      return true;
    }
    return false;
  }

  bool handleCombatCommand(in AppEvent ev) {
    static immutable string[arenaSpellCount] names = [
      "spell1", "spell2", "spell3", "spell4",
    ];
    foreach (i; 0 .. arenaSpellCount) {
      const auto def = fCommands.rebindableAt(i);
      if (def.matches(ev)) {
        castSpell(i, names[i], def.payload(ev));
        return true;
      }
    }
    if (fCommands.primaryFire.matches(ev)) {
      triggerFire(true, "primaryFire", fCommands.primaryFire.payload(ev));
      return true;
    }
    if (fCommands.secondaryFire.matches(ev)) {
      triggerFire(false, "secondaryFire", fCommands.secondaryFire.payload(ev));
      return true;
    }
    return false;
  }

  bool handlePanelCommand(in AppEvent ev) {
    if (fCommands.toggleInventory.matches(ev)) {
      recordCommand("toggleInventory", fCommands.toggleInventory.payload(ev));
      toggleInventory();
      return true;
    }
    if (fCommands.toggleSpells.matches(ev)) {
      recordCommand("toggleSpells", fCommands.toggleSpells.payload(ev));
      toggleSpells();
      return true;
    }
    if (fCommands.closeInventory.matches(ev)) {
      recordCommand("closeInventory", fCommands.closeInventory.payload(ev));
      closeInventory();
      return true;
    }
    if (fCommands.useItem.matches(ev)) {
      const auto p = fCommands.useItem.payload(ev);
      useInventoryItem("useItem", p.source, p.phase);
      return true;
    }
    if (fCommands.closeSpells.matches(ev)) {
      recordCommand("closeSpells", fCommands.closeSpells.payload(ev));
      closeSpells();
      return true;
    }
    if (fCommands.nextSpellPage.matches(ev)) {
      const auto p = fCommands.nextSpellPage.payload(ev);
      stepSpellPage(1, "nextSpellPage", p.source);
      return true;
    }
    if (fCommands.prevSpellPage.matches(ev)) {
      const auto p = fCommands.prevSpellPage.payload(ev);
      stepSpellPage(-1, "prevSpellPage", p.source);
      return true;
    }
    return false;
  }

  void setCapturedState(bool isCaptured) {
    fPage.mutate((m) {
      m.captured = isCaptured;
      if (!isCaptured) {
        m.moveUp = false;
        m.moveDown = false;
        m.moveLeft = false;
        m.moveRight = false;
      }
    });
    if (!needsAnimation()) {
      stopAnimTimer();
    }
  }

  void setMoveFlag(
    size_t dir, bool held, string cmdName, in CommandPayload p
  ) {
    fPage.mutate((m) {
      if (dir == 0) {
        m.moveUp = held;
      } else if (dir == 1) {
        m.moveDown = held;
      } else if (dir == 2) {
        m.moveLeft = held;
      } else {
        m.moveRight = held;
      }
      applyCommandLog(m, cmdName, p);
    });
    if (needsAnimation()) {
      ensureAnimTimer();
    } else {
      stopAnimTimer();
    }
  }

  void castSpell(size_t idx, string cmdName, in CommandPayload p) {
    static immutable float[arenaSpellCount] maxCd = [1.5f, 2.0f, 2.5f, 3.0f];
    fPage.mutate((m) {
      m.cooldowns[idx] = maxCd[idx];
      m.spellFlash[idx] = 0.45f;
      applyCommandLog(m, cmdName, p);
    });
    ensureAnimTimer();
  }

  void triggerFire(bool primary, string cmdName, in CommandPayload p) {
    fPage.mutate((m) {
      if (primary) {
        m.primaryFlash = 0.20f;
      } else {
        m.secondaryFlash = 0.35f;
      }
      applyCommandLog(m, cmdName, p);
    });
    ensureAnimTimer();
  }

  void toggleInventory() {
    if (fPage.get().activeOverlay == InputModesOverlay.inventory) {
      closeInventory();
      return;
    }
    closeActiveOverlay();
    if (getUiSystem().getCapturedWidget() !is null) {
      getUiSystem().leaveCapturedMode();
    }
    getUiSystem().pushInputContext(inventoryInputContext, true);
    fPage.mutate((m) { m.activeOverlay = InputModesOverlay.inventory; });
  }

  void closeInventory() {
    getUiSystem().popInputContext(inventoryInputContext);
    if (fPage.get().activeOverlay == InputModesOverlay.inventory) {
      fPage.mutate((m) { m.activeOverlay = InputModesOverlay.none; });
    }
  }

  void toggleSpells() {
    if (fPage.get().activeOverlay == InputModesOverlay.spells) {
      closeSpells();
      return;
    }
    closeActiveOverlay();
    if (getUiSystem().getCapturedWidget() !is null) {
      getUiSystem().leaveCapturedMode();
    }
    getUiSystem().pushInputContext(spellsInputContext, true);
    fPage.mutate((m) { m.activeOverlay = InputModesOverlay.spells; });
  }

  void closeSpells() {
    getUiSystem().popInputContext(spellsInputContext);
    if (fPage.get().activeOverlay == InputModesOverlay.spells) {
      fPage.mutate((m) { m.activeOverlay = InputModesOverlay.none; });
    }
  }

  void closeActiveOverlay() {
    const auto ov = fPage.get().activeOverlay;
    if (ov == InputModesOverlay.inventory) {
      closeInventory();
    } else if (ov == InputModesOverlay.spells) {
      closeSpells();
    }
  }

  void useInventoryItem(
    string cmdName, CommandSource src, CommandPhase phase
  ) {
    fPage.mutate((m) {
      if (m.potionCount > 0) {
        m.potionCount -= 1;
      }
      applyCommandLog(m, cmdName, CommandPayload(phase, false, src));
    });
  }

  void stepSpellPage(int delta, string cmdName, CommandSource src) {
    fPage.mutate((m) {
      const size_t next = (m.spellPage + spellbookPageCount + delta) %
        spellbookPageCount;
      m.spellPage = next;
      applyCommandLog(
        m, cmdName, CommandPayload(CommandPhase.press, false, src)
      );
    });
  }

  void beginRebindListening(size_t index) {
    import std.format : format;

    cancelRebindListening(false);
    closeActiveOverlay();
    if (getUiSystem().getCapturedWidget() !is null) {
      getUiSystem().leaveCapturedMode();
    }
    getUiSystem().pushInputContext(rebindInputContext, true);
    fRebindCapture.setListening(true);
    const string label = getUiSystem().getCommands().label(
      fCommands.rebindableAt(index).id
    );
    fPage.mutate((m) {
      m.rebindTargetIndex = cast(int) index;
      m.rebindStatus = format(
        "Listening for '%s': press key, mouse, or pad button (Esc cancels)...",
        label
      );
    });
  }

  void cancelRebindListening(bool updateStatus) {
    fRebindCapture.setListening(false);
    getUiSystem().popInputContext(rebindInputContext);
    if (fPage.get().rebindTargetIndex >= 0 || updateStatus) {
      fPage.mutate((m) {
        m.rebindTargetIndex = -1;
        if (updateStatus) {
          m.rebindStatus = "Rebind cancelled.";
        }
      });
    }
  }

  void applyRebindTrigger(in InputTrigger trigger) {
    import std.format : format;

    const int targetIdx = fPage.get().rebindTargetIndex;
    assert(targetIdx >= 0 && targetIdx < cast(int) rebindableCommandCount);
    auto reg = getUiSystem().getCommands();
    const EventId cmdId = fCommands.rebindableAt(cast(size_t) targetIdx).id;

    InputBinding b;
    b.trigger = trigger;
    b.command = cmdId;
    b.context = capturedInputContext;
    const auto res = reg.rebindCommand(b, true);

    getUiSystem().popInputContext(rebindInputContext);
    fRebindCapture.setListening(false);
    fPage.mutate((m) {
      m.rebindTargetIndex = -1;
      if (!res.displacedCommand.isNull) {
        m.rebindStatus = format(
          "Rebound '%s' to %s (swapped with '%s').",
          reg.label(cmdId), trigger.displayName(),
          reg.label(res.displacedCommand)
        );
      } else {
        m.rebindStatus = format(
          "Rebound '%s' to %s.", reg.label(cmdId), trigger.displayName()
        );
      }
    });
  }

  void exportOverrides() {
    import std.format : format;

    const string json = exportBindingOverridesJson(getUiSystem().getCommands());
    fPage.mutate((m) {
      m.exportedJson = json;
      m.jsonStatus = format(
        "Exported %d bytes of override JSON.", json.length
      );
    });
  }

  void importOverrides() {
    import std.format : format;

    const string json = fPage.get().exportedJson;
    if (json.length == 0) {
      fPage.mutate((m) {
        m.jsonStatus = "Nothing exported yet: click Export JSON first.";
      });
      return;
    }
    const auto res = importBindingOverridesJson(
      getUiSystem().getCommands(), json
    );
    fPage.mutate((m) {
      m.jsonStatus = format(
        "Re-imported JSON (%d bytes): %d applied, %d skipped.",
        json.length, res.applied, res.skipped
      );
    });
  }

  void stepArenaSimulation(float dtSec) {
    fPage.mutate((m) {
      float vx = (m.moveRight ? 1.0f : 0.0f) - (m.moveLeft ? 1.0f : 0.0f);
      float vy = (m.moveDown ? 1.0f : 0.0f) - (m.moveUp ? 1.0f : 0.0f);
      vx += m.padLeftX;
      vy += m.padLeftY;
      m.playerX = clampFloat(
        m.playerX + vx * playerSpeed * dtSec,
        arenaMargin, arenaWidth - arenaMargin
      );
      m.playerY = clampFloat(
        m.playerY + vy * playerSpeed * dtSec,
        arenaMargin, arenaHeight - arenaMargin
      );
      if (m.padRightX != 0.0f || m.padRightY != 0.0f) {
        m.aimX = clampFloat(
          m.aimX + m.padRightX * padAimSpeed * dtSec,
          arenaMargin, arenaWidth - arenaMargin
        );
        m.aimY = clampFloat(
          m.aimY + m.padRightY * padAimSpeed * dtSec,
          arenaMargin, arenaHeight - arenaMargin
        );
      }
      foreach (i; 0 .. arenaSpellCount) {
        m.cooldowns[i] = maxFloat(0.0f, m.cooldowns[i] - dtSec);
        m.spellFlash[i] = maxFloat(0.0f, m.spellFlash[i] - dtSec);
      }
      m.primaryFlash = maxFloat(0.0f, m.primaryFlash - dtSec);
      m.secondaryFlash = maxFloat(0.0f, m.secondaryFlash - dtSec);
    });
  }

  bool needsAnimation() const {
    const auto m = fPage.get();
    if (m.moveUp || m.moveDown || m.moveLeft || m.moveRight) {
      return true;
    }
    if (m.padLeftX != 0.0f || m.padLeftY != 0.0f ||
        m.padRightX != 0.0f || m.padRightY != 0.0f) {
      return true;
    }
    foreach (i; 0 .. arenaSpellCount) {
      if (m.cooldowns[i] > 0.0f || m.spellFlash[i] > 0.0f) {
        return true;
      }
    }
    return m.primaryFlash > 0.0f || m.secondaryFlash > 0.0f;
  }

  void ensureAnimTimer() {
    if (animTimer == invalidTimerId && needsAnimation()) {
      animTimer = startTimer(16, TimerMode.repeat);
    }
  }

  void stopAnimTimer() {
    if (animTimer != invalidTimerId) {
      stopTimer(animTimer);
      animTimer = invalidTimerId;
    }
  }

  void cleanupActiveModes() {
    stopAnimTimer();
    fRebindCapture.setListening(false);
    if (getUiSystem().getCapturedWidget() is page.getArenaViewport()) {
      getUiSystem().leaveCapturedMode();
    }
    getUiSystem().popInputContext(inventoryInputContext);
    getUiSystem().popInputContext(spellsInputContext);
    getUiSystem().popInputContext(rebindInputContext);

    const auto cur = fPage.get();
    if (cur.captured || cur.activeOverlay != InputModesOverlay.none ||
        cur.rebindTargetIndex >= 0 || cur.moveUp || cur.moveDown ||
        cur.moveLeft || cur.moveRight) {
      fPage.mutate((m) {
        m.captured = false;
        m.activeOverlay = InputModesOverlay.none;
        m.rebindTargetIndex = -1;
        m.moveUp = false;
        m.moveDown = false;
        m.moveLeft = false;
        m.moveRight = false;
      });
    }
  }

  void recordCommand(string cmdName, in CommandPayload p) {
    fPage.mutate((m) { applyCommandLog(m, cmdName, p); });
  }

  static void applyCommandLog(
    InputModesPageModel m, string cmdName, in CommandPayload p
  ) {
    m.lastCommandName = cmdName;
    m.lastCommandSource = commandSourceName(p.source);
    m.lastCommandPhase = p.phase == CommandPhase.press ? "press" : "release";
  }

  static string commandSourceName(CommandSource src) {
    final switch (src) {
    case CommandSource.key: return "key";
    case CommandSource.mouse: return "mouse";
    case CommandSource.gamepad: return "gamepad";
    case CommandSource.button: return "button";
    case CommandSource.menu: return "menu";
    case CommandSource.api: return "api";
    }
  }

  static float clampFloat(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
  }

  static float maxFloat(float a, float b) {
    return a > b ? a : b;
  }

  static float absFloat(float v) {
    return v < 0.0f ? -v : v;
  }

  const InputModesCommands fCommands;
  const InputModesPageEvents fEvents;
  RebindCaptureSystem fRebindCapture;
  ModelHandle!DemoModel fDemo;
  ModelHandle!InputModesPageModel fPage;
  InputModesPage page;
  TimerId animTimer = invalidTimerId;
}

private:

/// Capture-pass system that intercepts the next key, mouse, or gamepad button
/// press while Page 16 is in interactive rebind-listening mode. Runs before
/// `FocusSystem` (-100), `KeyActivationSystem` (0), `CommandKeySystem` (100),
/// and `UiSystemImpl.dispatchToControllers` (which blocks raw input under the
/// blocking `rebindInputContext`).
final class RebindCaptureSystem : WidgetSystem {
  @disable this();

  this(
    ViewEventDef!InputTrigger capturedEvent,
    EventId cancelledEvent
  ) {
    assert(!capturedEvent.id.isNull, "capturedEvent must not be null");
    assert(!cancelledEvent.isNull, "cancelledEvent must not be null");
    fCapturedEvent = capturedEvent;
    fCancelledEvent = cancelledEvent;
  }

  /// Enables or disables raw input capture for rebinding.
  void setListening(bool enabled) {
    fListening = enabled;
  }

  /// True while capturing the next trigger press.
  bool getListening() const {
    return fListening;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture;
  }

  override int getCapturePriority() const nothrow @safe {
    return -150;
  }

  override SystemEventResult handleCaptureEvent(
    in AppEvent ev,
    ref WidgetSystemContext ctx
  ) {
    if (!fListening) {
      return SystemEventResult(false, false);
    }
    const auto kind = ev.getKind();
    if (kind == AppEvent.Kind.keyDown) {
      const auto k = ev.getKeyData();
      if (k.repeat || isPureModifierKey(k.key, k.scancode)) {
        return SystemEventResult(true, false);
      }
      fListening = false;
      if (k.key == Keycode.escape || k.scancode == Scancode.escape) {
        host.sendAppEvent(ViewAppEventBuilder(fCancelledEvent).build());
        return SystemEventResult(true, false);
      }
      const ushort mods = cast(ushort) (k.mod & relevantModsMask);
      const auto trig = InputTrigger.fromKey(KeyChord(k.key, k.scancode, mods));
      host.sendAppEvent(fCapturedEvent.make(null, trig));
      return SystemEventResult(true, false);
    }
    if (kind == AppEvent.Kind.mouseButtonDown) {
      const auto md = ev.getMouse();
      const auto btn = cast(MouseButton) md.button;
      if (btn != MouseButton.none) {
        fListening = false;
        const auto trig = InputTrigger.fromMouse(MouseChord(btn, Keymod.none));
        host.sendAppEvent(fCapturedEvent.make(null, trig));
        return SystemEventResult(true, false);
      }
    }
    if (kind == AppEvent.Kind.gamepadButtonDown) {
      const auto gd = ev.getGamepadButton();
      if (gd.button != GamepadButton.invalid) {
        fListening = false;
        const auto trig = InputTrigger.fromGamepad(gd.button);
        host.sendAppEvent(fCapturedEvent.make(null, trig));
        return SystemEventResult(true, false);
      }
    }
    return SystemEventResult(false, false);
  }

private:
  static bool isPureModifierKey(Keycode key, Scancode sc) {
    return key == Keycode.lctrl || key == Keycode.rctrl ||
      key == Keycode.lshift || key == Keycode.rshift ||
      key == Keycode.lalt || key == Keycode.ralt ||
      key == Keycode.lgui || key == Keycode.rgui ||
      sc == Scancode.lctrl || sc == Scancode.rctrl ||
      sc == Scancode.lshift || sc == Scancode.rshift ||
      sc == Scancode.lalt || sc == Scancode.ralt ||
      sc == Scancode.lgui || sc == Scancode.rgui;
  }

  enum ushort relevantModsMask =
    Keymod.ctrl | Keymod.alt | Keymod.shift | Keymod.gui;

  const ViewEventDef!InputTrigger fCapturedEvent;
  const EventId fCancelledEvent;
  bool fListening = false;
}

// Headless test: capture entry/leave, movement, spells, mouse, gamepad, timer.
unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto root = ui.makeWidget();
  root.name = "testRoot";
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.inputModes;
  auto demoHandle = store.registerShared(demoModel);
  auto pageHandle = store.createShared!InputModesPageModel();
  auto page = new InputModesPage(ui, root, pageHandle.reader());

  // Verify every widget in the page tree is named.
  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(page.getRootWidget());

  InputModesPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new InputModesPageController(params);
  ui.pushController(ctrl);

  const events = ui.getEvents().set!InputModesPageEvents();
  const cmds = page.getCommands();

  // Enter capture via button event.
  assert(ctrl.handleEvent(
    ViewAppEventBuilder(events.enterCaptureBtn).build()
  ).consume);
  assert(ui.getCapturedWidget() is page.getArenaViewport());
  assert(ui.getInputMode() == InputMode.capturedViewport);
  assert(ui.hasInputContext(capturedInputContext));
  // Simulate viewportEnter view event.
  ctrl.handleEvent(ViewAppEventBuilder(events.viewportEnter).build());
  assert(pageHandle.get().captured);

  // Relative mouse aim updates aim coordinates.
  const float aimX0 = pageHandle.get().aimX;
  const float aimY0 = pageHandle.get().aimY;
  auto moveVal = MouseEvent.AppEventViewValue.pack(
    MouseEvent.PackParams(10, 10, 0, true, 25.0f, -15.0f, 10, 10)
  );
  ctrl.handleEvent(
    ViewAppEventBuilder(events.viewportMove).payload(moveVal).build()
  );
  assert(pageHandle.get().aimX == aimX0 + 25.0f);
  assert(pageHandle.get().aimY == aimY0 - 15.0f);

  // Movement press starts timer; timer advances player; release stops timer.
  const float px0 = pageHandle.get().playerX;
  ctrl.handleEvent(cmds.moveRight.make(
    null, CommandPayload(CommandPhase.press, false, CommandSource.key)
  ));
  assert(pageHandle.get().moveRight);
  assert(ctrl.animTimer != invalidTimerId);
  ctrl.onTimer(ctrl.animTimer, 0.05f);
  assert(pageHandle.get().playerX > px0);

  ctrl.handleEvent(cmds.moveRight.make(
    null, CommandPayload(CommandPhase.release, false, CommandSource.key)
  ));
  assert(!pageHandle.get().moveRight);
  assert(ctrl.animTimer == invalidTimerId);

  // Spell cast (gamepad), primary fire (mouse), secondary fire.
  ctrl.handleEvent(cmds.spell1.make(
    null, CommandPayload(CommandPhase.press, false, CommandSource.gamepad)
  ));
  assert(pageHandle.get().cooldowns[0] > 0.0f);
  assert(pageHandle.get().lastCommandName == "spell1");
  assert(pageHandle.get().lastCommandSource == "gamepad");

  ctrl.handleEvent(cmds.primaryFire.make(
    null, CommandPayload(CommandPhase.press, false, CommandSource.mouse)
  ));
  assert(pageHandle.get().primaryFlash > 0.0f);
  assert(pageHandle.get().lastCommandSource == "mouse");

  // Gamepad axis updates stick readout.
  auto axisEv = AppEvent.gamepadAxisEvent(
    AppEvent.GamepadAxisData(1, GamepadAxis.leftX, 16384, 0.5f)
  );
  assert(ctrl.handleEvent(axisEv).consume);
  assert(pageHandle.get().padLeftX == 0.5f);

  // Leave capture.
  ui.leaveCapturedMode();
  ctrl.handleEvent(ViewAppEventBuilder(events.viewportLeave).build());
  assert(!pageHandle.get().captured);
  assert(ui.getCapturedWidget() is null);
  runQueuedEvents(ui);
}

// Headless test: Inventory & Spellbook blocking contexts + page switch cleanup.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto root = ui.makeWidget();
  root.name = "testRoot";
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.inputModes;
  auto demoHandle = store.registerShared(demoModel);
  auto pageHandle = store.createShared!InputModesPageModel();
  auto page = new InputModesPage(ui, root, pageHandle.reader());
  InputModesPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new InputModesPageController(params);
  ui.pushController(ctrl);
  const cmds = page.getCommands();

  // Start in capture, then toggleInventory leaves capture & pushes inventory.
  ui.enterCapturedMode(page.getArenaViewport());
  assert(ui.getCapturedWidget() is page.getArenaViewport());
  ctrl.handleEvent(cmds.toggleInventory.make(
    null, CommandPayload(CommandPhase.press, false, CommandSource.key)
  ));
  assert(ui.getCapturedWidget() is null);
  assert(ui.hasInputContext(inventoryInputContext));
  runQueuedEvents(ui);
  assert(page.isInventoryVisible());
  assert(!page.isSpellsVisible());

  // useItem decrements potionCount; closeInventory pops inventory context.
  const int beforePotions = pageHandle.get().potionCount;
  ctrl.handleEvent(cmds.useItem.make(
    null, CommandPayload(CommandPhase.press, false, CommandSource.key)
  ));
  assert(pageHandle.get().potionCount == beforePotions - 1);

  ctrl.handleEvent(cmds.closeInventory.make(
    null, CommandPayload(CommandPhase.press, false, CommandSource.key)
  ));
  assert(!ui.hasInputContext(inventoryInputContext));
  runQueuedEvents(ui);
  assert(!page.isInventoryVisible());

  // Open Spellbook, cycle page, then switch DemoPage away to verify cleanup.
  ctrl.handleEvent(cmds.toggleSpells.make(
    null, CommandPayload(CommandPhase.press, false, CommandSource.key)
  ));
  assert(ui.hasInputContext(spellsInputContext));
  ctrl.handleEvent(cmds.nextSpellPage.make(
    null, CommandPayload(CommandPhase.press, false, CommandSource.key)
  ));
  assert(pageHandle.get().spellPage == 1);

  demoHandle.mutate((dm) { dm.activePage = DemoPage.dialogs; });
  runQueuedEvents(ui);
  assert(!ui.hasInputContext(spellsInputContext));
  assert(pageHandle.get().activeOverlay == InputModesOverlay.none);
}

// Headless test: interactive rebind capture (key/mouse/gamepad/cancel),
// reset, JSON round-trip, and unregister on controller pop.
unittest {
  import std.algorithm.searching : canFind;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto root = ui.makeWidget();
  root.name = "testRoot";
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.inputModes;
  auto demoHandle = store.registerShared(demoModel);
  auto pageHandle = store.createShared!InputModesPageModel();
  auto page = new InputModesPage(ui, root, pageHandle.reader());
  InputModesPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new InputModesPageController(params);
  ui.pushController(ctrl);
  const events = ui.getEvents().set!InputModesPageEvents();

  auto capSys = ui.findWidgetSystem!RebindCaptureSystem();
  assert(capSys !is null);
  assert(!capSys.getListening());
  WidgetSystemContext ctx;
  ctx.root = root;

  // Idle capture system ignores input.
  const auto keyQ = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.q, Scancode.q, Keymod.none, false)
  );
  assert(!capSys.handleCaptureEvent(keyQ, ctx).consumed);

  // Start rebinding Spell 1: pure modifier is consumed, stays listening.
  ctrl.handleEvent(ViewAppEventBuilder(events.rebind0).build());
  assert(ui.hasInputContext(rebindInputContext));
  assert(ui.hasBlockingInputContext());
  assert(capSys.getListening());
  assert(pageHandle.get().rebindTargetIndex == 0);
  const auto shiftDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.lshift, Scancode.lshift, Keymod.lshift, false)
  );
  assert(capSys.handleCaptureEvent(shiftDown, ctx).consumed);
  assert(capSys.getListening());

  // Esc cancels capture and delivers rebindCancelled view event.
  const auto escDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, Keymod.none, false)
  );
  assert(capSys.handleCaptureEvent(escDown, ctx).consumed);
  assert(!capSys.getListening());
  ctrl.handleEvent(ViewAppEventBuilder(events.rebindCancelled).build());
  assert(!ui.hasInputContext(rebindInputContext));
  assert(pageHandle.get().rebindTargetIndex == -1);

  // Rebind Spell 1 to key 'Q' through capture -> view event.
  ctrl.handleEvent(ViewAppEventBuilder(events.rebind0).build());
  assert(capSys.getListening());
  assert(capSys.handleCaptureEvent(keyQ, ctx).consumed);
  assert(!capSys.getListening());
  ctrl.handleEvent(events.rebindCaptured.make(
    null, InputTrigger.fromKey(KeyChord(Keycode.q, Scancode.q, Keymod.none))
  ));
  assert(!ui.hasInputContext(rebindInputContext));
  runQueuedEvents(ui);
  assert(page.getShortcutCaption(0).canFind("Q"));

  // Rebind Spell 1 to mouse RMB and gamepad X through capture.
  ctrl.handleEvent(ViewAppEventBuilder(events.rebind0).build());
  const auto rmbDown = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 0, 10, 10, 0, 0, MouseButton.right, 1)
  );
  assert(capSys.handleCaptureEvent(rmbDown, ctx).consumed);
  assert(!capSys.getListening());
  ctrl.handleEvent(events.rebindCaptured.make(
    null, InputTrigger.fromMouse(MouseChord(MouseButton.right, Keymod.none))
  ));
  runQueuedEvents(ui);
  assert(page.getShortcutCaption(0).canFind("RMB"));

  ctrl.handleEvent(ViewAppEventBuilder(events.rebind0).build());
  const auto padDown = AppEvent.gamepadButtonEvent(
    AppEvent.Kind.gamepadButtonDown,
    AppEvent.GamepadButtonData(1, GamepadButton.west, true)
  );
  assert(capSys.handleCaptureEvent(padDown, ctx).consumed);
  assert(!capSys.getListening());
  ctrl.handleEvent(events.rebindCaptured.make(
    null, InputTrigger.fromGamepad(GamepadButton.west)
  ));
  runQueuedEvents(ui);
  assert(page.getShortcutCaption(0).canFind("Pad X"));

  // Rebind back to 'Q', export override JSON, reset defaults, then re-import.
  ctrl.handleEvent(ViewAppEventBuilder(events.rebind0).build());
  ctrl.handleEvent(events.rebindCaptured.make(
    null, InputTrigger.fromKey(KeyChord(Keycode.q, Scancode.q, Keymod.none))
  ));
  ctrl.handleEvent(ViewAppEventBuilder(events.exportJsonBtn).build());
  assert(pageHandle.get().exportedJson.length > 0);

  ctrl.handleEvent(ViewAppEventBuilder(events.resetDefaultsBtn).build());
  runQueuedEvents(ui);
  assert(page.getShortcutCaption(0).canFind("1"));
  assert(!page.getShortcutCaption(0).canFind("Q"));

  ctrl.handleEvent(ViewAppEventBuilder(events.importJsonBtn).build());
  runQueuedEvents(ui);
  assert(page.getShortcutCaption(0).canFind("Q"));

  // Popping the controller unregisters the capture system.
  ui.popController();
  assert(ui.findWidgetSystem!RebindCaptureSystem() is null);
}
