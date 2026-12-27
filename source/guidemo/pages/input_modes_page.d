/**
 * input_modes_page.d - Page 16 showcase for persistent captured viewport mode,
 * input context stack, relative mouse aim, WASD + gamepad movement, spell and
 * mouse bindings, inventory/spellbook contexts, and interactive key rebinding.
 */
module guidemo.pages.input_modes_page;

import guidemo.common : bodyTextColor, frameBorderColor, highlightTextColor,
  hintTextColor, makeSectionCard, noteBgColor, noteBorderColor,
  positiveTextColor, tintBg, tintLine, tintText;
import yguilib.commands.context : InputContext, InputMode, InputStateModel,
  capturedInputContext;
import yguilib.commands.registry : CommandBindingsModel, CommandDef,
  CommandInfo, CommandRegistry, GamepadBinding, InputTrigger, KeyBinding,
  MouseBinding;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.events.event_id : EventId;
import yguilib.events.gamepad : GamepadButton;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.events.mouse : MouseButton, MouseChord;
import yguilib.events.payload : ViewEventDef;
import yguilib.model : VersionedModel;
import yguilib.model_store : ModelReader;
import yguilib.render.canvas : Canvas;
import yguilib.render.canvas_types : FillStyle, LineCap, StrokeStyle;
import yguilib.render.path2d : Path2d;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.render.renderer : Renderer;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.layout_comp : AlignItems, JustifyContent;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.widget_sync : updateCaption, updateVisibility;

/// Blocking context name pushed while the Inventory panel is open.
enum string inventoryInputContext = "inventory";
/// Blocking context name pushed while the Spellbook panel is open.
enum string spellsInputContext = "spells";
/// Blocking context name pushed while listening for a new key rebind.
enum string rebindInputContext = "rebind";

/// Number of arena spells.
enum size_t arenaSpellCount = 4;
/// Number of rebindable commands shown in the key rebinding card.
enum size_t rebindableCommandCount = 6;
/// Number of pages in the Spellbook overlay panel.
enum size_t spellbookPageCount = 3;

/// Arena logical dimensions (matches `arenaViewport` size).
enum float arenaWidth = 708.0f;
/// Arena logical height.
enum float arenaHeight = 344.0f;

/// Active overlay panel on Page 16.
enum InputModesOverlay {
  none,
  inventory,
  spells,
}

/// Commands registered by Page 16 under `"guidemo.arena"`.
struct InputModesCommands {
  CommandDef moveUp;
  CommandDef moveDown;
  CommandDef moveLeft;
  CommandDef moveRight;
  CommandDef spell1;
  CommandDef spell2;
  CommandDef spell3;
  CommandDef spell4;
  CommandDef primaryFire;
  CommandDef secondaryFire;
  CommandDef toggleInventory;
  CommandDef toggleSpells;
  CommandDef closeInventory;
  CommandDef useItem;
  CommandDef closeSpells;
  CommandDef nextSpellPage;
  CommandDef prevSpellPage;

  /// Returns the rebindable command at `index` (0..rebindableCommandCount-1).
  CommandDef rebindableAt(size_t index) const {
    assert(index < rebindableCommandCount, "rebindable index out of range");
    switch (index) {
    case 0: return spell1;
    case 1: return spell2;
    case 2: return spell3;
    case 3: return spell4;
    case 4: return primaryFire;
    default: return secondaryFire;
    }
  }
}

/// Registers Page 16 arena commands and default bindings (idempotent per
/// `UiSystem`).
InputModesCommands registerInputModesCommands(UiSystem ui) {
  assert(ui !is null, "UiSystem must not be null");
  auto evReg = ui.getEvents();
  if (!evReg.find("guidemo.arena.moveUp").isNull) {
    return evReg.set!InputModesCommands();
  }
  auto reg = ui.getCommands();
  const cmds = reg.registerSet!InputModesCommands("guidemo.arena", [
    CommandInfo("moveUp", "Move Up"),
    CommandInfo("moveDown", "Move Down"),
    CommandInfo("moveLeft", "Move Left"),
    CommandInfo("moveRight", "Move Right"),
    CommandInfo("spell1", "Spell 1 (Fireball)"),
    CommandInfo("spell2", "Spell 2 (Frost Nova)"),
    CommandInfo("spell3", "Spell 3 (Arcane Dash)"),
    CommandInfo("spell4", "Spell 4 (Meteor)"),
    CommandInfo("primaryFire", "Primary Fire"),
    CommandInfo("secondaryFire", "Secondary Fire"),
    CommandInfo("toggleInventory", "Toggle Inventory"),
    CommandInfo("toggleSpells", "Toggle Spellbook"),
    CommandInfo("closeInventory", "Close Inventory"),
    CommandInfo("useItem", "Use Item"),
    CommandInfo("closeSpells", "Close Spellbook"),
    CommandInfo("nextSpellPage", "Next Spell Page"),
    CommandInfo("prevSpellPage", "Prev Spell Page"),
  ]);
  bindDefaultArenaCommands(reg, cmds);
  return cast() cmds;
}

