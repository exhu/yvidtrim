/**
 * The look of the transport bar: glyphs, sizes and colours. A theme is
 * another `TransportStyle` value, passed to `MainViewParams`. Also the colours
 * of what is drawn over the video, which stays dark in the light theme.
 */
module yvidtrim.uitree.theme;

import std.typecons : Nullable;
import yguilib.render.render_types : ColorF;
import yguilib.style : ButtonStyle, darkPalette, IconStyle, WidgetColors;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.widgets.icon_comp : VectorIcon;
import yguilib.widgets.layout_comp : Insets;

/// Transport bar glyphs, in a 24x24 box.
struct TransportIcons {
  VectorIcon skipStart = VectorIcon("M19 6L9 12L19 18Z", "M6 6V18");
  VectorIcon rewind = VectorIcon("M11 6L3 12L11 18Z M21 6L13 12L21 18Z", "");
  VectorIcon stepBack = VectorIcon("M13 6L4 12L13 18Z M18 6H20V18H18Z", "");
  VectorIcon play = VectorIcon("M8 5L19 12L8 19Z", "");
  VectorIcon pause = VectorIcon("M7 5H10V19H7Z M14 5H17V19H14Z", "");
  VectorIcon stepForward = VectorIcon("M11 6L20 12L11 18Z M4 6H6V18H4Z", "");
  VectorIcon fastForward = VectorIcon(
    "M3 6L11 12L3 18Z M13 6L21 12L13 18Z", ""
  );
  VectorIcon skipEnd = VectorIcon("M5 6L15 12L5 18Z", "M18 6V18");
  /// Opening bracket with an arrow into the range.
  VectorIcon markIn = VectorIcon(
    "M12 8L18 12L12 16Z", "M10 4H6V20H10"
  );
  /// Closing bracket with an arrow into the range.
  VectorIcon markOut = VectorIcon(
    "M12 8L6 12L12 16Z", "M14 4H18V20H14"
  );
  /// Arrow back to the opening bracket.
  VectorIcon jumpMarkIn = VectorIcon(
    "M20 7L12 12L20 17Z", "M10 4H6V20H10"
  );
  /// Arrow forward to the closing bracket.
  VectorIcon jumpMarkOut = VectorIcon(
    "M4 7L12 12L4 17Z", "M14 4H18V20H14"
  );
  /// Both brackets with arrows out to them: the marks at the ends.
  VectorIcon resetMarks = VectorIcon(
    "M7 12L11 8V16Z M17 12L13 8V16Z", "M6 4H3V20H6 M18 4H21V20H18"
  );
  /// A folder (open video file).
  VectorIcon openFile = VectorIcon(
    "", "M3 6H9L11 8H21V19H3Z"
  );
  /// A camera.
  VectorIcon saveFrame = VectorIcon(
    "",
    "M3 8H7L9 5H15L17 8H21V19H3Z M8.5 13A3.5 3.5 0 1 0 15.5 13"
    ~ "A3.5 3.5 0 1 0 8.5 13Z"
  );
  /// Step mode: one frame (a film frame).
  VectorIcon stepModeFrame = VectorIcon("", "M5 7H19V17H5Z M9 7V17 M15 7V17");
  /// Step mode: half speed (a slow arrow).
  VectorIcon stepModeHalf = VectorIcon("M7 6L17 12L7 18Z", "M4 6V18");
  /// Step mode: one second (a clock).
  VectorIcon stepModeSecond = VectorIcon(
    "", "M12 4A8 8 0 1 0 12 20A8 8 0 1 0 12 4 M12 8V12L15 14"
  );
  VectorIcon loop = VectorIcon(
    "",
    "M17 3L21 7L17 11 M3 12V11A4 4 0 0 1 7 7H21 "
    ~ "M7 21L3 17L7 13 M21 12V13A4 4 0 0 1 17 17H3"
  );
  VectorIcon volume = VectorIcon(
    "M3 9H7L12 5V19L7 15H3Z",
    "M15.5 9A4 4 0 0 1 15.5 15 M18 6A8 8 0 0 1 18 18"
  );
  VectorIcon volumeMuted = VectorIcon(
    "M3 9H7L12 5V19L7 15H3Z", "M16 9L22 15 M22 9L16 15"
  );
  /// Status bar: the export keeps the audio (a waveform).
  VectorIcon audioKept = VectorIcon(
    "", "M4 10V14 M8 6V18 M12 3V21 M16 7V17 M20 10V14"
  );
  /// Status bar: the export has no audio (the waveform struck through).
  VectorIcon audioRemoved = VectorIcon(
    "", "M4 10V14 M8 8V16 M12 9V15 M16 8V16 M20 10V14 M3 3L21 21"
  );
  VectorIcon fullscreenEnter = VectorIcon(
    "", "M4 9V4H9 M15 4H20V9 M20 15V20H15 M9 20H4V15"
  );
  VectorIcon fullscreenExit = VectorIcon(
    "", "M9 4V9H4 M20 9H15V4 M15 20V15H20 M4 15H9V20"
  );
  /// An eye.
  VectorIcon preview = VectorIcon(
    "",
    "M3 12C7 4.5 17 4.5 21 12C17 19.5 7 19.5 3 12Z "
    ~ "M9 12A3 3 0 1 0 15 12A3 3 0 1 0 9 12Z"
  );
  /// Arrow leaving a tray.
  VectorIcon exportFile = VectorIcon(
    "", "M12 15V4 M7 9L12 4L17 9 M4 14V20H20V14"
  );
  /// Three sliders.
  VectorIcon options = VectorIcon(
    "",
    "M4 6H13 M17 6H20 M15 4V8 M4 12H7 M11 12H20 M9 10V14 "
    ~ "M4 18H15 M19 18H20 M17 16V20"
  );
  VectorIcon info = VectorIcon(
    "",
    "M3 12A9 9 0 1 0 21 12A9 9 0 1 0 3 12Z M12 11V17 M12 7.5V7.6"
  );
  VectorIcon help = VectorIcon(
    "",
    "M8 8A4 4 0 1 1 14 11.5C12.7 12.3 12 13 12 15 M12 19V19.1"
  );
}

