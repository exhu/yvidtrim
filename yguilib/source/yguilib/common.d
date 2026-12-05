/**
 * common.d - Public value types shared across `yguilib` packages (e.g.
 * `yguilib.widget` and `yguilib.controls`).
 */
module yguilib.common;

import yguilib.render.render_types : ColorF;

/// Triplet of background, border, and text colors for a styled control widget.
struct WidgetColors {
  ColorF bg;
  ColorF border;
  ColorF text;
}
