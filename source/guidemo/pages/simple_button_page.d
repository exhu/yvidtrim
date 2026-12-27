/**
 * simple_button_page.d - Page 9 showcase for the plain push `Button`
 * control (`yguilib.controls.button`): styles, disabled state and sizing.
 */
module guidemo.pages.simple_button_page;

import guidemo.common : hintTextColor, makeSectionCard, markFocusGroup;
import guidemo.model : SimpleButtonPageModel;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.options : ActivationOptions, ControlOptions,
  SizeOptions;
import yguilib.style : ButtonStyle, WidgetColors;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelReader;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_sync : updateCaption, updateInputEnabled;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : AlignItems, JustifyContent;

/// Event ids emitted by the Page 9 buttons.
struct SimpleButtonPageEvents {
  EventId primary;
  EventId secondary;
  EventId danger;
  EventId target;
  EventId toggle;
  EventId fixed;
  EventId autoSize;
}

/// Focus group names of the Page 9 section cards (F6 jumps between them,
/// Tab cycles the buttons of one card).
enum string simpleBtnStylesFocusGroup = "buttonStyles";
enum string simpleBtnDisabledFocusGroup = "buttonDisabled";
enum string simpleBtnSizingFocusGroup = "buttonSizing";

/// Page 9 widget container showcasing the plain push button control.
final class SimpleButtonPage {
  @disable this();

  /// Constructs SimpleButtonPage with a read-only model `reader`.
  this(
    UiSystem ui,
    Widget parent,
    ModelReader!SimpleButtonPageModel reader
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!SimpleButtonPageEvents(
      "guidemo.simpleButton"
    );
    fReader = reader;
    root = new Widget(ui.nextWidgetId());
    root.name = "simpleButtonPage";
    root.rect = RectF(0, 0, 1280, 720);
    parent.addChild(root);

    buildStylesSection();
    buildDisabledSection();
    buildSizingSection();
    if (!fReader.getSlotId().isNull) {
      ui.getModelStore().watchWidgetView(fReader.getSlotId(), root, &update);
    }
  }

  invariant {
    assert(root !is null);
  }

  /// Syncs labels and the target button enabled state from the model.
  void update() {
    if (!fReader.changed()) {
      return;
    }
    updateCaption(statsLabel, formatStats());
    updateCaption(stateLabel, formatTargetState());
    updateInputEnabled(targetBtn, fReader.get().targetEnabled);
  }

  /// Returns the click counter text shown in the styles section.
  string formatStats() {
    import std.format : format;

    const auto m = fReader.get();
    return format("Clicks: %d | Last action: %s", m.clickCount, m.lastAction);
  }