/// Look of the transport bar, in logical units.
struct TransportStyle {
  TransportIcons icons;
  IconStyle icon;

  /// Press animation and state colours of the buttons.
  ButtonStyle button;
  float buttonWidth = 36.0f;
  float playButtonWidth = 48.0f;
  /// Export options button is wider than the rest: it is a touch target.
  float optionsButtonWidth = 48.0f;
  float buttonHeight = 28.0f;
  float buttonRadius = 4.0f;
  /// Symmetric padding; the bottom part gives the icon sink room to move.
  Insets buttonPadding = Insets.vh(4.0f, 4.0f);

  /// Colours of the engaged toggle buttons.
  WidgetColors loopOn = ButtonStyle.init.checked;
  WidgetColors fullscreenOn = ButtonStyle.init.checked;
  WidgetColors muteOn = WidgetColors.fromRoles(
    ColorRole.dangerBg, ColorRole.dangerBorder, ColorRole.onAccent
  );

  ThemeColor barBg = ThemeColor.fromRole(ColorRole.surface);
  float barHeight = 38.0f;
  /// Symmetric padding of the bar.
  Insets barPadding = Insets.vh(4.0f, 10.0f);
  float gap = 6.0f;

  ThemeColor separator = ThemeColor.fromRole(ColorRole.borderMuted);
  float separatorHeight = 22.0f;
  float separatorMargin = 4.0f;

  /// Minimum height of the info strip under the video (tall enough for the
  /// timecode button); it grows when its items wrap onto more rows.
  float infoStripHeight = 34.0f;
  /// Timecode button in the info strip; clicking it opens jump-to-timecode.
  /// This is the space left and right of the text.
  float timecodePaddingX = 12.0f;
  /// Fixed, so that a new text during playback does not need a layout. Fits
  /// "frame 000000  [-0.5x]" and "frame 0000000  [-32x]".
  float timecodeWidth = 410.0f;
  float timecodeHeight = 30.0f;
  float timecodeFontSize = 14.0f;
}

/// Area around the video, and behind "No video".
enum letterboxColor = ColorF(0.03f, 0.03f, 0.04f, 1.0f);
/// Background and border of the small badges over the video.
enum videoBadgeBg = ColorF(0.08f, 0.10f, 0.14f, 0.84f);
/// ditto
enum videoBadgeBorder = ColorF(0.32f, 0.42f, 0.56f, 0.90f);
/// Text over the video.
enum videoOverlayText = ColorF(0.95f, 0.97f, 1.0f, 1.0f);

/// Returns `style` with its dark theme colours in all themes, for buttons
/// over the video.
ButtonStyle alwaysDarkButtonStyle(in ButtonStyle style) {
  ButtonStyle dark = style;
  foreach (ref part; dark.tupleof) {
    static if (is(typeof(part) == WidgetColors)) {
      part = darkColors(part);
    } else static if (is(typeof(part) == Nullable!WidgetColors)) {
      if (!part.isNull) {
        part = darkColors(part.get);
      }
    }
  }
  return dark;
}

private WidgetColors darkColors(WidgetColors colors) {
  foreach (ref color; colors.tupleof) {
    color = color.resolve(darkPalette);
  }
  return colors;
}

// No state of an always dark button follows the theme.
unittest {
  ButtonStyle themed;
  themed.focused = themed.hovered;
  const dark = alwaysDarkButtonStyle(themed);
  foreach (i, ref part; dark.tupleof) {
    static if (is(immutable typeof(part) == immutable WidgetColors)) {
      foreach (j, ref color; part.tupleof) {
        assert(color.isFixed());
        assert(color == themed.tupleof[i].tupleof[j].resolve(darkPalette));
      }
    }
  }
  assert(dark.focused.get.bg == themed.hovered.bg.resolve(darkPalette));
}

// Every glyph has valid path data.
unittest {
  import yguilib.render.path2d : Path2d;

  const TransportIcons icons;
  foreach (const ref icon; icons.tupleof) {
    assert(icon.fill.length > 0 || icon.stroke.length > 0);
    foreach (data; [icon.fill, icon.stroke]) {
      scope path = new Path2d();
      assert(data.length == 0 || path.addSvgPath(data), data);
    }
  }
}
