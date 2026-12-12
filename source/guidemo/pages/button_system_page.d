/**
 * button_system_page.d - Page 4 showcase for AnimatedHoverButtonSystem &
 * AnimatedHoverButtonComponent.
 */
module guidemo.pages.button_system_page;

import guidemo.common : makeSectionCard;
import guidemo.hover_button_system : AnimatedHoverButtonBuilder,
  HoverAnimConfig, HoverButtonConfig;
import guidemo.model : ButtonSystemPageModel;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : AlignItems, FlexDirection, Insets,
  JustifyContent, Size;

/// Event ids emitted by Page 4 buttons.
struct ButtonSystemPageEvents {
  EventId countAction;
  EventId countReset;
}

/// Page 4 widget container showcasing AnimatedHoverButtonSystem and
/// AnimatedHoverButtonComponent.
final class ButtonSystemPage {
  @disable this();

  /// Constructs ButtonSystemPage with an externally created `modelTracker`.
  this(
    UiSystem ui,
    Widget parent,
    ref ModelTracker!ButtonSystemPageModel modelTracker
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!ButtonSystemPageEvents(
      "guidemo.buttonSystem"
    );
    tracker = ModelTracker!ButtonSystemPageModel.from(modelTracker);
    root = new Widget(ui.nextWidgetId());
    root.name = "buttonSystemPage";
    root.rect = RectF(0, 0, 1280, 720);
    parent.addChild(root);

    buildFadingSection();
    buildGradientPlaySection();
    buildActionCounterSection();
    buildArchitectureSection();
  }

  invariant {
    assert(root !is null);
  }