/// View event ids emitted by Page 16 widgets.
struct InputModesPageEvents {
  EventId viewportEnter;
  EventId viewportLeave;
  EventId viewportMove;
  EventId enterCaptureBtn;
  EventId openInventoryBtn;
  EventId openSpellsBtn;
  EventId closeInventoryBtn;
  EventId useItemBtn;
  EventId closeSpellsBtn;
  EventId prevSpellPageBtn;
  EventId nextSpellPageBtn;
  EventId rebind0;
  EventId rebind1;
  EventId rebind2;
  EventId rebind3;
  EventId rebind4;
  EventId rebind5;
  ViewEventDef!InputTrigger rebindCaptured;
  EventId rebindCancelled;
  EventId resetDefaultsBtn;
  EventId exportJsonBtn;
  EventId importJsonBtn;

  /// Returns the rebind button event id at `index`.
  EventId rebindAt(size_t index) const {
    assert(index < rebindableCommandCount, "rebind index out of range");
    switch (index) {
    case 0: return rebind0;
    case 1: return rebind1;
    case 2: return rebind2;
    case 3: return rebind3;
    case 4: return rebind4;
    default: return rebind5;
    }
  }
}

/// Model holding Page 16 (Input Modes arena) state.
final class InputModesPageModel : VersionedModel {
  /// Player avatar coordinates inside the arena.
  float playerX = arenaWidth * 0.5f;
  float playerY = arenaHeight * 0.5f;
  /// Aim crosshair coordinates inside the arena.
  float aimX = arenaWidth * 0.5f + 90.0f;
  float aimY = arenaHeight * 0.5f;
  /// Held movement flags (WASD).
  bool moveUp = false;
  bool moveDown = false;
  bool moveLeft = false;
  bool moveRight = false;
  /// Latest normalized gamepad stick readings.
  float padLeftX = 0.0f;
  float padLeftY = 0.0f;
  float padRightX = 0.0f;
  float padRightY = 0.0f;
  /// Remaining cooldown seconds for spells 1..4.
  float[arenaSpellCount] cooldowns = [0.0f, 0.0f, 0.0f, 0.0f];
  /// Flash timers (seconds) for spell casts and fire actions.
  float[arenaSpellCount] spellFlash = [0.0f, 0.0f, 0.0f, 0.0f];
  float primaryFlash = 0.0f;
  float secondaryFlash = 0.0f;
  /// True while the arena viewport is in persistent captured mode.
  bool captured = false;
  /// Active overlay panel (`none`, `inventory`, or `spells`).
  InputModesOverlay activeOverlay = InputModesOverlay.none;
  /// Inventory item count (decremented by `useItem`).
  int potionCount = 5;
  /// Current page index (0..spellbookPageCount-1) in the Spellbook overlay.
  size_t spellPage = 0;
  /// Last handled command readout for the HUD.
  string lastCommandName = "none";
  string lastCommandSource = "-";
  string lastCommandPhase = "-";
  /// Index of command currently listening for rebind, or -1 if idle.
  int rebindTargetIndex = -1;
  /// Status text shown in the rebinding card.
  string rebindStatus =
    "Click Rebind, then press a key, mouse, or gamepad button (Esc cancels).";
  /// Last exported override JSON buffer (for Re-import JSON test).
  string exportedJson = "";
  /// Status text for JSON export/import.
  string jsonStatus = "Overrides JSON: not exported yet";
}

/// Page 16 widget container: game-like arena, HUD, overlays & key rebinding.
final class InputModesPage {
  @disable this();

  /// Constructs InputModesPage with a read-only model `reader`.
  this(
    UiSystem ui,
    Widget parent,
    ModelReader!InputModesPageModel reader
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    this.ui = ui;
    fCommands = registerInputModesCommands(ui);
    fEvents = ui.getEvents().registerSet!InputModesPageEvents(
      "guidemo.inputmodes"
    );
    fReader = reader;
    fInputReader = ModelReader!InputStateModel(ui.getInputState());
    fBindingsReader = ModelReader!CommandBindingsModel(
      ui.getCommands().getBindingsModel()
    );

    root = WidgetBuilder.make(ui)
      .parent(parent)
      .name("inputModesPage")
      .rect(RectF(0, 0, 1280, 720))
      .build();

    buildArenaCard();
    buildHudCard();
    buildRebindCard();
    buildOverlayCard();
    syncBindingsDisplay();
    syncHudDisplay();
    syncOverlayDisplay();

    auto store = ui.getModelStore();
    foreach (slot; [
      fReader.getSlotId(),
      fInputReader.getSlotId(),
      fBindingsReader.getSlotId(),
    ]) {
      if (!slot.isNull) {
        store.watchWidgetView(slot, root, &update);
      }
    }
  }