  /// Returns the target button state text shown in the disabled section.
  string formatTargetState() {
    return fReader.get().targetEnabled
      ? "Target button: enabled"
      : "Target button: disabled";
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    const auto m = fReader.get();
    return format(
      "Clicks: %d | Last: %s | Target: %s",
      m.clickCount,
      m.lastAction,
      m.targetEnabled ? "enabled" : "disabled"
    );
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns the "Primary" style button.
  Widget getPrimaryButton() {
    return primaryBtn;
  }

  /// Returns the button whose enabled state is toggled.
  Widget getTargetButton() {
    return targetBtn;
  }

  /// Returns the "Toggle enabled" button.
  Widget getToggleButton() {
    return toggleBtn;
  }

  /// Returns whether the page is visible.
  bool getVisible() const {
    return root.visible;
  }

private:
  void buildStylesSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 605, 280),
      "1. Styles",
      "simpleBtnStylesCard"
    );
    markFocusGroup(card, simpleBtnStylesFocusGroup);
    auto row = makeButtonRow(card, "simpleBtnStylesRow", 44.0f);

    ButtonBuilder primary;
    primaryBtn = primary.style(primaryStyle()).name("simpleBtnPrimary")
      .text("Primary").sizing(SizeOptions.fixed(130.0f, 38.0f))
      .activation(ActivationOptions.fromAction(fEvents.primary))
      .build(ui, row, RectF(0, 0, 130, 38));

    ButtonBuilder secondary;
    secondary.style(secondaryStyle()).name("simpleBtnSecondary")
      .text("Secondary").sizing(SizeOptions.fixed(130.0f, 38.0f))
      .activation(ActivationOptions.fromAction(fEvents.secondary))
      .build(ui, row, RectF(0, 0, 130, 38));

    ButtonBuilder danger;
    danger.style(dangerStyle()).name("simpleBtnDanger")
      .text("Danger").sizing(SizeOptions.fixed(130.0f, 38.0f))
      .activation(ActivationOptions.fromAction(fEvents.danger))
      .build(ui, row, RectF(0, 0, 130, 38));

    statsLabel = makeInfoLabel(
      card,
      "simpleBtnStatsLabel",
      RectF(16, 112, 570, 20),
      formatStats()
    );
  }

  void buildDisabledSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(655, 68, 605, 280),
      "2. Disabled state",
      "simpleBtnDisabledCard"
    );
    markFocusGroup(card, simpleBtnDisabledFocusGroup);
    auto row = makeButtonRow(card, "simpleBtnDisabledRow", 44.0f);

    ButtonBuilder target;
    targetBtn = target.style(primaryStyle()).name("simpleBtnTarget")
      .text("Target").sizing(SizeOptions.fixed(130.0f, 38.0f))
      .activation(ActivationOptions.fromAction(fEvents.target))
      .enabled(fReader.get().targetEnabled)
      .build(ui, row, RectF(0, 0, 130, 38));

    ButtonBuilder toggle;
    toggleBtn = toggle.style(secondaryStyle()).name("simpleBtnToggle")
      .text("Toggle enabled").sizing(SizeOptions.fixed(150.0f, 38.0f))
      .activation(ActivationOptions.fromAction(fEvents.toggle))
      .build(ui, row, RectF(0, 0, 150, 38));

    stateLabel = makeInfoLabel(
      card,
      "simpleBtnStateLabel",
      RectF(16, 112, 570, 20),
      formatTargetState()
    );
    makeInfoLabel(
      card,
      "simpleBtnDisabledHelp",
      RectF(16, 144, 570, 60),
      "- A disabled button shows muted colours and ignores input.\n" ~
        "- Disabling cancels a press in progress."
    );
  }

  void buildSizingSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 362, 605, 280),
      "3. Sizing",
      "simpleBtnSizingCard"
    );
    markFocusGroup(card, simpleBtnSizingFocusGroup);
    auto row = makeButtonRow(card, "simpleBtnSizingRow", 44.0f);

    ButtonBuilder fixed;
    fixed.style(secondaryStyle()).name("simpleBtnFixed")
      .text("Fixed 160 x 44").sizing(SizeOptions.fixed(160.0f, 44.0f))
      .activation(ActivationOptions.fromAction(fEvents.fixed))
      .build(ui, row, RectF(0, 0, 160, 44));

    ButtonBuilder auto_;
    auto_.style(primaryStyle()).name("simpleBtnAuto")
      .text("Auto-sized caption follows its text")
      .sizing(SizeOptions.autoSize())
      .options(ControlOptions().withCaptionTooltip())
      .activation(ActivationOptions.fromAction(fEvents.autoSize))
      .build(ui, row, RectF(0, 0, 0, 0));

    makeInfoLabel(
      card,
      "simpleBtnSizingHelp",
      RectF(16, 112, 570, 140),
      "- Press: colours fade to the pressed palette and the caption\n" ~
        "  sinks by a couple of pixels.\n" ~
        "- Drag off while held: the button un-sinks and the click is\n" ~
        "  cancelled; dragging back re-arms it.\n" ~
        "- The action fires only when released inside the same button.\n" ~
        "- No hover visuals; timers run only while animating."
    );
  }

  Widget makeButtonRow(Widget card, string rowName, float top) {
    return WidgetBuilder.make(ui)
      .parent(card)
      .name(rowName)
      .rect(RectF(16, top, 570, 56))
      .flexRow()
      .gap(14.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();
  }

  Widget makeInfoLabel(
    Widget card,
    string labelName,
    RectF rect,
    string caption
  ) {
    return WidgetBuilder.make(ui)
      .parent(card)
      .name(labelName)
      .rect(rect)
      .text(caption)
      .textColor(hintTextColor)
      .fontSize(13.0f)
      .multiline(true)
      .build();
  }

  static ButtonStyle primaryStyle() {
    ButtonStyle s;
    s.normal = WidgetColors.fromRoles(
      ColorRole.accent, ColorRole.accentBorder, ColorRole.onAccent
    );
    s.pressed = WidgetColors(
      ThemeColor.fromPair(
        ColorF(0.10f, 0.22f, 0.45f, 1.0f), ColorF(0.10f, 0.29f, 0.58f, 1.0f)
      ),
      ThemeColor.fromRole(ColorRole.accentBorder),
      ThemeColor.fromRole(ColorRole.onAccent)
    );
    return s;
  }

  static ButtonStyle secondaryStyle() {
    return ButtonStyle.init;
  }

  static ButtonStyle dangerStyle() {
    ButtonStyle s;
    s.normal = WidgetColors.fromRoles(
      ColorRole.dangerBg, ColorRole.dangerBorder, ColorRole.onAccent
    );
    s.pressed = WidgetColors(
      ThemeColor.fromPair(
        ColorF(0.40f, 0.08f, 0.12f, 1.0f), ColorF(0.58f, 0.12f, 0.12f, 1.0f)
      ),
      ThemeColor.fromRole(ColorRole.dangerBorder),
      ThemeColor.fromRole(ColorRole.onAccent)
    );
    return s;
  }

  UiSystem ui;
  const SimpleButtonPageEvents fEvents;
  ModelReader!SimpleButtonPageModel fReader;
  Widget root;
  Widget primaryBtn;
  Widget targetBtn;
  Widget toggleBtn;
  Widget statsLabel;
  Widget stateLabel;
}
