/**
 * knob_page.d - Page 8 showcase for a "drag value" knob using
 * CursorCapture.lock (hidden cursor, unbounded relative deltas).
 */
module guidemo.pages.knob_page;

import guidemo.common : highlightTextColor, hintTextColor, makeSectionCard,
  tintBg, tintLine;
import guidemo.model : KnobPageModel;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelReader;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_sync : updateCaption;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.input_comp : CursorCapture;

/// Event ids emitted by the Page 8 drag value box.
struct KnobPageEvents {
  EventId down;
  EventId drag;
  EventId up;
}

/// Page 8 widget container showcasing a cursor-locked drag value box.
final class KnobPage {
  @disable this();

  /// Constructs KnobPage with a read-only model `reader`.
  this(
    UiSystem ui,
    Widget parent,
    ModelReader!KnobPageModel reader
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!KnobPageEvents("guidemo.knob");
    fReader = reader;
    root = new Widget(ui.nextWidgetId());
    root.name = "knobPage";
    root.rect = RectF(0, 0, 1280, 720);
    parent.addChild(root);

    buildDragValueSection();
    if (!fReader.getSlotId().isNull) {
      ui.getModelStore().watchWidgetView(fReader.getSlotId(), root, &update);
    }
  }

  invariant {
    assert(root !is null);
  }

  /// Syncs the value label and drag highlight from the model.
  void update() {
    if (!fReader.changed()) {
      return;
    }
    updateCaption(valueLabel, formatValue());
  }

  /// Returns the formatted knob value shown in the drag box.
  string formatValue() {
    import std.format : format;

    const auto m = fReader.get();
    return format("%.2f%s", m.value, m.dragging ? "  (dragging)" : "");
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    return format("Value: %.2f", fReader.get().value);
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns the widget displaying the knob value.
  Widget getValueBox() {
    return valueBoxWidget;
  }

  /// Returns whether the page is visible.
  bool getVisible() const {
    return root.visible;
  }

private:
  void buildDragValueSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 605, 280),
      "1. Drag Value Box (CursorCapture.lock)",
      "knobCard"
    );

    valueBoxWidget = WidgetBuilder.make(ui)
      .parent(card)
      .name("knobValueBox")
      .rect(RectF(16, 44, 240, 48))
      .roundBg(tintBg(ColorF(0.10f, 0.16f, 0.24f, 1.0f)))
      .bgRadius(6.0f)
      .border(tintLine(ColorF(0.35f, 0.60f, 0.95f, 1.0f)))
      .borderWidth(1.0f)
      .onMouseDown(fEvents.down)
      .onMouseDrag(fEvents.drag, CursorCapture.lock)
      .onMouseUp(fEvents.up)
      .build();

    valueLabel = WidgetBuilder.make(ui)
      .parent(valueBoxWidget)
      .name("knobValueLabel")
      .rect(RectF(0, 14, 240, 20))
      .text(formatValue())
      .textColor(highlightTextColor)
      .fontSize(16.0f)
      .textAlign(TextLabel.Alignment.center)
      .build();

    WidgetBuilder.make(ui)
      .parent(card)
      .name("knobHelpLabel")
      .rect(RectF(16, 108, 570, 150))
      .text(
        "- Press and drag horizontally on the box to change the value\n" ~
          "  (0.01 per pixel of relative motion).\n" ~
          "- The cursor is hidden while dragging; motion is unbounded\n" ~
          "  (window and screen edges do not stop it).\n" ~
          "- On release the cursor returns to the press point.\n" ~
          "- Vertical drag is ignored."
      )
      .textColor(hintTextColor)
      .fontSize(13.0f)
      .multiline(true)
      .build();
  }

  UiSystem ui;
  const KnobPageEvents fEvents;
  ModelReader!KnobPageModel fReader;
  Widget root;
  Widget valueBoxWidget;
  Widget valueLabel;
}
