/**
 * icon_comp.d - Vector icon of a widget (`yguilib.controls.button` builds icon
 * buttons with it), drawn by `WidgetPainterSystem` with the Canvas API.
 */
module yguilib.widgets.icon_comp;

import yguilib.render.path2d : Path2d;
import yguilib.style : IconStyle;
import yguilib.widgets.widget : WidgetComponent;

/// A monochrome glyph as SVG path data in a square `viewBox` x `viewBox` box.
struct VectorIcon {
  /// Areas filled with the icon colour (empty = none).
  string fill;
  /// Lines stroked with the icon colour (empty = none).
  string stroke;
  /// Side of the coordinate box the path data is written in (> 0).
  float viewBox = 24.0f;
}

/**
 * Shows a `VectorIcon` centered in the content rect, in the colour of the
 * widget's `TextLabel` (which it replaces). Does not affect auto size.
 */
final class IconComponent : WidgetComponent {
  IconStyle style;

  VectorIcon getIcon() const nothrow @safe @nogc {
    return fIcon;
  }

  /**
   * Replaces the icon and parses its paths. Returns false, doing nothing,
   * when `icon` is already shown. The caller invalidates the widget.
   */
  bool setIcon(in VectorIcon icon) {
    assert(icon.viewBox > 0, "viewBox must be > 0");
    if (icon == fIcon) {
      return false;
    }
    fIcon = icon;
    parse(fFillPath, icon.fill);
    parse(fStrokePath, icon.stroke);
    return true;
  }

package(yguilib):
  Path2d getFillPath() nothrow @safe @nogc {
    return fFillPath;
  }

  Path2d getStrokePath() nothrow @safe @nogc {
    return fStrokePath;
  }

private:
  VectorIcon fIcon;
  Path2d fFillPath;
  Path2d fStrokePath;

  /// Parses `data` into `path`; `path` becomes null for empty data.
  static void parse(ref Path2d path, string data) {
    if (data.length == 0) {
      path = null;
      return;
    }
    path = new Path2d();
    const bool ok = path.addSvgPath(data);
    assert(ok, "invalid icon path data: " ~ data);
  }
}

unittest {
  auto comp = new IconComponent();
  const VectorIcon icon = VectorIcon("M4 4H20V20Z", "");
  assert(comp.setIcon(icon));
  assert(comp.getIcon() == icon);
  assert(!comp.getFillPath().isEmpty());
  assert(comp.getStrokePath() is null);
  auto path = comp.getFillPath();
  assert(!comp.setIcon(icon));
  assert(comp.getFillPath() is path);
  assert(comp.setIcon(VectorIcon("", "M4 4L20 20")));
  assert(comp.getFillPath() is null);
  assert(!comp.getStrokePath().isEmpty());
}
