module helloworld.view;

import helloworld.model : HelloModel;
import yguilib.events.event_id : EventId;
import yguilib.controls.ui_layers : UiLayers, UiLayersBuilder;
import yguilib.model_store : ModelReader;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.layout_comp : AlignItems, JustifyContent;

/// Event set of the Hello World example (prefix `"helloworld"`), registered
/// by `HelloView`.
struct HelloEvents {
  /// View event emitted when the color-cycle button is pressed.
  EventId cycleColor;
}

/// View constructing the centered Hello World text and color button.
final class HelloView {
public:
  @disable this();

  this(UiSystem ui, ModelReader!HelloModel reader) {
    assert(ui !is null, "UiSystem must not be null");
    this.ui = ui;
    fReader = reader;
    fEvents = ui.getEvents().registerSet!HelloEvents("helloworld");
    buildTree();
    if (!fReader.getSlotId().isNull) {
      ui.getModelStore().watchWidgetView(fReader.getSlotId(), root, &update);
    }
  }

  invariant {
    assert(ui !is null);
    assert(root !is null);
    assert(content !is null);
    assert(helloLabel !is null);
    assert(cycleBtn !is null);
  }

  void update() {
    if (!fReader.changed()) {
      return;
    }
    const ColorF color = fReader.get().currentColor();
    if (helloLabel.components.textLabel !is null &&
        helloLabel.components.textLabel.color != color) {
      helloLabel.components.textLabel.color = color;
      helloLabel.update(WidgetUpdateScope.visuals);
    }
  }

  /// Returns the registered event set of this view.
  HelloEvents events() {
    return fEvents;
  }

  Widget rootWidget() {
    return root;
  }

  Widget contentWidget() {
    return content;
  }

private:
  void buildTree() {
    UiLayersBuilder layersBuilder;
    layersBuilder
      .rootName("helloRoot")
      .rootRect(RectF(0, 0, 640, 480));
    layersBuilder.content
      .name("helloContent")
      .bgColor(ColorF(0.08f, 0.09f, 0.12f, 1.0f))
      .configure((WidgetBuilder b) {
        b.flexColumn()
          .justify(JustifyContent.center)
          .alignItems(AlignItems.center)
          .gap(16.0f);
      });
    UiLayers layers = layersBuilder.build(ui);
    root = layers.root;
    content = layers.content;

    helloLabel = WidgetBuilder.make(ui)
      .parent(content)
      .name("helloLabel")
      .rect(RectF(0, 0, 0, 0))
      .autoSize()
      .text("Hello, World!")
      .textColor(fReader.get().currentColor())
      .fontSize(32.0f)
      .textAlign(TextLabel.Alignment.center)
      .build();

    cycleBtn = WidgetBuilder.make(ui)
      .parent(content)
      .name("cycleColorBtn")
      .rect(RectF(0, 0, 180, 40))
      .fixedSize(180.0f, 40.0f)
      .roundBg(ColorF(0.18f, 0.24f, 0.34f, 1.0f))
      .bgRadius(6.0f)
      .roundBorder(ColorF(0.35f, 0.45f, 0.62f, 1.0f))
      .borderWidth(1.0f)
      .text("Cycle Text Color")
      .textColor(ColorF(0.95f, 0.95f, 0.95f, 1.0f))
      .fontSize(14.0f)
      .textAlign(TextLabel.Alignment.center)
      .onMouseDown(fEvents.cycleColor)
      .build();
  }

  UiSystem ui;
  HelloEvents fEvents;
  ModelReader!HelloModel fReader;
  Widget root;
  Widget content;
  Widget helloLabel;
  Widget cycleBtn;
}

unittest {
  import helloworld.model : helloTextPalette;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.layout_comp : FlexDirection, SizingMode;

  auto ui = makeHeadlessUiSystem();
  auto handle = ui.getModelStore().createShared!HelloModel();
  auto view = new HelloView(ui, handle.reader());

  Widget root = view.rootWidget();
  Widget content = view.contentWidget();
  assert(root !is null);
  assert(content !is null);
  assert(root.getChildren().length == 4);
  assert(root.getChildren()[0] is content);
  assert(root.getChildren()[1] is ui.getDialogLayer());
  assert(root.getChildren()[2] is ui.getPopupMenuLayer());
  assert(root.getChildren()[3] is ui.getTooltipLayer());
  assert(content.getChildren().length == 2);

  void verifyAllNamed(Widget w) {
    assert(w !is null);
    assert(w.name.length > 0, "All widgets must be named");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(root);

  auto fc = content.components.flexContainer;
  assert(fc !is null);
  assert(fc.direction == FlexDirection.column);
  assert(fc.justify == JustifyContent.center);
  assert(fc.alignItems == AlignItems.center);
  assert(fc.gap == 16.0f);

  Widget label = content.getChildren()[0];
  assert(label.name == "helloLabel");
  assert(label.components.textLabel !is null);
  assert(label.components.textLabel.caption == "Hello, World!");
  assert(label.components.textLabel.color == helloTextPalette[0]);
  assert(label.components.size !is null);
  assert(label.components.size.width.mode == SizingMode.auto_);
  assert(label.components.size.height.mode == SizingMode.auto_);

  Widget btn = content.getChildren()[1];
  assert(btn.name == "cycleColorBtn");
  assert(btn.components.size !is null);
  assert(btn.components.size.width.mode == SizingMode.fixed);
  assert(btn.components.size.height.mode == SizingMode.fixed);
  assert(btn.components.mouseEvent !is null);
  assert(btn.components.mouseEvent.mouseDown ==
    ui.getEvents().set!HelloEvents().cycleColor);

  handle.mutate((m) { m.colorIndex = 1; });
  runQueuedEvents(ui);
  assert(label.components.textLabel.color == helloTextPalette[1]);
}
