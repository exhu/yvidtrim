/**
 * message_box_icons.d - The one-colour icons of the message box.
 *
 * Each is a filled shape with its symbol cut out. The painter fills with the
 * non-zero rule, so the outer shapes run clockwise (on screen) and the
 * cut-outs counter-clockwise.
 */
module yguilib.controls.internal.message_box_icons;

import yguilib.widgets.icon_comp : VectorIcon;

package(yguilib):

/// A disc with a cross.
enum errorIcon = VectorIcon(
  disc ~
  "M8.9 6.8L6.8 8.9L9.9 12L6.8 15.1L8.9 17.2L12 14.1L15.1 17.2" ~
  "L17.2 15.1L14.1 12L17.2 8.9L15.1 6.8L12 9.9Z",
  ""
);

/// A disc with a question mark.
enum questionIcon = VectorIcon(
  disc ~
  "M8 9.4H11A1 1 0 0 1 13 9.4C13 10.9 10.5 10.6 10.5 11.6V14.8H13.5" ~
  "V13.1A4 4 0 1 0 8 9.4Z" ~
  "M12 16.1A1.7 1.7 0 1 0 12 19.5A1.7 1.7 0 1 0 12 16.1Z",
  ""
);

/// A triangle with an exclamation mark.
enum warningIcon = VectorIcon(
  "M12 1.5L23.2 21.5H0.8Z" ~
  "M10.4 8L10.8 14.8H13.2L13.6 8Z" ~
  "M12 16.2A1.7 1.7 0 1 0 12 19.6A1.7 1.7 0 1 0 12 16.2Z",
  ""
);

/// A disc with the letter i.
enum infoIcon = VectorIcon(
  disc ~
  "M12 5.1A1.8 1.8 0 1 0 12 8.7A1.8 1.8 0 1 0 12 5.1Z" ~
  "M10.4 10.3V18.5H13.6V10.3Z",
  ""
);

private:

enum disc = "M12 1A11 11 0 1 1 12 23A11 11 0 1 1 12 1Z";

// Painted as the message box does it: the cut-outs stay open.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, near;
  import yguilib.render.render_types : ColorF, PointF, RectF;
  import yguilib.style : IconStyle, MessageBoxStyle;
  import yguilib.widgets.drawing_comp : TextLabel;
  import yguilib.widgets.icon_comp : IconComponent;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.internal.widget_painter : WidgetPainterSystem;
  import yguilib.widgets.widget : Widget;

  /// Points of the 24 x 24 box inside the shape and inside its cut-outs.
  static struct Sample {
    VectorIcon icon;
    PointF[] solid;
    PointF[] open;
  }

  const Sample[] samples = [
    Sample(errorIcon,
      [PointF(12, 4), PointF(4, 12)],
      [PointF(12, 12), PointF(9, 9), PointF(15, 15)]),
    Sample(questionIcon,
      [PointF(4, 12), PointF(12, 3)],
      [PointF(12, 6.75f), PointF(12, 13), PointF(12, 17.75f)]),
    Sample(warningIcon,
      [PointF(6, 18.5f), PointF(18, 18.5f)],
      [PointF(12, 11), PointF(12, 18)]),
    Sample(infoIcon,
      [PointF(4, 12), PointF(18, 12)],
      [PointF(12, 7), PointF(12, 15)]),
  ];

  auto gw = GlTestWindow("test_message_box_icons");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  auto r = gw.getRenderer();
  auto collector = new VisibleWidgetsCollector;
  auto painter = new WidgetPainterSystem;

  foreach (sample; samples) {
    // Twice the box, so that box coordinates are half pixels.
    auto w = new Widget(1);
    w.rect = RectF(0, 0, 48, 48);
    w.components.textLabel = new TextLabel("", ColorF(0, 1, 0, 1));
    w.components.icon = new IconComponent();
    w.components.icon.style = IconStyle(
      48, MessageBoxStyle.init.iconStrokeWidth
    );
    w.components.icon.setIcon(sample.icon);
    r.clearFrame(ColorF(0, 0, 0, 1));
    painter.drawTree(
      collector.collectVisibleWithViewport(w, 320, 240, false), r
    );
    r.flush();
    foreach (p; sample.solid) {
      assert(near(cast(int)(p.x * 2), cast(int)(p.y * 2), 0, 255, 0, 8));
    }
    foreach (p; sample.open) {
      assert(near(cast(int)(p.x * 2), cast(int)(p.y * 2), 0, 0, 0, 8));
    }
  }
}
