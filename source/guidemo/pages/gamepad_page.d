/**
 * gamepad_page.d - Page 11 showcase rendering a 600x400 vector gamepad
 * using `Path2d.fromSvgPath` and `FillStyle.solidFromString`; its colors follow
 * the theme.
 */
module guidemo.pages.gamepad_page;

import guidemo.common : frameBorderColor, makeSectionCard, noteBgColor;
import guidemo.model : GamepadPageModel;
import yguilib.model_store : ModelReader;
import yguilib.render.renderer : Renderer;
import yguilib.render.canvas : Canvas;
import yguilib.render.path2d : Path2d;
import yguilib.render.canvas_types : FillStyle, LineCap, LineJoin, StrokeStyle;
import yguilib.render.render_types : PointF, RectF;
import yguilib.theme : isLight;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : Border;

/// Page 11 widget container showcasing SVG Path2d and color helpers.
final class GamepadPage {
  @disable this();

  /// Constructs GamepadPage with a read-only model `reader`.
  this(
    UiSystem ui,
    Widget parent,
    ModelReader!GamepadPageModel reader
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    this.ui = ui;
    fReader = reader;
    root = new Widget(ui.nextWidgetId());
    root.name = "gamepadPage";
    root.rect = RectF(0, 0, 1280, 720);
    parent.addChild(root);

    buildPaths();
    buildSection();
    if (!fReader.getSlotId().isNull) {
      ui.getModelStore().watchWidgetView(fReader.getSlotId(), root, &update);
    }
  }

  invariant {
    assert(root !is null);
    assert(canvasWidget !is null);
  }