  /// Syncs widgets from the page model when it changed.
  void update() {
    import std.format : format;

    if (!tracker.update()) {
      return;
    }

    if (counterLabel !is null && counterLabel.components.textLabel !is null) {
      const string text = format(
        "Button Action Invocations: %d clicks",
        tracker.getModel().buttonClickCount
      );
      if (counterLabel.components.textLabel.caption != text) {
        counterLabel.components.textLabel.caption = text;
        counterLabel.update(WidgetUpdateScope.content);
      }
    }
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    return format("Clicks: %d", tracker.getModel().buttonClickCount);
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Shows or hides the page.
  void setVisible(bool visible) {
    if (root.visible != visible) {
      root.visible = visible;
      root.update(WidgetUpdateScope.layout);
    }
  }

  /// Returns whether the page is visible.
  bool getVisible() const {
    return root.visible;
  }

private:
  void buildFadingSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 605, 280),
      "1. System-Driven Smooth Color Fading (Hover & Press Transition)",
      "sysFadingCard"
    );

    WidgetBuilder.make(ui)
      .parent(card)
      .name("sysFadingDescLabel")
      .rect(RectF(16, 36, 570, 36))
      .text(
        "AnimatedHoverButtonSystem updates button colors in preLayout phase. " ~
          "No manual button registration or wrapper View required."
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(13.0f)
      .build();

    // Row of fade buttons
    auto btnRow = WidgetBuilder.make(ui)
      .parent(card)
      .name("sysFadeBtnRow")
      .rect(RectF(16, 80, 570, 50))
      .flexRow()
      .gap(14.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    buildFadingButtons(btnRow);
    buildFadingNoteBox(card);
  }

  void buildFadingButtons(Widget btnRow) {
    HoverAnimConfig cfg1;
    cfg1.style = HoverAnimConfig.AnimStyle.fade;
    cfg1.hoverBg = ColorF(0.28f, 0.38f, 0.55f, 1.0f);
    cfg1.pressBg = ColorF(0.12f, 0.18f, 0.30f, 1.0f);
    cfg1.hoverBorder = ColorF(0.50f, 0.70f, 1.0f, 1.0f);
    cfg1.actionEventId = fEvents.countAction;
    AnimatedHoverButtonBuilder b1;
    b1.name("sysFadeSlateBtn").text("Slate Button")
      .bg(ColorF(0.18f, 0.20f, 0.25f, 1.0f))
      .border(ColorF(0.30f, 0.35f, 0.45f, 1.0f), 1.0f)
      .radius(6.0f).fixedSize(140.0f, 38.0f).anim(cfg1).captionTooltip()
      .build(ui, btnRow, RectF(0, 0, 140, 38));

    HoverAnimConfig cfg2;
    cfg2.style = HoverAnimConfig.AnimStyle.fade;
    cfg2.hoverBg = ColorF(0.18f, 0.55f, 0.35f, 1.0f);
    cfg2.pressBg = ColorF(0.08f, 0.35f, 0.20f, 1.0f);
    cfg2.hoverBorder = ColorF(0.35f, 0.85f, 0.55f, 1.0f);
    cfg2.actionEventId = fEvents.countAction;
    AnimatedHoverButtonBuilder b2;
    b2.name("sysFadeEmeraldBtn")
      .text(
        "Emerald Confirm Action With Long Truncated Caption For Tooltip"
      )
      .bg(ColorF(0.12f, 0.24f, 0.18f, 1.0f))
      .border(ColorF(0.20f, 0.45f, 0.30f, 1.0f), 1.0f)
      .radius(6.0f).fixedSize(150.0f, 38.0f).anim(cfg2).captionTooltip()
      .build(ui, btnRow, RectF(0, 0, 150, 38));

    HoverAnimConfig cfg3;
    cfg3.style = HoverAnimConfig.AnimStyle.fade;
    cfg3.hoverBg = ColorF(0.65f, 0.20f, 0.25f, 1.0f);
    cfg3.pressBg = ColorF(0.40f, 0.10f, 0.15f, 1.0f);
    cfg3.hoverBorder = ColorF(0.95f, 0.40f, 0.45f, 1.0f);
    cfg3.actionEventId = fEvents.countAction;
    AnimatedHoverButtonBuilder b3;
    b3.name("sysFadeCrimsonBtn").text("Crimson Delete")
      .bg(ColorF(0.26f, 0.12f, 0.14f, 1.0f))
      .border(ColorF(0.48f, 0.20f, 0.24f, 1.0f), 1.0f)
      .radius(6.0f).fixedSize(140.0f, 38.0f).anim(cfg3).captionTooltip()
      .build(ui, btnRow, RectF(0, 0, 140, 38));
  }

  void buildFadingNoteBox(Widget card) {
    auto noteBox = WidgetBuilder.make(ui)
      .parent(card)
      .name("sysFadingNoteBox")
      .rect(RectF(16, 148, 570, 110))
      .roundBg(ColorF(0.09f, 0.11f, 0.14f, 1.0f))
      .bgRadius(6.0f)
      .border(ColorF(0.20f, 0.23f, 0.28f, 1.0f))
      .borderWidth(1.0f)
      .paddingVh(10, 12)
      .build();

    WidgetBuilder.make(ui)
      .parent(noteBox)
      .name("sysFadingNoteTitle")
      .rect(RectF(12, 10, 546, 20))
      .text("WidgetSystem Advantages:")
      .textColor(ColorF(0.90f, 0.90f, 0.40f, 1.0f))
      .fontSize(13.0f)
      .build();

    WidgetBuilder.make(ui)
      .parent(noteBox)
      .name("sysFadingNoteBody")
      .rect(RectF(12, 34, 546, 60))
      .text(
        "- Single Widget node with AnimatedHoverButtonComponent attached\n" ~
        "- Traversed via ctx.visibleWidgets in preLayout and postLayout\n" ~
        "- 60 FPS transitions while active, 0% CPU when animations settle"
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(12.0f)
      .build();
  }

  void buildGradientPlaySection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(645, 68, 615, 280),
      "2. System Dynamic Gradient Play & Shimmer Wave",
      "sysGradientCard"
    );

    WidgetBuilder.make(ui)
      .parent(card)
      .name("sysGradientDescLabel")
      .rect(RectF(16, 36, 580, 36))
      .text(
        "Continuous shimmer wave calculated during preLayout phase " ~
          "using cursor normalized coordinates."
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(13.0f)
      .build();

    auto btnRow = WidgetBuilder.make(ui)
      .parent(card)
      .name("sysGradientBtnRow")
      .rect(RectF(16, 80, 580, 50))
      .flexRow()
      .gap(14.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    buildGradientButtons(btnRow);
    buildGradientNoteBox(card);
  }

  void buildGradientButtons(Widget btnRow) {
    HoverAnimConfig cfg1;
    cfg1.style = HoverAnimConfig.AnimStyle.gradientPlay;
    cfg1.hoverBg = ColorF(0.12f, 0.42f, 0.78f, 1.0f);
    cfg1.gradientAccentBg = ColorF(0.15f, 0.85f, 0.90f, 1.0f);
    cfg1.pressBg = ColorF(0.06f, 0.22f, 0.42f, 1.0f);
    cfg1.hoverBorder = ColorF(0.40f, 0.90f, 1.0f, 1.0f);
    cfg1.actionEventId = fEvents.countAction;
    AnimatedHoverButtonBuilder b1;
    b1.name("sysGradCyanBtn").text("Cyan Wave")
      .bg(ColorF(0.10f, 0.20f, 0.28f, 1.0f))
      .border(ColorF(0.20f, 0.45f, 0.65f, 1.0f), 1.0f)
      .radius(6.0f).fixedSize(140.0f, 38.0f).anim(cfg1).captionTooltip()
      .build(ui, btnRow, RectF(0, 0, 140, 38));

    HoverAnimConfig cfg2;
    cfg2.style = HoverAnimConfig.AnimStyle.gradientPlay;
    cfg2.hoverBg = ColorF(0.78f, 0.35f, 0.12f, 1.0f);
    cfg2.gradientAccentBg = ColorF(1.0f, 0.82f, 0.20f, 1.0f);
    cfg2.pressBg = ColorF(0.45f, 0.18f, 0.06f, 1.0f);
    cfg2.hoverBorder = ColorF(1.0f, 0.88f, 0.35f, 1.0f);
    cfg2.actionEventId = fEvents.countAction;
    AnimatedHoverButtonBuilder b2;
    b2.name("sysGradSunsetBtn").text("Sunset Glow")
      .bg(ColorF(0.26f, 0.20f, 0.10f, 1.0f))
      .border(ColorF(0.50f, 0.38f, 0.18f, 1.0f), 1.0f)
      .radius(6.0f).fixedSize(145.0f, 38.0f).anim(cfg2).captionTooltip()
      .build(ui, btnRow, RectF(0, 0, 145, 38));

    HoverAnimConfig cfg3;
    cfg3.style = HoverAnimConfig.AnimStyle.gradientPlay;
    cfg3.hoverBg = ColorF(0.45f, 0.18f, 0.75f, 1.0f);
    cfg3.gradientAccentBg = ColorF(0.92f, 0.30f, 0.75f, 1.0f);
    cfg3.pressBg = ColorF(0.28f, 0.10f, 0.42f, 1.0f);
    cfg3.hoverBorder = ColorF(0.90f, 0.55f, 1.0f, 1.0f);
    cfg3.actionEventId = fEvents.countAction;
    AnimatedHoverButtonBuilder b3;
    b3.name("sysGradAuroraBtn").text("Purple Aurora")
      .bg(ColorF(0.22f, 0.12f, 0.28f, 1.0f))
      .border(ColorF(0.42f, 0.22f, 0.55f, 1.0f), 1.0f)
      .radius(6.0f).fixedSize(145.0f, 38.0f).anim(cfg3).captionTooltip()
      .build(ui, btnRow, RectF(0, 0, 145, 38));
  }

  void buildGradientNoteBox(Widget card) {
    auto noteBox = WidgetBuilder.make(ui)
      .parent(card)
      .name("sysGradientNoteBox")
      .rect(RectF(16, 148, 580, 110))
      .roundBg(ColorF(0.09f, 0.11f, 0.14f, 1.0f))
      .bgRadius(6.0f)
      .border(ColorF(0.20f, 0.23f, 0.28f, 1.0f))
      .borderWidth(1.0f)
      .paddingVh(10, 12)
      .build();

    WidgetBuilder.make(ui)
      .parent(noteBox)
      .name("sysGradientNoteTitle")
      .rect(RectF(12, 10, 556, 20))
      .text("Gradient Wave Features:")
      .textColor(ColorF(0.90f, 0.90f, 0.40f, 1.0f))
      .fontSize(13.0f)
      .build();

    WidgetBuilder.make(ui)
      .parent(noteBox)
      .name("sysGradientNoteBody")
      .rect(RectF(12, 34, 556, 60))
      .text(
        "- Continuous wave oscillation at 60 FPS while cursor is hovered\n" ~
        "- System queries cursorNormX/Y directly from hit test\n" ~
        "- Automatically suspends timeout when cursor departs"
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(12.0f)
      .build();
  }

  void buildActionCounterSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 360, 605, 280),
      "3. Interactive Action Button & Click Counter",
      "sysCounterCard"
    );

    WidgetBuilder.make(ui)
      .parent(card)
      .name("sysCounterDescLabel")
      .rect(RectF(16, 36, 570, 36))
      .text(
        "Clicking the action button dispatches an event via ctx.host. " ~
          "DemoController intercepts the event and updates DemoModel."
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(13.0f)
      .build();

    auto actionRow = WidgetBuilder.make(ui)
      .parent(card)
      .name("sysActionBtnRow")
      .rect(RectF(16, 80, 570, 50))
      .flexRow()
      .gap(14.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    buildActionButtons(actionRow);
    buildCounterHudBox(card);
  }

  void buildActionButtons(Widget actionRow) {
    HoverAnimConfig cfg1;
    cfg1.style = HoverAnimConfig.AnimStyle.fade;
    cfg1.hoverBg = ColorF(0.25f, 0.45f, 0.80f, 1.0f);
    cfg1.pressBg = ColorF(0.10f, 0.22f, 0.45f, 1.0f);
    cfg1.hoverBorder = ColorF(0.60f, 0.85f, 1.0f, 1.0f);
    cfg1.actionEventId = fEvents.countAction;
    AnimatedHoverButtonBuilder b1;
    b1.name("sysIncrementBtn").text("+ Click Increment")
      .bg(ColorF(0.15f, 0.30f, 0.55f, 1.0f))
      .border(ColorF(0.30f, 0.55f, 0.95f, 1.0f), 1.5f)
      .radius(8.0f).fixedSize(180.0f, 42.0f).anim(cfg1).captionTooltip()
      .build(ui, actionRow, RectF(0, 0, 180, 42));

    HoverAnimConfig cfg2;
    cfg2.style = HoverAnimConfig.AnimStyle.fade;
    cfg2.hoverBg = ColorF(0.30f, 0.34f, 0.40f, 1.0f);
    cfg2.pressBg = ColorF(0.14f, 0.16f, 0.18f, 1.0f);
    cfg2.hoverBorder = ColorF(0.55f, 0.60f, 0.70f, 1.0f);
    cfg2.actionEventId = fEvents.countReset;
    AnimatedHoverButtonBuilder b2;
    b2.name("sysResetCounterBtn").text("Reset Counter")
      .bg(ColorF(0.20f, 0.22f, 0.26f, 1.0f))
      .border(ColorF(0.35f, 0.38f, 0.45f, 1.0f), 1.0f)
      .radius(8.0f).fixedSize(140.0f, 42.0f).anim(cfg2).captionTooltip()
      .build(ui, actionRow, RectF(0, 0, 140, 42));
  }

  void buildCounterHudBox(Widget card) {
    auto hudBox = WidgetBuilder.make(ui)
      .parent(card)
      .name("sysCounterHudBox")
      .rect(RectF(16, 148, 570, 110))
      .roundBg(ColorF(0.09f, 0.12f, 0.16f, 1.0f))
      .bgRadius(6.0f)
      .border(ColorF(0.25f, 0.35f, 0.50f, 1.0f))
      .borderWidth(1.5f)
      .paddingVh(12, 16)
      .build();

    counterLabel = WidgetBuilder.make(ui)
      .parent(hudBox)
      .name("sysCounterLabel")
      .rect(RectF(16, 14, 538, 28))
      .text("Button Action Invocations: 0 clicks")
      .textColor(ColorF(0.40f, 0.95f, 0.60f, 1.0f))
      .fontSize(16.0f)
      .build();

    WidgetBuilder.make(ui)
      .parent(hudBox)
      .name("sysCounterHintLabel")
      .rect(RectF(16, 50, 538, 44))
      .text(
        "AnimatedHoverButtonSystem dispatches action events on button\n" ~
        "release, seamlessly modifying model state via DemoController."
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(12.0f)
      .build();
  }

  void buildArchitectureSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(645, 360, 615, 280),
      "4. Architecture: WidgetSystem & WidgetComponent (ECS-Style)",
      "sysArchCard"
    );

    WidgetBuilder.make(ui)
      .parent(card)
      .name("sysArchDescLabel")
      .rect(RectF(16, 36, 580, 50))
      .text(
        "A button instance is a single Widget with " ~
          "AnimatedHoverButtonComponent.\n" ~
        "AnimatedHoverButtonSystem handles event, preLayout, and postLayout\n" ~
        "phases without requiring manual registration or wrapper Views."
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(12.0f)
      .build();

    // Pill shaped buttons demonstration
    auto pillRow = WidgetBuilder.make(ui)
      .parent(card)
      .name("sysPillBtnRow")
      .rect(RectF(16, 92, 580, 48))
      .flexRow()
      .gap(14.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    buildPillButtons(pillRow);
    buildArchBox(card);
  }

  void buildPillButtons(Widget pillRow) {
    HoverAnimConfig pillCfg1;
    pillCfg1.style = HoverAnimConfig.AnimStyle.fade;
    pillCfg1.hoverBg = ColorF(0.40f, 0.28f, 0.60f, 1.0f);
    pillCfg1.pressBg = ColorF(0.18f, 0.12f, 0.26f, 1.0f);
    pillCfg1.hoverBorder = ColorF(0.75f, 0.55f, 1.0f, 1.0f);
    pillCfg1.actionEventId = fEvents.countAction;
    AnimatedHoverButtonBuilder p1;
    p1.name("sysPillFadeBtn").text("Pill Button (r=18)")
      .bg(ColorF(0.22f, 0.16f, 0.32f, 1.0f))
      .border(ColorF(0.45f, 0.32f, 0.65f, 1.5f), 1.5f)
      .radius(18.0f).fixedSize(170.0f, 36.0f).anim(pillCfg1).captionTooltip()
      .build(ui, pillRow, RectF(0, 0, 170, 36));

    HoverAnimConfig pillCfg2;
    pillCfg2.style = HoverAnimConfig.AnimStyle.gradientPlay;
    pillCfg2.hoverBg = ColorF(0.15f, 0.50f, 0.35f, 1.0f);
    pillCfg2.gradientAccentBg = ColorF(0.25f, 0.92f, 0.65f, 1.0f);
    pillCfg2.pressBg = ColorF(0.08f, 0.30f, 0.20f, 1.0f);
    pillCfg2.hoverBorder = ColorF(0.45f, 0.98f, 0.75f, 1.0f);
    pillCfg2.actionEventId = fEvents.countAction;
    AnimatedHoverButtonBuilder p2;
    p2.name("sysPillWaveBtn").text("Pill Wave (r=18)")
      .bg(ColorF(0.14f, 0.26f, 0.24f, 1.0f))
      .border(ColorF(0.28f, 0.55f, 0.50f, 1.5f), 1.5f)
      .radius(18.0f).fixedSize(170.0f, 36.0f).anim(pillCfg2).captionTooltip()
      .build(ui, pillRow, RectF(0, 0, 170, 36));
  }

  void buildArchBox(Widget card) {
    auto archBox = WidgetBuilder.make(ui)
      .parent(card)
      .name("sysArchBox")
      .rect(RectF(16, 148, 580, 110))
      .roundBg(ColorF(0.09f, 0.11f, 0.14f, 1.0f))
      .bgRadius(6.0f)
      .border(ColorF(0.20f, 0.23f, 0.28f, 1.0f))
      .borderWidth(1.0f)
      .paddingVh(10, 12)
      .build();

    WidgetBuilder.make(ui)
      .parent(archBox)
      .name("sysArchTitle")
      .rect(RectF(12, 8, 556, 18))
      .text("WidgetSystem Pipeline Flow:")
      .textColor(ColorF(0.95f, 0.80f, 0.30f, 1.0f))
      .fontSize(13.0f)
      .build();

    WidgetBuilder.make(ui)
      .parent(archBox)
      .name("sysArchBody")
      .rect(RectF(12, 28, 556, 72))
      .text(
        "1. AppEvent -> AnimatedHoverButtonSystem.handleEvent\n" ~
        "2. preLayout: AnimatedHoverButtonSystem updates colors " ~
          "(dirty=visuals)\n" ~
        "3. layout: LayoutSystem recalculates geometry (if layoutDirty)\n" ~
        "4. render: WidgetPainterSystem draws widgets to window"
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(11.5f)
      .build();
  }

  UiSystem ui;
  const ButtonSystemPageEvents fEvents;
  ModelTracker!ButtonSystemPageModel tracker;
  Widget root;
  Widget counterLabel;
}

unittest {
  import guidemo.hover_button_system : AnimatedHoverButtonComponent;
  import yguilib.uisystem : makeHeadlessUiSystem;

  void checkButtons(Widget node, ref size_t count, ref bool foundLong) {
    if (node is null) {
      return;
    }
    if (node.components.has!AnimatedHoverButtonComponent()) {
      count++;
      assert(node.components.tooltip !is null);
      assert(node.components.textLabel !is null);
      const string resolved = node.components.tooltip.resolveText(node);
      assert(resolved == node.components.textLabel.caption);
      if (node.name == "sysFadeEmeraldBtn") {
        assert(resolved.length > 30);
        foundLong = true;
      }
    }
    foreach (child; node.getChildren()) {
      checkButtons(child, count, foundLong);
    }
  }

  auto ui = makeHeadlessUiSystem();
  auto parent = new Widget(ui.nextWidgetId());
  auto pageTracker = ModelTracker!ButtonSystemPageModel(
    new ButtonSystemPageModel()
  );
  auto page = new ButtonSystemPage(ui, parent, pageTracker);

  size_t buttonCount = 0;
  bool foundLongCaption = false;
  checkButtons(page.getRootWidget(), buttonCount, foundLongCaption);
  assert(buttonCount >= 10);
  assert(foundLongCaption);
}