  invariant {
    assert(root !is null);
    assert(arenaViewport !is null);
    assert(modeLabel !is null);
  }

  /// Syncs page widgets from model, command bindings, and InputStateModel.
  void update() {
    const bool modelChanged = fReader.changed();
    const bool inputChanged = fInputReader.changed();
    const bool bindingsChanged = fBindingsReader.changed();
    if (!modelChanged && !inputChanged && !bindingsChanged) {
      return;
    }
    if (modelChanged) {
      arenaViewport.update(WidgetUpdateScope.visuals);
      syncOverlayDisplay();
      syncRebindStatusDisplay();
    }
    if (bindingsChanged || modelChanged) {
      syncBindingsDisplay();
    }
    syncHudDisplay();
  }

  /// Returns the status bar summary for Page 16.
  string formatStatus() {
    import std.format : format;

    const auto m = fReader.get();
    const auto inp = fInputReader.get();
    return format(
      "Mode: %s | Contexts: %s | Last: %s",
      inputModeName(inp.getInputMode()),
      formatContextChain(inp.getInputContexts()),
      m.lastCommandName
    );
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns the arena viewport widget.
  Widget getArenaViewport() {
    return arenaViewport;
  }

  /// Returns the registered arena command set.
  InputModesCommands getCommands() const {
    return fCommands;
  }

  /// Returns the displayed shortcut caption for rebindable row `index`.
  string getShortcutCaption(size_t index) const {
    assert(index < rebindableCommandCount, "index out of range");
    return shortcutLabels[index].components.textLabel.caption;
  }

  /// Returns whether the Inventory overlay panel is currently visible.
  bool isInventoryVisible() const {
    return inventoryPanel.visible;
  }

  /// Returns whether the Spellbook overlay panel is currently visible.
  bool isSpellsVisible() const {
    return spellsPanel.visible;
  }

  /// Formats the live `InputContextStack` entries for display.
  static string formatContextChain(const(InputContext)[] entries) {
    string result = "[";
    foreach (i, const e; entries) {
      if (i > 0) {
        result ~= " > ";
      }
      result ~= e.name;
      if (e.blocksLower) {
        result ~= "!";
      }
    }
    return result ~ "]";
  }

  /// Returns a human-readable name for `mode`.
  static string inputModeName(InputMode mode) {
    final switch (mode) {
    case InputMode.normal: return "normal";
    case InputMode.widgetFocus: return "widgetFocus";
    case InputMode.modalDialog: return "modalDialog";
    case InputMode.capturedViewport: return "capturedViewport";
    }
  }

private:
  /// Colors of the spells 1 to 4 in the arena.
  static immutable ThemeColor[arenaSpellCount] spellColors = [
    tintLine(ColorF(1.00f, 0.45f, 0.18f, 1.0f)),
    tintLine(ColorF(0.30f, 0.80f, 1.00f, 1.0f)),
    tintLine(ColorF(0.75f, 0.45f, 1.00f, 1.0f)),
    tintLine(ColorF(1.00f, 0.82f, 0.25f, 1.0f)),
  ];
  /// Background of an arena spell slot.
  enum slotBgColor =
    ThemeColor.fromRole(ColorRole.surfaceRaised).withAlphaFactor(0.9f);

  void buildArenaCard() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 740, 440),
      "1. Tactical Arena (Click/Enter: Capture | Esc/F6: Release)",
      "arenaCard"
    );

    arenaViewport = WidgetBuilder.make(ui)
      .parent(card)
      .name("arenaViewport")
      .rect(RectF(16, 40, arenaWidth, arenaHeight))
      .roundBg(noteBgColor)
      .bgRadius(6.0f)
      .border(frameBorderColor)
      .borderWidth(2.0f)
      .clipContents(true)
      .focus(false)
      .viewportCapture(capturedInputContext, true)
      .onViewportCapture(fEvents.viewportEnter, fEvents.viewportLeave)
      .onMouseMove(fEvents.viewportMove)
      .onDraw(&drawArena)
      .build();

    arenaBadge = WidgetBuilder.make(ui)
      .parent(arenaViewport)
      .name("arenaBadge")
      .rect(RectF(10, 8, 380, 20))
      .text("CLICK OR PRESS ENTER TO CAPTURE")
      .textColor(hintTextColor)
      .fontSize(12.0f)
      .build();

    auto bar = WidgetBuilder.make(ui)
      .parent(card)
      .name("arenaActionBar")
      .rect(RectF(16, 392, arenaWidth, 36))
      .flexRow()
      .gap(8.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    buildActionButton(
      bar, "arenaCaptureBtn", "Enter Capture", fEvents.enterCaptureBtn, 130
    );
    buildActionButton(
      bar, "arenaInvBtn", "Inventory [I]", fEvents.openInventoryBtn, 124
    );
    buildActionButton(
      bar, "arenaSpellsBtn", "Spellbook [K]", fEvents.openSpellsBtn, 128
    );

    WidgetBuilder.make(ui)
      .parent(bar)
      .name("arenaControlsHint")
      .autoSize()
      .text("WASD/PadL: Move | Mouse/PadR: Aim | 1-4/ABXY: Spells | LMB/RMB")
      .textColor(hintTextColor)
      .fontSize(11.0f)
      .build();
  }

  void buildHudCard() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 516, 740, 128),
      "2. Live InputMode & InputContextStack HUD",
      "hudCard"
    );

    modeLabel = WidgetBuilder.make(ui)
      .parent(card)
      .name("hudModeLabel")
      .rect(RectF(14, 38, 712, 22))
      .text("")
      .textColor(positiveTextColor)
      .fontSize(13.0f)
      .build();

    lastCmdLabel = WidgetBuilder.make(ui)
      .parent(card)
      .name("hudLastCmdLabel")
      .rect(RectF(14, 66, 712, 22))
      .text("")
      .textColor(highlightTextColor)
      .fontSize(13.0f)
      .build();

    gamepadLabel = WidgetBuilder.make(ui)
      .parent(card)
      .name("hudGamepadLabel")
      .rect(RectF(14, 94, 712, 22))
      .text("")
      .textColor(hintTextColor)
      .fontSize(12.0f)
      .build();
  }

  void buildRebindCard() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(776, 68, 484, 344),
      "3. Interactive Key Rebinding (Live Sync + JSON)",
      "rebindCard"
    );

    auto list = WidgetBuilder.make(ui)
      .parent(card)
      .name("rebindList")
      .rect(RectF(14, 38, 456, 198))
      .flexColumn()
      .gap(6.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.stretch)
      .build();

    static immutable string[rebindableCommandCount] rowTitles = [
      "Spell 1 (Fireball)",
      "Spell 2 (Frost Nova)",
      "Spell 3 (Arcane Dash)",
      "Spell 4 (Meteor)",
      "Primary Fire",
      "Secondary Fire",
    ];
    foreach (i; 0 .. rebindableCommandCount) {
      buildRebindRow(list, i, rowTitles[i]);
    }

    rebindStatusLabel = WidgetBuilder.make(ui)
      .parent(card)
      .name("rebindStatusLabel")
      .rect(RectF(14, 240, 456, 20))
      .text(fReader.get().rebindStatus)
      .textColor(highlightTextColor)
      .fontSize(11.5f)
      .build();

    auto jsonRow = WidgetBuilder.make(ui)
      .parent(card)
      .name("rebindJsonRow")
      .rect(RectF(14, 266, 456, 34))
      .flexRow()
      .gap(8.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    buildActionButton(
      jsonRow, "resetDefaultsBtn", "Reset Defaults",
      fEvents.resetDefaultsBtn, 134
    );
    buildActionButton(
      jsonRow, "exportJsonBtn", "Export JSON", fEvents.exportJsonBtn, 120
    );
    buildActionButton(
      jsonRow, "importJsonBtn", "Re-import JSON", fEvents.importJsonBtn, 136
    );

    jsonStatusLabel = WidgetBuilder.make(ui)
      .parent(card)
      .name("jsonStatusLabel")
      .rect(RectF(14, 308, 456, 22))
      .text(fReader.get().jsonStatus)
      .textColor(hintTextColor)
      .fontSize(11.5f)
      .build();
  }

  void buildRebindRow(Widget list, size_t index, string title) {
    import std.conv : to;

    const string idxStr = index.to!string;
    auto row = WidgetBuilder.make(ui)
      .parent(list)
      .name("rebindRow" ~ idxStr)
      .fixedHeight(28.0f)
      .flexRow()
      .gap(8.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    WidgetBuilder.make(ui)
      .parent(row)
      .name("rebindName" ~ idxStr)
      .fixedSize(166.0f, 24.0f)
      .text(title)
      .textColor(bodyTextColor)
      .fontSize(12.5f)
      .build();

    shortcutLabels[index] = WidgetBuilder.make(ui)
      .parent(row)
      .name("rebindShortcut" ~ idxStr)
      .fractionWidth(1.0f)
      .fixedHeight(24.0f)
      .roundBg(noteBgColor)
      .bgRadius(4.0f)
      .border(noteBorderColor)
      .borderWidth(1.0f)
      .text("")
      .textColor(tintText(ColorF(0.55f, 0.90f, 1.0f, 1.0f)))
      .fontSize(12.0f)
      .textAlign(TextLabel.Alignment.center)
      .build();

    ButtonBuilder btn;
    rebindButtons[index] = btn
      .name("rebindBtn" ~ idxStr)
      .text("Rebind")
      .sizing(SizeOptions.fixed(78.0f, 26.0f))
      .fontSize(12.0f)
      .activation(ActivationOptions.fromAction(fEvents.rebindAt(index)))
      .build(ui, row, RectF(0, 0, 78, 26));
  }

  void buildOverlayCard() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(776, 420, 484, 224),
      "4. Context Panels (Inventory / Spellbook)",
      "overlayCard"
    );

    overlayIdleLabel = WidgetBuilder.make(ui)
      .parent(card)
      .name("overlayIdleLabel")
      .rect(RectF(14, 42, 456, 160))
      .text(
        "Press [I] while captured (or click Inventory) to push the\n" ~
          "blocking 'inventory' context and free the cursor.\n\n" ~
          "Press [K] while captured (or click Spellbook) to push the\n" ~
          "blocking 'spells' context and browse pages with Tab/Arrows."
      )
      .textColor(hintTextColor)
      .fontSize(12.5f)
      .multiline(true)
      .build();

    buildInventoryPanel(card);
    buildSpellsPanel(card);
  }

  void buildInventoryPanel(Widget card) {
    inventoryPanel = WidgetBuilder.make(ui)
      .parent(card)
      .name("inventoryPanel")
      .rect(RectF(14, 38, 456, 172))
      .roundBg(tintBg(ColorF(0.11f, 0.16f, 0.14f, 1.0f)))
      .bgRadius(6.0f)
      .border(tintLine(ColorF(0.32f, 0.78f, 0.56f, 1.0f)))
      .borderWidth(1.5f)
      .visible(false)
      .build();

    WidgetBuilder.make(ui)
      .parent(inventoryPanel)
      .name("inventoryTitle")
      .rect(RectF(12, 10, 432, 22))
      .text("INVENTORY  [context: inventory (blocking)]")
      .textColor(positiveTextColor)
      .fontSize(13.5f)
      .build();

    inventoryItemLabel = WidgetBuilder.make(ui)
      .parent(inventoryPanel)
      .name("inventoryItemLabel")
      .rect(RectF(12, 42, 432, 68))
      .text("")
      .textColor(bodyTextColor)
      .fontSize(12.5f)
      .multiline(true)
      .build();

    auto row = WidgetBuilder.make(ui)
      .parent(inventoryPanel)
      .name("inventoryBtnRow")
      .rect(RectF(12, 122, 432, 36))
      .flexRow()
      .gap(10.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    buildActionButton(
      row, "useItemBtn", "Use Item [Enter]", fEvents.useItemBtn, 150
    );
    buildActionButton(
      row, "closeInvBtn", "Close [I / Esc]", fEvents.closeInventoryBtn, 136
    );
  }

  void buildSpellsPanel(Widget card) {
    spellsPanel = WidgetBuilder.make(ui)
      .parent(card)
      .name("spellsPanel")
      .rect(RectF(14, 38, 456, 172))
      .roundBg(tintBg(ColorF(0.12f, 0.12f, 0.20f, 1.0f)))
      .bgRadius(6.0f)
      .border(tintLine(ColorF(0.55f, 0.50f, 0.95f, 1.0f)))
      .borderWidth(1.5f)
      .visible(false)
      .build();

    WidgetBuilder.make(ui)
      .parent(spellsPanel)
      .name("spellsTitle")
      .rect(RectF(12, 10, 432, 22))
      .text("SPELLBOOK  [context: spells (blocking)]")
      .textColor(hintTextColor)
      .fontSize(13.5f)
      .build();

    spellsPageLabel = WidgetBuilder.make(ui)
      .parent(spellsPanel)
      .name("spellsPageLabel")
      .rect(RectF(12, 42, 432, 68))
      .text("")
      .textColor(bodyTextColor)
      .fontSize(12.5f)
      .multiline(true)
      .build();

    auto row = WidgetBuilder.make(ui)
      .parent(spellsPanel)
      .name("spellsBtnRow")
      .rect(RectF(12, 122, 432, 36))
      .flexRow()
      .gap(8.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    buildActionButton(
      row, "prevSpellPageBtn", "Prev [Left]", fEvents.prevSpellPageBtn, 114
    );
    buildActionButton(
      row, "nextSpellPageBtn", "Next [Tab/Right]",
      fEvents.nextSpellPageBtn, 146
    );
    buildActionButton(
      row, "closeSpellsBtn", "Close [K / Esc]", fEvents.closeSpellsBtn, 134
    );
  }

  Widget buildActionButton(
    Widget parent,
    string name,
    string caption,
    EventId evId,
    float width
  ) {
    ButtonBuilder b;
    return b
      .name(name)
      .text(caption)
      .sizing(SizeOptions.fixed(width, 28.0f))
      .fontSize(12.0f)
      .activation(ActivationOptions.fromAction(evId))
      .build(ui, parent, RectF(0, 0, width, 28.0f));
  }

  void syncBindingsDisplay() {
    auto reg = ui.getCommands();
    const auto m = fReader.get();
    foreach (i; 0 .. rebindableCommandCount) {
      const string sc = reg.shortcutText(fCommands.rebindableAt(i).id);
      const string shown = sc.length > 0 ? sc : "(unbound)";
      updateCaption(shortcutLabels[i], shown);
      const string btnText = (m.rebindTargetIndex == cast(int) i)
        ? "Press..."
        : "Rebind";
      updateCaption(rebindButtons[i], btnText);
    }
  }

  void syncRebindStatusDisplay() {
    const auto m = fReader.get();
    updateCaption(rebindStatusLabel, m.rebindStatus);
    updateCaption(jsonStatusLabel, m.jsonStatus);
  }

  void syncHudDisplay() {
    import std.format : format;

    const auto m = fReader.get();
    const auto inp = fInputReader.get();
    const string modeLine = format(
      "InputMode: %s   |   Contexts: %s",
      inputModeName(inp.getInputMode()),
      formatContextChain(inp.getInputContexts())
    );
    updateCaption(modeLabel, modeLine);

    const string cmdLine = format(
      "Last Command: %s   |   Source: %s   |   Phase: %s",
      m.lastCommandName, m.lastCommandSource, m.lastCommandPhase
    );
    updateCaption(lastCmdLabel, cmdLine);

    const string padLine = format(
      "Gamepad L:(%.2f, %.2f)  R:(%.2f, %.2f)   |   Player:(%.0f, %.0f)",
      m.padLeftX, m.padLeftY, m.padRightX, m.padRightY, m.playerX, m.playerY
    );
    updateCaption(gamepadLabel, padLine);

    const string badge = m.captured
      ? "CAPTURED — Esc or F6 to release cursor"
      : "CLICK OR PRESS ENTER TO CAPTURE";
    updateCaption(arenaBadge, badge);
    const ThemeColor borderCol = m.captured
      ? tintLine(ColorF(0.25f, 0.90f, 0.78f, 1.0f))
      : frameBorderColor;
    if (arenaViewport.components.border !is null &&
        arenaViewport.components.border.color != borderCol) {
      arenaViewport.components.border.color = borderCol;
      arenaViewport.update(WidgetUpdateScope.visuals);
    }
  }

  void syncOverlayDisplay() {
    import std.format : format;

    const auto m = fReader.get();
    const bool showInv = m.activeOverlay == InputModesOverlay.inventory;
    const bool showSpells = m.activeOverlay == InputModesOverlay.spells;
    updateVisibility(overlayIdleLabel, !showInv && !showSpells);
    updateVisibility(inventoryPanel, showInv);
    updateVisibility(spellsPanel, showSpells);

    if (showInv) {
      const string invText = format(
        "Health Potions remaining: %d\n" ~
          "Press [Enter] or [Space] to consume one; [I] or [Esc] to close.",
        m.potionCount
      );
      updateCaption(inventoryItemLabel, invText);
    }
    if (showSpells) {
      static immutable string[spellbookPageCount] pageDesc = [
        "Page 1/3 — Fire School: Fireball (1), Meteor (4)",
        "Page 2/3 — Frost School: Frost Nova (2), Ice Shield",
        "Page 3/3 — Arcane School: Arcane Dash (3), Blink",
      ];
      updateCaption(
        spellsPageLabel,
        pageDesc[m.spellPage % spellbookPageCount] ~
          "\nPress [Tab]/[Right]/[Left] to flip pages; [K]/[Esc] to close."
      );
    }
  }

  /// Returns the color of `c` in the current theme.
  ColorF shown(in ThemeColor c) {
    return ui.getTheme().colorFrom(c);
  }

  void drawArena(Renderer renderer, in Widget w) {
    auto c = renderer.getCanvas();
    const auto m = fReader.get();
    drawArenaGrid(c);
    drawArenaEffects(c, m);
    drawArenaPlayerAndAim(c, m);
    drawArenaSpellSlots(c, m);
  }

  void drawArenaGrid(Canvas c) {
    c.setStrokeStyle(StrokeStyle.solid(shown(ThemeColor.fromPair(
      ColorF(0.13f, 0.17f, 0.24f, 1.0f), ColorF(0.84f, 0.86f, 0.90f, 1.0f)
    ))));
    c.setLineWidth(1.0f);
    Path2d p = new Path2d();
    for (float x = 40.0f; x < arenaWidth; x += 40.0f) {
      p.moveTo(PointF(x, 0.0f));
      p.lineTo(PointF(x, arenaHeight));
    }
    for (float y = 40.0f; y < arenaHeight; y += 40.0f) {
      p.moveTo(PointF(0.0f, y));
      p.lineTo(PointF(arenaWidth, y));
    }
    c.stroke(p);
  }

  void drawArenaEffects(Canvas c, const InputModesPageModel m) {
    import std.math : PI;

    foreach (i; 0 .. arenaSpellCount) {
      if (m.spellFlash[i] > 0.0f) {
        const float t = m.spellFlash[i] / 0.45f;
        const float radius = 24.0f + (1.0f - t) * 58.0f;
        ColorF col = shown(spellColors[i]);
        col.a = t * 0.85f;
        c.setStrokeStyle(StrokeStyle.solid(col));
        c.setLineWidth(3.5f);
        Path2d ring = new Path2d();
        ring.arc(PointF(m.playerX, m.playerY), radius, 0.0f, 2.0f * PI, false);
        c.stroke(ring);
      }
    }
    if (m.primaryFlash > 0.0f) {
      const float t = m.primaryFlash / 0.20f;
      c.setStrokeStyle(StrokeStyle.solid(
        shown(tintLine(ColorF(1.0f, 0.92f, 0.40f, t)))
      ));
      c.setLineWidth(4.0f);
      c.setLineCap(LineCap.round);
      Path2d beam = new Path2d();
      beam.moveTo(PointF(m.playerX, m.playerY));
      beam.lineTo(PointF(m.aimX, m.aimY));
      c.stroke(beam);
    }
    if (m.secondaryFlash > 0.0f) {
      const float t = m.secondaryFlash / 0.35f;
      const float r = 20.0f + (1.0f - t) * 44.0f;
      c.setStrokeStyle(StrokeStyle.solid(
        shown(tintLine(ColorF(0.35f, 0.85f, 1.0f, t)))
      ));
      c.setLineWidth(3.0f);
      Path2d pulse = new Path2d();
      pulse.arc(PointF(m.playerX, m.playerY), r, 0.0f, 2.0f * PI, false);
      c.stroke(pulse);
    }
  }

  void drawArenaPlayerAndAim(Canvas c, const InputModesPageModel m) {
    import std.math : PI;

    // Aiming line
    c.setStrokeStyle(StrokeStyle.solid(
      shown(tintLine(ColorF(0.30f, 0.85f, 0.72f, 0.45f)))
    ));
    c.setLineWidth(1.5f);
    Path2d aimLine = new Path2d();
    aimLine.moveTo(PointF(m.playerX, m.playerY));
    aimLine.lineTo(PointF(m.aimX, m.aimY));
    c.stroke(aimLine);

    // Player body
    c.setFillStyle(FillStyle.solid(shown(tintLine(
      m.captured
        ? ColorF(0.24f, 0.88f, 0.74f, 1.0f)
        : ColorF(0.45f, 0.62f, 0.88f, 1.0f)
    ))));
    Path2d body = new Path2d();
    body.arc(PointF(m.playerX, m.playerY), 14.0f, 0.0f, 2.0f * PI, false);
    c.fill(body);

    // Crosshair
    c.setStrokeStyle(StrokeStyle.solid(
      shown(tintLine(ColorF(1.0f, 0.42f, 0.42f, 0.95f)))
    ));
    c.setLineWidth(1.8f);
    Path2d cross = new Path2d();
    cross.arc(PointF(m.aimX, m.aimY), 9.0f, 0.0f, 2.0f * PI, false);
    cross.moveTo(PointF(m.aimX - 14.0f, m.aimY));
    cross.lineTo(PointF(m.aimX + 14.0f, m.aimY));
    cross.moveTo(PointF(m.aimX, m.aimY - 14.0f));
    cross.lineTo(PointF(m.aimX, m.aimY + 14.0f));
    c.stroke(cross);
  }

  void drawArenaSpellSlots(Canvas c, const InputModesPageModel m) {
    static immutable float[arenaSpellCount] maxCd = [1.5f, 2.0f, 2.5f, 3.0f];

    const float startX = arenaWidth * 0.5f - 118.0f;
    const float y = arenaHeight - 44.0f;
    foreach (i; 0 .. arenaSpellCount) {
      const float x = startX + cast(float) i * 62.0f;
      const RectF slotRect = RectF(x, y, 52.0f, 32.0f);
      Path2d slotPath = new Path2d();
      slotPath.rect(slotRect);
      c.setFillStyle(FillStyle.solid(shown(slotBgColor)));
      c.fill(slotPath);
      const float ratio = m.cooldowns[i] > 0.0f
        ? m.cooldowns[i] / maxCd[i]
        : 0.0f;
      if (ratio > 0.0f) {
        const float h = 32.0f * (ratio > 1.0f ? 1.0f : ratio);
        ColorF cdCol = shown(spellColors[i]);
        cdCol.a = 0.55f;
        Path2d cdPath = new Path2d();
        cdPath.rect(RectF(x, y + 32.0f - h, 52.0f, h));
        c.setFillStyle(FillStyle.solid(cdCol));
        c.fill(cdPath);
      }
      c.setStrokeStyle(StrokeStyle.solid(shown(spellColors[i])));
      c.setLineWidth(m.spellFlash[i] > 0.0f ? 2.5f : 1.2f);
      c.stroke(slotPath);
    }
  }

  UiSystem ui;
  const InputModesCommands fCommands;
  const InputModesPageEvents fEvents;
  ModelReader!InputModesPageModel fReader;
  ModelReader!InputStateModel fInputReader;
  ModelReader!CommandBindingsModel fBindingsReader;

  Widget root;
  Widget arenaViewport;
  Widget arenaBadge;
  Widget modeLabel;
  Widget lastCmdLabel;
  Widget gamepadLabel;
  Widget[rebindableCommandCount] shortcutLabels;
  Widget[rebindableCommandCount] rebindButtons;
  Widget rebindStatusLabel;
  Widget jsonStatusLabel;
  Widget overlayIdleLabel;
  Widget inventoryPanel;
  Widget inventoryItemLabel;
  Widget spellsPanel;
  Widget spellsPageLabel;
}

private:

void bindDefaultArenaCommands(
  CommandRegistry reg, const InputModesCommands cmds
) {
  void bindHoldKey(EventId cmd, Keycode key, Scancode sc) {
    KeyBinding press;
    press.chord = KeyChord(key, sc, Keymod.none);
    press.command = cmd;
    press.context = capturedInputContext;
    reg.bindKey(press);
    KeyBinding rel = press;
    rel.release = true;
    reg.bindKey(rel);
  }

  void bindCtxKey(string ctx, EventId cmd, Keycode key, Scancode sc) {
    KeyBinding b;
    b.chord = KeyChord(key, sc, Keymod.none);
    b.command = cmd;
    b.context = ctx;
    reg.bindKey(b);
  }

  void bindCapMouse(EventId cmd, MouseButton btn) {
    MouseBinding b;
    b.chord = MouseChord(btn, Keymod.none);
    b.command = cmd;
    b.context = capturedInputContext;
    reg.bindMouse(b);
  }

  void bindCapPad(EventId cmd, GamepadButton btn) {
    GamepadBinding b;
    b.button = btn;
    b.command = cmd;
    b.context = capturedInputContext;
    reg.bindGamepad(b);
  }

  // Movement (hold/release in captured context)
  bindHoldKey(cmds.moveUp.id, Keycode.w, Scancode.w);
  bindHoldKey(cmds.moveDown.id, Keycode.s, Scancode.s);
  bindHoldKey(cmds.moveLeft.id, Keycode.a, Scancode.a);
  bindHoldKey(cmds.moveRight.id, Keycode.d, Scancode.d);

  // Spells (keys 1-4 + gamepad ABXY in captured context)
  bindCtxKey(capturedInputContext, cmds.spell1.id, Keycode.key1, Scancode.key1);
  bindCtxKey(capturedInputContext, cmds.spell2.id, Keycode.key2, Scancode.key2);
  bindCtxKey(capturedInputContext, cmds.spell3.id, Keycode.key3, Scancode.key3);
  bindCtxKey(capturedInputContext, cmds.spell4.id, Keycode.key4, Scancode.key4);
  bindCapPad(cmds.spell1.id, GamepadButton.south);
  bindCapPad(cmds.spell2.id, GamepadButton.east);
  bindCapPad(cmds.spell3.id, GamepadButton.west);
  bindCapPad(cmds.spell4.id, GamepadButton.north);

  // Fire actions & overlay toggles in captured context
  bindCapMouse(cmds.primaryFire.id, MouseButton.left);
  bindCapPad(cmds.primaryFire.id, GamepadButton.rightShoulder);
  bindCapMouse(cmds.secondaryFire.id, MouseButton.right);
  bindCapPad(cmds.secondaryFire.id, GamepadButton.leftShoulder);
  bindCtxKey(
    capturedInputContext, cmds.toggleInventory.id, Keycode.i, Scancode.i
  );
  bindCtxKey(capturedInputContext, cmds.toggleSpells.id, Keycode.k, Scancode.k);

  // Inventory blocking context
  bindCtxKey(
    inventoryInputContext, cmds.closeInventory.id, Keycode.i, Scancode.i
  );
  bindCtxKey(
    inventoryInputContext, cmds.closeInventory.id, Keycode.escape, Scancode.escape
  );
  bindCtxKey(
    inventoryInputContext, cmds.useItem.id, Keycode.return_, Scancode.return_
  );
  bindCtxKey(
    inventoryInputContext, cmds.useItem.id, Keycode.space, Scancode.space
  );

  // Spellbook blocking context
  bindCtxKey(spellsInputContext, cmds.closeSpells.id, Keycode.k, Scancode.k);
  bindCtxKey(
    spellsInputContext, cmds.closeSpells.id, Keycode.escape, Scancode.escape
  );
  bindCtxKey(
    spellsInputContext, cmds.nextSpellPage.id, Keycode.tab, Scancode.tab
  );
  bindCtxKey(
    spellsInputContext, cmds.nextSpellPage.id, Keycode.right, Scancode.right
  );
  bindCtxKey(
    spellsInputContext, cmds.prevSpellPage.id, Keycode.left, Scancode.left
  );
}