  /// Syncs page state from the model.
  void update() {
    fReader.changed();
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    return "Path2d SVG & color helpers (600x400)";
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns the 600x400 gamepad canvas widget.
  Widget getDrawWidget() {
    return canvasWidget;
  }

  /// Returns whether the page is visible.
  bool getVisible() const {
    return root.visible;
  }

private:
  struct FaceButton {
    Path2d path;
    FillStyle fill;
  }

  struct AnalogStick {
    Path2d socket;
    Path2d cap;
  }

  void buildSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 1240, 572),
      "Canvas 2D Gamepad Vector",
      "gamepadCard"
    );

    canvasWidget = WidgetBuilder.make(ui)
      .parent(card)
      .name("gamepadCanvas")
      .rect(RectF(320, 98, 600, 400))
      .roundBg(noteBgColor)
      .bgRadius(12.0f)
      .border(frameBorderColor)
      .borderStyle(Border.Style.roundDashed)
      .borderRadius(12.0f)
      .borderWidth(1.0f)
      .borderDashLen(6.0f)
      .borderDashGap(4.0f)
      .clipContents(true)
      .onDraw(&drawGamepad)
      .build();
  }

  void buildPaths() {
    import std.math : PI;

    leftBumper = Path2d.fromSvgPath(
      "M 155 112 C 165 88, 225 88, 235 106 Z"
    );
    rightBumper = Path2d.fromSvgPath(
      "M 365 106 C 375 88, 435 88, 445 112 Z"
    );
    bodyPath = Path2d.fromSvgPath(
      "M 190 105 L 410 105 "
        ~ "C 455 105, 485 135, 500 200 "
        ~ "C 515 265, 505 320, 465 325 "
        ~ "C 435 328, 415 295, 395 260 "
        ~ "C 385 242, 370 235, 350 235 "
        ~ "L 250 235 "
        ~ "C 230 235, 215 242, 205 260 "
        ~ "C 185 295, 165 328, 135 325 "
        ~ "C 95 320, 85 265, 100 200 "
        ~ "C 115 135, 145 105, 190 105 Z"
    );

    dpad = new Path2d();
    dpad.roundRect(RectF(180, 145, 20, 60), 4);
    dpad.roundRect(RectF(160, 165, 60, 20), 4);

    dpadCenter = new Path2d();
    dpadCenter.arc(PointF(190, 175), 5, 0, 2 * PI, false);

    static immutable float[4] btnX = [410, 435, 410, 385];
    static immutable float[4] btnY = [150, 175, 200, 175];
    static immutable string[4] btnColors = [
      "#f59e0b", "#ef4444", "#10b981", "#3b82f6"
    ];
    foreach (i; 0 .. 4) {
      auto p = new Path2d();
      p.arc(PointF(btnX[i], btnY[i]), 11, 0, 2 * PI, false);
      faceButtons[i] = FaceButton(
        p,
        FillStyle.solidFromString(btnColors[i])
      );
    }

    static immutable float[2] stickX = [248, 352];
    foreach (i; 0 .. 2) {
      auto socket = new Path2d();
      socket.arc(PointF(stickX[i], 212), 24, 0, 2 * PI, false);
      auto cap = new Path2d();
      cap.arc(PointF(stickX[i], 212), 16, 0, 2 * PI, false);
      sticks[i] = AnalogStick(socket, cap);
    }

    menuButtons = new Path2d();
    menuButtons.roundRect(RectF(268, 152, 18, 7), 3.5f);
    menuButtons.roundRect(RectF(314, 152, 18, 7), 3.5f);

    homeButton = new Path2d();
    homeButton.arc(PointF(300, 178), 9, 0, 2 * PI, false);
  }

  /// Returns the CSS color for the current theme.
  string shown(string dark, string light) {
    return isLight(ui.getTheme().getKind()) ? light : dark;
  }

  void drawGamepad(Renderer r, in Widget w) {
    const string insetFill = shown("#151821", "#eef1f6");
    const string bodyFill = shown("#2b3140", "#c3cad8");
    Canvas c = r.getCanvas();
    c.setLineJoin(LineJoin.round);
    c.setLineCap(LineCap.round);

    // 1. Shoulder bumpers (L1 / R1)
    c.setFillStyle(FillStyle.solidFromString(shown("#1f2430", "#a3adc0")));
    c.fill(leftBumper);
    c.fill(rightBumper);

    // 2. Main ergonomic body
    c.setFillStyle(FillStyle.solidFromString(bodyFill));
    c.setStrokeStyle(
      StrokeStyle.solidFromString(shown("#4b556b", "#75829a"))
    );
    c.setLineWidth(4);
    c.fill(bodyPath);
    c.stroke(bodyPath);

    // 3. D-Pad (left) and center indent
    c.setFillStyle(FillStyle.solidFromString(insetFill));
    c.fill(dpad);
    c.setFillStyle(FillStyle.solidFromString(bodyFill));
    c.fill(dpadCenter);

    // 4. Face buttons (right)
    foreach (ref btn; faceButtons) {
      c.setFillStyle(btn.fill);
      c.fill(btn.path);
    }

    // 5. Analog sticks (left & right)
    const FillStyle socketFill = FillStyle.solidFromString(insetFill);
    const FillStyle capFill = FillStyle.solidFromString(
      shown("#3c4457", "#d5dae5")
    );
    const StrokeStyle capStroke = StrokeStyle.solidFromString(
      shown("#5a657d", "#75829a")
    );
    foreach (ref stick; sticks) {
      c.setFillStyle(socketFill);
      c.fill(stick.socket);
      c.setFillStyle(capFill);
      c.setStrokeStyle(capStroke);
      c.setLineWidth(2);
      c.fill(stick.cap);
      c.stroke(stick.cap);
    }

    // 6. Center menu / home buttons
    c.setFillStyle(FillStyle.solidFromString("#64748b"));
    c.fill(menuButtons);

    c.setFillStyle(FillStyle.solidFromString(insetFill));
    c.setStrokeStyle(StrokeStyle.solidFromString("#64748b"));
    c.setLineWidth(2);
    c.fill(homeButton);
    c.stroke(homeButton);
  }

  UiSystem ui;
  ModelReader!GamepadPageModel fReader;
  Widget root;
  Widget canvasWidget;

  Path2d leftBumper;
  Path2d rightBumper;
  Path2d bodyPath;
  Path2d dpad;
  Path2d dpadCenter;
  FaceButton[4] faceButtons;
  AnalogStick[2] sticks;
  Path2d menuButtons;
  Path2d homeButton;
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto parent = new Widget(ui.nextWidgetId());
  parent.name = "testParent";
  auto handle = ui.getModelStore().createShared!GamepadPageModel();
  auto page = new GamepadPage(ui, parent, handle.reader());

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(page.getRootWidget());
  assert(page.getDrawWidget().rect == RectF(320, 98, 600, 400));
  assert(page.formatStatus() == "Path2d SVG & color helpers (600x400)");

  void checkPathInCanvas(const Path2d p) {
    assert(p !is null);
    assert(!p.isEmpty());
    const RectF b = p.getBounds();
    assert(b.width > 0 && b.height > 0);
    assert(b.x >= 0 && b.y >= 0);
    assert(b.x + b.width <= 600 && b.y + b.height <= 400);
  }

  checkPathInCanvas(page.leftBumper);
  checkPathInCanvas(page.rightBumper);
  checkPathInCanvas(page.bodyPath);
  checkPathInCanvas(page.dpad);
  checkPathInCanvas(page.dpadCenter);
  foreach (ref btn; page.faceButtons) {
    checkPathInCanvas(btn.path);
  }
  foreach (ref stick; page.sticks) {
    checkPathInCanvas(stick.socket);
    checkPathInCanvas(stick.cap);
  }
  checkPathInCanvas(page.menuButtons);
  checkPathInCanvas(page.homeButton);
}
