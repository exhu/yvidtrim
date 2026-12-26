/**
 * file_icons.d - The icons of the rows in a file dialog. Apps get them from
 * `yguilib.controls.file_dialog`.
 */
module yguilib.controls.internal.file_icons;

import yguilib.widgets.icon_comp : VectorIcon;

package(yguilib):

/// A filled folder with a tab.
enum folderGlyph = VectorIcon(
  "M3 5H10L12 7.5H21V19H3Z",
  "M3 5H10L12 7.5H21V19H3Z"
);

/// The outline of a page with a folded corner.
enum fileGlyph = VectorIcon("", pageOutline);

/// A page with a play mark.
enum videoFileGlyph = VectorIcon("M10 11L16 14.5L10 18Z", pageOutline);

private:

enum pageOutline = "M5 3H14L19 8V21H5ZM14 3V8H19";

// The path data can be parsed.
unittest {
  import yguilib.widgets.icon_comp : IconComponent;

  foreach (icon; [folderGlyph, fileGlyph, videoFileGlyph]) {
    auto comp = new IconComponent();
    assert(comp.setIcon(icon));
    assert(!comp.getStrokePath().isEmpty());
  }
}
