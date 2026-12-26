/**
 * style.d - The look of all built-in widgets: color triplets, shared
 * palettes, primitive defaults and the style structs of built-in components.
 */
module yguilib.style;

import std.typecons : Nullable;
import std.meta : allSatisfy;
import yguilib.render.font : defaultFontPtSize;
import yguilib.render.render_types : black, ColorF, lerpColor, PointF,
  ReliefShades;
import yguilib.theme : ColorRole, isLight, isThemeColorArg, ThemeColor,
  themeColorFrom, ThemeKind, ThemeModel, ThemePalette;
import yguilib.widgets.input_comp : PressRepeat;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.layout_comp : Insets;

/// Triplet of background, border, and text colors for a styled control widget.
struct WidgetColors {
  /// Sets background, border and text in this order; each is a `ColorF` or a
  /// `ThemeColor`, omitted ones stay opaque black.
  this(C...)(C colors)
  if (C.length >= 1 && C.length <= 3 && allSatisfy!(isThemeColorArg, C)) {
    static foreach (i; 0 .. C.length) {
      this.tupleof[i] = themeColorFrom(colors[i]);
    }
  }

  /// Returns the triplet of three palette roles.
  static WidgetColors fromRoles(
    ColorRole bg, ColorRole border, ColorRole text
  ) pure nothrow @safe @nogc {
    WidgetColors c;
    c.bg = fromRole(bg);
    c.border = fromRole(border);
    c.text = fromRole(text);
    return c;
  }

  ThemeColor bg;
  ThemeColor border;
  ThemeColor text;
}

/// Drop shadow of a widget background (see `Background.shadow`).
struct BoxShadow {
  /// `color` is a `ColorF` or a `ThemeColor`.
  this(C)(PointF offset, float blur, C color) if (isThemeColorArg!C) {
    this.offset = offset;
    this.blur = blur;
    this.color = themeColorFrom(color);
  }

  /// Shadow offset from the widget rect, logic units.
  PointF offset;
  /// Blur amount, logic units (see `render.canvas_types.Shadow.blur`).
  float blur = 0;
  /// Shadow colour; alpha 0 disables the shadow.
  ThemeColor color = ColorF(0, 0, 0, 0);

  /// True when the shadow would produce visible output.
  bool isVisible() const nothrow @safe @nogc {
    return color.isVisible()
      && (blur > 0 || offset.x != 0 || offset.y != 0);
  }
}

unittest {
  assert(!BoxShadow.init.isVisible());
  BoxShadow s;
  s.color = ColorF(0, 0, 0, 0.5f);
  assert(!s.isVisible());
  s.offset = PointF(2, 3);
  assert(s.isVisible());
  s.color = ColorF(0, 0, 0, 0);
  assert(!s.isVisible());
}

/// Shared disabled state palette for composite control buttons.
enum defaultDisabledColors = WidgetColors.fromRoles(
  ColorRole.controlDisabledBg,
  ColorRole.controlDisabledBorder,
  ColorRole.textDisabled
);

/// Focused colours of a `ButtonBuilder` button with default resting colours.
enum defaultButtonFocusedColors = WidgetColors.fromRoles(
  ColorRole.controlHoverBg, ColorRole.controlHoverBorder, ColorRole.text
);

/// Resting border colour of the default button of a dialog
/// (`ButtonBuilder.defaultButton`) with default resting colours.
enum dialogDefaultButtonBorder = fromRole(ColorRole.accentBorder);

/// `Background.relief` of a fully raised, a flat and a fully sunken face.
enum reliefRaised = 1.0f;
enum reliefFlat = 0.0f; /// ditto
enum reliefSunken = -1.0f; /// ditto

/// Shading of the relief look (`ControlLook.relief`) in the dark theme.
enum darkReliefShades = ReliefShades(0.09f, 0.22f, 0.26f, 0.45f, 0.30f);

/// Shading of the relief look in the light themes. Their controls are
/// nearly white, so mostly the darker lower part shows the shape.
enum lightReliefShades = ReliefShades(0.22f, 0.13f, 0.85f, 0.20f, 0.22f);

/// Returns the shading of the relief look in theme `kind`.
ReliefShades reliefShadesFromKind(ThemeKind kind) pure nothrow @safe @nogc {
  return isLight(kind) ? lightReliefShades : darkReliefShades;
}

/// Default corner radius of the `roundBg`/ `roundBorder` builder methods.
enum defaultRoundRadius = 6.0f;

/// Default corner radius of a `Background` component.
enum defaultBackgroundRadius = 15.0f;

/// Default corner radius of a `Border` component.
enum defaultBorderRadius = 10.0f;

/// Default width of a `Border` component.
enum defaultBorderWidth = 2.0f;

/// Colour and width of a border created by `WidgetBuilder`.
enum defaultBuilderBorderColor = fromRole(ColorRole.text);
enum defaultBuilderBorderWidth = 1.0f;

/// Default text colour of a `TextLabel` component.
enum defaultTextLabelColor = fromRole(ColorRole.text);

/// Default dash and gap lengths of a dashed `Border`.
enum defaultBorderDashLen = 5.0f;
enum defaultBorderDashGap = 2.0f;

/// Default size of a `Button` built with an empty rect.
enum defaultButtonWidth = 100.0f;
enum defaultButtonHeight = 36.0f;

/// Default color around the fitted frame of a `VideoSurface`.
enum defaultVideoLetterbox = black;

/// Default tooltip fade durations in seconds.
enum defaultTooltipFadeInSec = 0.12f;
enum defaultTooltipFadeOutSec = 0.22f;

/// Shape of the checkmark of checkboxes and checkable menu items. Points and
/// stroke width are fractions of the box size.
struct CheckmarkStyle {
  PointF start = PointF(0.22f, 0.52f);
  PointF corner = PointF(0.43f, 0.74f);
  PointF end = PointF(0.79f, 0.28f);
  float strokeWidth = 0.13f;
}

/// Size of a vector icon (`widgets.icon_comp`), in logical units.
struct IconStyle {
  /// Side of the square the icon box is scaled to (shrunk to fit).
  float size = 16.0f;
  /// Width of the stroked lines; does not scale with `size`.
  float strokeWidth = 1.75f;
}

/// Visual style of the focus ring.
struct FocusRingStyle {
  /// Ring colour: reads on the surfaces and on accent backgrounds.
  ThemeColor color = fromRole(ColorRole.focusRing);
  /// Ring thickness in logic points (grows inwards from the ring rect).
  float lineWidth = 2.0f;
  /// Distance from the widget edge to the ring's outer edge (positive =
  /// inside the widget, so ancestor clipping does not cut it).
  float inset = 1.0f;
  /// Corner radius of the ring (0 draws a square outline).
  float cornerRadius = 3.0f;
}

/// Underline of the access key in a caption while Alt is held, in the colour of
/// the caption (see `AccessKey`).
struct AccessKeyStyle {
  /// Line thickness in logic points; at least one pixel is drawn.
  float lineWidth = 1.0f;
  /// Distance from the baseline to the line in logic points.
  float gap = 1.0f;
}

/// Press animation and state colours of a `StateLook`, e.g. of a button.
struct ButtonStyle {
  /// Resting colours; the builder's bg/border/text settings override them.
  WidgetColors normal = WidgetColors.fromRoles(
    ColorRole.controlBg, ColorRole.controlBorder, ColorRole.text
  );
  /// Fully pressed colours.
  WidgetColors pressed = WidgetColors.fromRoles(
    ColorRole.controlPressedBg, ColorRole.controlPressedBorder, ColorRole.text
  );
  /// Fully hovered colours, shown only below a `HoverState` and while not
  /// checked.
  WidgetColors hovered = WidgetColors.fromRoles(
    ColorRole.controlHoverBg, ColorRole.controlHoverBorder, ColorRole.text
  );
  /// Resting colours while the widget has visible (keyboard or API) focus and
  /// is not checked; hover and press fade from them. Null keeps `normal`, so
  /// that only the focus ring shows; `ButtonBuilder` fills in
  /// `defaultButtonFocusedColors` if `normal` is the default.
  Nullable!WidgetColors focused;
  /// Resting colours while a toggle/checkable button is checked.
  WidgetColors checked = WidgetColors.fromRoles(
    ColorRole.toggleBg, ColorRole.toggleBorder, ColorRole.onAccent
  );
  /// Muted colours shown while the button is disabled.
  WidgetColors disabled = defaultDisabledColors;
  /// Relief of the face (see `Background.relief`) by state.
  float relief = reliefRaised;
  float pressedRelief = reliefSunken;
  float checkedRelief = -0.7f;
  float disabledRelief = 0.3f;
  /// Caption sink distance in pixels when fully pressed.
  float sinkPx = 2.0f;
  /// Seconds to animate from normal to fully pressed.
  float pressInSec = 0.06f;
  /// Seconds to animate from fully pressed back to normal.
  float pressOutSec = 0.15f;
  /// Seconds to animate from normal to fully hovered.
  float hoverInSec = 0.28f;
  /// Seconds to animate from fully hovered back to normal.
  float hoverOutSec = 0.28f;
}

/// Visual styling options of a `Checkbox`.
struct CheckboxStyle {
  /// Side length of the square checkbox box in logical pixels.
  float boxSize = 18.0f;
  /// Corner radius of the checkbox box in logical pixels.
  float boxRadius = 3.0f;
  /// Horizontal gap between the box and the caption in logical pixels.
  float boxGap = 8.0f;
  /// Border width of the checkbox box in logical pixels.
  float borderWidth = 1.5f;
  /// Caption font size in points.
  float fontSize = 13.0f;
  /// Outer padding of the checkbox widget.
  Insets padding = Insets(4.0f, 4.0f, 4.0f, 4.0f);

  /// Box fill colour when unchecked.
  ThemeColor boxBg = fromRole(ColorRole.fieldBg);
  /// Box border colour when unchecked.
  ThemeColor boxBorder = fromRole(ColorRole.controlBorder);
  /// Box fill colour while pressed.
  ThemeColor pressedBoxBg = fromRole(ColorRole.controlPressedBg);
  /// Checkmark stroke colour while pressed.
  ThemeColor pressedCheckColor = fromRole(ColorRole.text);
  /// Box fill colour when checked.
  ThemeColor checkedBoxBg = fromRole(ColorRole.toggleBg);
  /// Box border colour when checked.
  ThemeColor checkedBoxBorder = fromRole(ColorRole.toggleBorder);
  /// Checkmark stroke colour when checked.
  ThemeColor checkColor = fromRole(ColorRole.onAccent);
  /// Caption text colour when enabled.
  ThemeColor textColor = fromRole(ColorRole.text);

  /// Muted box fill colour when disabled.
  ThemeColor disabledBoxBg = defaultDisabledColors.bg;
  /// Muted box border colour when disabled.
  ThemeColor disabledBoxBorder = defaultDisabledColors.border;
  /// Muted checkmark colour when disabled.
  ThemeColor disabledCheckColor = defaultDisabledColors.text;
  /// Muted caption colour when disabled.
  ThemeColor disabledTextColor = defaultDisabledColors.text;
}

/// Visual styling and positioning options for a tooltip popup layer.
struct TooltipStyle {
  WidgetColors colors = WidgetColors.fromRoles(
    ColorRole.surfaceRaised, ColorRole.border, ColorRole.text
  );
  float cornerRadius = 5.0f;
  float borderWidth = 1.0f;
  float fontSize = 12.0f;
  Insets padding = Insets.vh(6.0f, 10.0f);
  float maxWidth = 360.0f;
  float maxHeight = float.infinity;
  float edgeMargin = 8.0f;
  float flipGap = 8.0f;
  PointF cursorOffset = PointF(12.0f, 18.0f);
  /// Drop shadow at full opacity (fades with the popup; alpha 0 disables).
  BoxShadow shadow = BoxShadow(
    PointF(2.0f, 3.0f), 6.0f, fromRole(ColorRole.shadow)
  );
}

/// Visual styling and placement options of a popup menu.
struct PopupMenuStyle {
  ThemeColor bg = fromRole(ColorRole.surfaceRaised);
  ThemeColor border = fromRole(ColorRole.border);
  ThemeColor text = fromRole(ColorRole.text);
  ThemeColor disabledText = fromRole(ColorRole.textDisabled);
  ThemeColor shortcutText = fromRole(ColorRole.textMuted);
  ThemeColor highlightBg = fromRole(ColorRole.accent);
  ThemeColor highlightText = fromRole(ColorRole.onAccent);
  ThemeColor separator = fromRole(ColorRole.borderMuted);
  float fontSize = 13.0f;
  float rowHeight = 26.0f;
  Insets panelPadding = Insets.vh(4.0f, 4.0f);
  Insets rowPadding = Insets.vh(0.0f, 10.0f);
  /// Minimum gap between the label and the shortcut columns.
  float shortcutGap = 24.0f;
  /// Width of the leading checkmark column when a menu has checkable items.
  float checkColumnWidth = 14.0f;
  /// Gap between the checkmark column and the item label.
  float checkGap = 6.0f;
  float separatorHeight = 9.0f;
  float separatorThickness = 1.0f;
  float minWidth = 160.0f;
  float cornerRadius = 6.0f;
  float highlightRadius = 4.0f;
  float borderWidth = 1.0f;
  /// Minimum distance between the panel and the layer edges.
  float edgeMargin = 4.0f;
  /// Offset of the panel's top-left corner from the open point.
  PointF cursorOffset = PointF(1.0f, 1.0f);
  /// Drop shadow of the panel (alpha 0 disables it).
  BoxShadow shadow = BoxShadow(
    PointF(3.0f, 4.0f), 8.0f, fromRole(ColorRole.shadow)
  );
}

/// Geometry of the drop-down chevron of a combobox, in logical units.
struct ComboBoxArrowStyle {
  float width = 9.0f;
  float height = 4.5f;
  float strokeWidth = 1.5f;
  /// Space between the caption area and the chevron.
  float gap = 8.0f;
}

/// Visual style of a combobox: its button and drop-down menu.
struct ComboBoxStyle {
  ButtonStyle button;
  PopupMenuStyle menu;
  /// Chevron marking the drop-down.
  ComboBoxArrowStyle arrow;
}

/// Visual style of a text edit.
struct TextEditStyle {
  ThemeColor bg = fromRole(ColorRole.fieldBg);
  ThemeColor border = fromRole(ColorRole.controlBorder);
  ThemeColor text = fromRole(ColorRole.text);
  /// Text colour of a `TextEditComponent.readOnly` edit.
  ThemeColor readOnlyText = fromRole(ColorRole.textMuted);
  ThemeColor selectionBg = fromRole(ColorRole.selectionBg);
  ThemeColor caret = fromRole(ColorRole.text);
  ThemeColor preeditUnderline = fromRole(ColorRole.warning);
  /// Thickness of the IME preedit underline in logical pixels.
  float preeditUnderlineWidth = 1.0f;
  /// Font point size.
  float fontSize = defaultFontPtSize;
  /// Registered font name; empty uses the default font.
  string font;
  float cornerRadius = 4.0f;
  float borderWidth = 1.0f;
  Insets padding = Insets(4.0f, 6.0f, 4.0f, 6.0f);
  /// Caret width in logical pixels.
  float caretWidth = 1.0f;
  /// Caret blink half-period in milliseconds.
  uint blinkMs = 530;
}

/// Shape, caption font and padding of a `Button`.
struct ButtonShapeStyle {
  /// Corner radius; 0 gives a rectangular background and border.
  float cornerRadius = 6.0f;
  /// Border width; 0 omits the border.
  float borderWidth = 1.0f;
  float fontSize = 13.0f;
  Insets padding = Insets(6.0f, 14.0f, 6.0f, 14.0f);
}

/// Visual styling and sizing configuration for a Scrollbar.
struct ScrollbarStyle {
  float thickness = 22.0f;
  float arrowButtonSize = 22.0f;
  float gap = 2.0f;
  float trackPadding = 2.0f;
  float minThumbSize = 20.0f;
  float cornerRadius = 4.0f;
  float thumbCornerRadius = 3.0f;
  /// Triangle of the arrow buttons (shrunk to fit a thin bar).
  IconStyle arrowIcon;
  /// Icon padding of the arrow buttons; the vertical part gives the
  /// icon sink room to move.
  Insets arrowPadding = Insets.vh(1.0f, 0.0f);
  /// Icon sink distance of a fully pressed arrow button.
  float arrowSinkPx = 1.0f;
  float arrowBorderWidth = 1.0f;
  float trackBorderWidth = 1.0f;
  float thumbBorderWidth = 1.0f;

  ThemeColor trackBg = fromRole(ColorRole.surfaceSunken);
  ThemeColor trackBorder = fromRole(ColorRole.borderMuted);

  WidgetColors arrow = WidgetColors.fromRoles(
    ColorRole.controlBg, ColorRole.controlBorder, ColorRole.text
  );
  WidgetColors thumb = WidgetColors.fromRoles(
    ColorRole.thumb, ColorRole.thumbBorder, ColorRole.text
  );
  WidgetColors thumbDrag = WidgetColors.fromRoles(
    ColorRole.thumbActive, ColorRole.thumbActiveBorder, ColorRole.text
  );
  WidgetColors disabled = defaultDisabledColors;
  /// Auto-repeat of the dec/inc arrow buttons while held.
  PressRepeat arrowRepeat = PressRepeat(true, 400, 50);
}

/// Default visual dimensions and font metrics for header tab buttons.
enum defaultTabButtonWidth = 138.0f;
enum defaultTabButtonHeight = 30.0f;
enum defaultTabButtonRadius = 4.0f;
enum defaultTabButtonFontSize = 13.0f;

/// Visual colors for active and inactive tab buttons.
enum tabActiveBg = fromRole(ColorRole.accent);
enum tabActiveBorder = fromRole(ColorRole.accentBorder);
enum tabActiveText = fromRole(ColorRole.onAccent);

enum tabInactiveBg = fromRole(ColorRole.controlBg);
enum tabInactiveBorder = fromRole(ColorRole.controlBorder);
enum tabInactiveText = fromRole(ColorRole.text);

/// Color triplets for active and inactive tab button states.
enum tabActiveColors = WidgetColors(
  tabActiveBg,
  tabActiveBorder,
  tabActiveText
);
enum tabInactiveColors = WidgetColors(
  tabInactiveBg,
  tabInactiveBorder,
  tabInactiveText
);

/// Visual styling and sizing configuration for tab buttons.
struct TabButtonStyle {
  float width = defaultTabButtonWidth;
  float height = defaultTabButtonHeight;
  /// When true (for horizontal `FlexDirection.row` strips), each tab button
  /// sizes its width to its caption (at least `minWidth`) instead of `width`.
  bool autoWidth = false;
  /// Minimum width of a tab button when `autoWidth` is true.
  float minWidth = 0.0f;
  float cornerRadius = defaultTabButtonRadius;
  float fontSize = defaultTabButtonFontSize;
  Insets padding = Insets(5, 8, 5, 8);
  /// Border width of tab and arrow buttons.
  float borderWidth = 1.0f;
  WidgetColors active = tabActiveColors;
  WidgetColors inactive = tabInactiveColors;
  /// Pressed colours, press timing and caption sink of tab and arrow
  /// buttons (`normal` is replaced by `active` / `inactive`).
  ButtonStyle press = ButtonStyle.init;

  /// Returns `press` with its resting colours replaced by `normal`.
  ButtonStyle pressStyleWith(in WidgetColors normal) const {
    ButtonStyle s = press;
    s.normal = normal;
    return s;
  }
}

/// Default gap between the tab buttons of a `TabControl`.
enum defaultTabGap = 10.0f;

/// Visual styling and sizing configuration for buttons inside a TabControl.
struct TabControlStyle {
  TabButtonStyle button;
  WidgetColors disabled = defaultDisabledColors;
  float arrowButtonSize = 26.0f;
  float arrowGap = 6.0f;
  /// Triangle of the scroll arrow buttons.
  IconStyle arrowIcon;
  /// Icon padding of the scroll arrow buttons.
  Insets arrowPadding = Insets.vh(2.0f, 4.0f);
  /// Auto-repeat of the scroll arrows while held (tab buttons never repeat).
  PressRepeat arrowRepeat = PressRepeat(true);
  /// Notebook look, for a strip touching the panel of its pages: the tabs are
  /// open towards the panel, and only the active one covers the baseline.
  bool joined = false;
  /// Line between the strip and the panel, `button.borderWidth` thick; only
  /// with `joined`.
  ThemeColor baseline = fromRole(ColorRole.border);
  /// How much shorter than the active tab the inactive ones are on the side
  /// away from the panel; only with `joined`.
  float inactiveInset = 2.0f;
}

/// Colors of the inactive tabs of a `TabbedPanel` with joined tabs; differ
/// from the panel (`surface`) and from a dialog card (`surfaceRaised`).
enum tabJoinedInactiveColors = WidgetColors(
  ThemeColor.fromPair(
    ColorF(0.17f, 0.19f, 0.24f), ColorF(0.89f, 0.905f, 0.93f)
  ),
  fromRole(ColorRole.border),
  fromRole(ColorRole.textMuted)
);

/// Visual styling and layout configuration for a `TabbedPanel`. With a frame
/// and no `panelGap` the tabs are joined to the panel: the active one has the
/// panel's background and border, and `tabs.button.active` / `inactive` are
/// not used.
struct TabbedPanelStyle {
  TabControlStyle tabs;
  float tabGap = 4.0f;
  float panelGap = 0.0f;
  ThemeColor contentBg = fromRole(ColorRole.surface);
  ThemeColor contentBorder = fromRole(ColorRole.border);
  /// Radius of the panel background; the border is square.
  float contentRadius = 0.0f;
  float contentBorderWidth = 1.0f;
  Insets contentPadding = Insets.all(12.0f);
  /// Caption color of the active joined tab.
  ThemeColor joinedActiveText = fromRole(ColorRole.text);
  /// Colors of the inactive joined tabs.
  WidgetColors joinedInactive = tabJoinedInactiveColors;

  /// Returns `tabs` with the look joined to the panel.
  TabControlStyle joinedTabs() const {
    TabControlStyle s = tabs;
    s.joined = true;
    s.baseline = contentBorder;
    s.button.borderWidth = contentBorderWidth;
    s.button.active = WidgetColors(contentBg, contentBorder, joinedActiveText);
    s.button.inactive = joinedInactive;
    return s;
  }
}

/// Default main-axis size in logical points for unmeasured `VirtList` items.
enum defaultVirtListItemMainSize = 48.0f;

/// Visual styling and layout configuration for a `VirtList` composite control.
struct VirtListStyle {
  float scrollbarThickness = 18.0f;
  float scrollbarGap = 4.0f;
  float itemGap = 4.0f;
  float defaultItemMainSize = defaultVirtListItemMainSize;
  float cornerRadius = 6.0f;
  Insets viewportPadding = Insets.all(4.0f);
  ThemeColor viewportBg = fromRole(ColorRole.surface);
  ThemeColor viewportBorder = fromRole(ColorRole.border);
  ThemeColor cornerBg = fromRole(ColorRole.surfaceSunken);
  ThemeColor cornerBorder = fromRole(ColorRole.borderMuted);
  float viewportBorderWidth = 1.0f;
  float cornerBorderWidth = 1.0f;
  ScrollbarStyle scrollbarStyle;
}

/// Default line step increment in logical points for `j`/`k`/arrow keys.
enum defaultScrollableTextBoxLineStep = 24.0f;

/// Default wheel step increment in logical points per wheel notch.
enum defaultScrollableTextBoxWheelStep = 40.0f;

/// Visual styling and scroll configuration for `ScrollableTextBox`.
struct ScrollableTextBoxStyle {
  ThemeColor selectionBg = fromRole(ColorRole.selectionBg);
  float scrollbarThickness = 18.0f;
  float scrollbarGap = 6.0f;
  float lineStep = defaultScrollableTextBoxLineStep;
  float wheelStep = defaultScrollableTextBoxWheelStep;
  float cornerRadius = 6.0f;
  float borderWidth = 1.0f;
  float fontSize = 13.0f;
  Insets viewportPadding = Insets.all(10.0f);
  ThemeColor viewportBg = fromRole(ColorRole.surface);
  ThemeColor viewportBorder = fromRole(ColorRole.border);
  ThemeColor textColor = fromRole(ColorRole.text);
  TextLabel.Alignment textAlign = TextLabel.Alignment.left;
  ScrollbarStyle scrollbarStyle;
}

/// Visual styling and sizing of the built-in dialog parts.
struct DialogStyle {
  /// Backdrop colour of the dialog layer: a semitransparent dim.
  ThemeColor backdrop = fromRole(ColorRole.backdrop);
  /// Default dialog card width.
  float cardWidth = 480.0f;
  /// Default dialog card height.
  float cardHeight = 320.0f;
  /// Default card width of a text dialog.
  float textCardWidth = 640.0f;
  /// Default card height of a text dialog.
  float textCardHeight = 480.0f;
  /// Inner padding of a dialog card on every side.
  float cardPadding = 16.0f;
  /// Gap between the children of a dialog card (header, body, ...).
  float cardGap = 10.0f;
  /// Corner radius of a dialog card.
  float cardRadius = 8.0f;
  /// Default dialog card background colour.
  ThemeColor cardBg = fromRole(ColorRole.surfaceRaised);
  /// Default dialog card border colour.
  ThemeColor cardBorder = fromRole(ColorRole.border);
  /// Border width of a dialog card.
  float cardBorderWidth = 1.0f;
  /// Default dialog card drop shadow (right-bottom).
  BoxShadow cardShadow = BoxShadow(
    PointF(4.0f, 6.0f), 16.0f, fromRole(ColorRole.shadow)
  );
  /// Height of a dialog header row.
  float headerHeight = 30.0f;
  /// Gap between the title and the Close button of a dialog header.
  float headerGap = 12.0f;
  /// Initial height of the dialog header title label.
  float titleHeight = 24.0f;
  /// Default dialog header title colour.
  ThemeColor titleColor = fromRole(ColorRole.text);
  /// Dialog header title font size in points.
  float titleFontSize = 16.0f;
  /// Side of the square header Close button.
  float closeButtonSize = 28.0f;
  /// Symmetric padding of the Close button; the bottom part gives the X icon
  /// sink room to move on press.
  Insets closeButtonPadding = Insets.vh(4.0f, 4.0f);
  /// Side of the X icon of the Close button.
  float closeIconSize = 14.0f;
  /// Line width of the X icon of the Close button.
  float closeIconStrokeWidth = 2.0f;
  /// Resting colours of the header Close button.
  WidgetColors closeButtonColors = WidgetColors.fromRoles(
    ColorRole.dangerBg, ColorRole.dangerBorder, ColorRole.onAccent
  );
  /// Pressed colours of the header Close button.
  WidgetColors closeButtonPressed = WidgetColors(
    ThemeColor.fromPair(
      ColorF(0.40f, 0.10f, 0.10f, 1.0f), ColorF(0.50f, 0.09f, 0.09f, 1.0f)
    ),
    fromRole(ColorRole.dangerBorder),
    fromRole(ColorRole.onAccent)
  );
  /// Minimum width of the other header buttons.
  float headerButtonMinWidth = 76.0f;
  /// Height of the other header buttons.
  float headerButtonHeight = 28.0f;
  /// Corner radius of the header buttons.
  float headerButtonRadius = 4.0f;
  /// Caption padding of the header text buttons.
  Insets headerButtonPadding = Insets.vh(4.0f, 10.0f);
  /// Caption font size of the header text buttons in points.
  float headerButtonFontSize = 12.5f;
  /// Fallback minimum width when resizing a dialog with no explicit minWidth.
  float minResizeWidth = 240.0f;
  /// Fallback minimum height when resizing a dialog with no explicit minHeight.
  float minResizeHeight = 160.0f;
  /// Minimum clearance from parent/window edges when clamping resized dialogs.
  float resizeMargin = 8.0f;

  /// Returns the `ButtonStyle` of the header Close button: red danger colours
  /// with the standard button press timing, relief and sink.
  ButtonStyle closeButtonStyle() const {
    ButtonStyle s;
    s.normal = closeButtonColors;
    s.pressed = closeButtonPressed;
    return s;
  }
}

/// Visual styling and sizing of a `ResizeGrip` corner handle.
struct ResizeGripStyle {
  /// Side of the square hit-test box in logical units.
  float size = 14.0f;
  /// Side of the diagonal grip vector icon in logical units.
  float iconSize = 12.0f;
  /// Stroke width of the diagonal grip lines in logical units.
  float iconStrokeWidth = 1.5f;
  /// Distance from the parent's inner border edge to the grip's outer edge.
  float cornerInset = 3.0f;
  /// Resting icon colour.
  ThemeColor color = fromRole(ColorRole.textMuted);
  /// Hovered icon colour.
  ThemeColor hoverColor = fromRole(ColorRole.text);
  /// Active (pressed / dragging) icon colour.
  ThemeColor activeColor = fromRole(ColorRole.accent);
  float hoverInSec = 0.12f;
  float hoverOutSec = 0.18f;
  float pressInSec = 0.05f;
  float pressOutSec = 0.12f;

  /// Returns a `ButtonStyle` for `StateLook` with transparent bg and border.
  ButtonStyle stateLookStyle() const {
    const transparent = ThemeColor(ColorF(0, 0, 0, 0));
    ButtonStyle s;
    s.normal = WidgetColors(transparent, transparent, color);
    s.hovered = WidgetColors(transparent, transparent, hoverColor);
    s.pressed = WidgetColors(transparent, transparent, activeColor);
    s.checked = WidgetColors(transparent, transparent, activeColor);
    s.disabled = WidgetColors(
      transparent, transparent, defaultDisabledColors.text
    );
    s.relief = reliefFlat;
    s.pressedRelief = reliefFlat;
    s.checkedRelief = reliefFlat;
    s.disabledRelief = reliefFlat;
    s.sinkPx = 0.0f;
    s.hoverInSec = hoverInSec;
    s.hoverOutSec = hoverOutSec;
    s.pressInSec = pressInSec;
    s.pressOutSec = pressOutSec;
    return s;
  }
}

/// Visual styling and sizing of the message box.
struct MessageBoxStyle {
  /// Side of the icon square.
  float iconSize = 40.0f;
  /// Outline width rounding the corners of the icon shapes; it narrows the
  /// cut-outs by as much.
  float iconStrokeWidth = 1.0f;
  /// Gap between the icon and the text.
  float iconGap = 14.0f;
  /// Width the message text wraps at.
  float textMaxWidth = 420.0f;
  /// Width of the narrowest box.
  float minWidth = 320.0f;
  /// Gap between the buttons.
  float buttonGap = 8.0f;
  float buttonMinWidth = 80.0f;
  float buttonHeight = 30.0f;
  ThemeColor textColor = fromRole(ColorRole.text);
  ThemeColor infoColor = fromRole(ColorRole.accent);
  ThemeColor questionColor = fromRole(ColorRole.accent);
  ThemeColor warningColor = fromRole(ColorRole.warning);
  ThemeColor errorColor = fromRole(ColorRole.danger);
}

/// Look of the file dialogs (see `yguilib.controls.file_dialog`).
struct FileDialogStyle {
  /// Largest size of the card; it is smaller in a small window.
  float cardWidth = 820.0f;
  float cardHeight = 560.0f;
  /// Space kept between the card and the window edges.
  float cardMargin = 8.0f;
  /// The card gets no narrower than this.
  float cardMinWidth = 560.0f;
  /// The card gets no shorter than this.
  float cardMinHeight = 360.0f;
  /// Extra card width for the preview pane.
  float previewWidth = 240.0f;
  /// The preview is hidden in a narrower card, to leave space for the names.
  float previewMinCardWidth = 760.0f;
  float sidebarWidth = 150.0f;
  /// Gap between controls in a row and between the panes.
  float gap = 8.0f;
  float buttonHeight = 30.0f;
  float buttonMinWidth = 80.0f;
  float filterWidth = 300.0f;
  float fontSize = 13.0f;
  /// Height and gap of the buttons in the sidebar.
  float placeHeight = 26.0f;
  float placeGap = 2.0f;
  float placeRadius = 4.0f;
  Insets placePadding = Insets.vh(4.0f, 8.0f);
  /// Height of the column headers.
  float columnHeaderHeight = 24.0f;
  Insets columnHeaderPadding = Insets.vh(2.0f, 8.0f);
  float columnHeaderRadius = 3.0f;
  float columnGap = 4.0f;
  float sizeColumnWidth = 84.0f;
  float dateColumnWidth = 100.0f;
  /// Icon that shows the sort direction.
  IconStyle sortIcon = IconStyle(12.0f, 0.0f);
  float rowHeight = 26.0f;
  float rowRadius = 3.0f;
  float rowPadding = 4.0f;
  IconStyle rowIcon = IconStyle(18.0f, 1.6f);
  /// Width of the dialog that asks for the name of a new folder.
  float newFolderWidth = 380.0f;
  float fieldHeight = 30.0f;

  ThemeColor text = fromRole(ColorRole.text);
  ThemeColor textMuted = fromRole(ColorRole.textMuted);
  /// Files that cannot be selected.
  ThemeColor textDimmed = fromRole(ColorRole.textDisabled);
  ThemeColor errorText = fromRole(ColorRole.danger);
  ThemeColor folderIcon = fromRole(ColorRole.accent);
  ThemeColor fileIcon = fromRole(ColorRole.textMuted);
  ThemeColor previewBg = fromRole(ColorRole.surface);
  ThemeColor previewBorder = fromRole(ColorRole.border);

  /// Returns the look of a list row; a selected one is checked.
  ButtonStyle rowStyle() const {
    return flatStyle(fromRole(ColorRole.surface));
  }

  /// Returns the look of a place; that of the shown directory is checked.
  ButtonStyle placeStyle() const {
    return flatStyle(fromRole(ColorRole.surfaceRaised));
  }

private:
  /// Without relief, press animation or visible border.
  ButtonStyle flatStyle(in ThemeColor bg) const {
    const hoverBg = fromRole(ColorRole.controlHoverBg);
    const selectedBg = fromRole(ColorRole.selectionBg);
    ButtonStyle s;
    s.normal = WidgetColors(bg, bg, text);
    s.hovered = WidgetColors(hoverBg, hoverBg, text);
    s.pressed = WidgetColors(selectedBg, selectedBg, text);
    s.checked = WidgetColors(selectedBg, selectedBg, text);
    s.disabled = WidgetColors(bg, bg, textDimmed);
    s.relief = reliefFlat;
    s.pressedRelief = reliefFlat;
    s.checkedRelief = reliefFlat;
    s.disabledRelief = reliefFlat;
    s.sinkPx = 0.0f;
    s.hoverInSec = 0.08f;
    s.hoverOutSec = 0.12f;
    return s;
  }
}

/// Default popup menu backdrop colour: fully transparent (no background).
enum defaultPopupMenuBackdropColor = ThemeColor(ColorF(0, 0, 0, 0));

/// Default content layer background colour: transparent (no background).
enum defaultContentBgColor = ThemeColor(ColorF(0, 0, 0, 0));

/// Colors of the dark theme.
immutable ThemePalette darkPalette = ThemePalette.fromEntries(
  ThemeKind.dark, [
    PaletteEntry(ColorRole.windowBg, ColorF(0.15f, 0.15f, 0.18f)),
    PaletteEntry(ColorRole.surface, ColorF(0.08f, 0.10f, 0.14f)),
    PaletteEntry(ColorRole.surfaceRaised, ColorF(0.12f, 0.14f, 0.18f)),
    PaletteEntry(ColorRole.surfaceSunken, ColorF(0.10f, 0.12f, 0.15f)),
    PaletteEntry(ColorRole.fieldBg, ColorF(0.10f, 0.11f, 0.14f)),
    PaletteEntry(ColorRole.border, ColorF(0.30f, 0.35f, 0.45f)),
    PaletteEntry(ColorRole.borderMuted, ColorF(0.24f, 0.27f, 0.34f)),
    PaletteEntry(ColorRole.controlBg, ColorF(0.20f, 0.22f, 0.28f)),
    PaletteEntry(ColorRole.controlBorder, ColorF(0.35f, 0.38f, 0.48f)),
    PaletteEntry(ColorRole.controlHoverBg, ColorF(0.28f, 0.38f, 0.55f)),
    PaletteEntry(ColorRole.controlHoverBorder, ColorF(0.50f, 0.70f, 1.0f)),
    PaletteEntry(ColorRole.controlPressedBg, ColorF(0.12f, 0.13f, 0.17f)),
    PaletteEntry(ColorRole.controlPressedBorder, ColorF(0.55f, 0.60f, 0.75f)),
    PaletteEntry(ColorRole.controlDisabledBg, ColorF(0.11f, 0.12f, 0.15f)),
    PaletteEntry(ColorRole.controlDisabledBorder, ColorF(0.19f, 0.21f, 0.25f)),
    PaletteEntry(ColorRole.text, ColorF(0.95f, 0.95f, 0.95f)),
    PaletteEntry(ColorRole.textMuted, ColorF(0.62f, 0.67f, 0.76f)),
    PaletteEntry(ColorRole.textDisabled, ColorF(0.42f, 0.45f, 0.52f)),
    PaletteEntry(ColorRole.accent, ColorF(0.20f, 0.45f, 0.85f)),
    PaletteEntry(ColorRole.accentBorder, ColorF(0.40f, 0.70f, 1.0f)),
    PaletteEntry(ColorRole.toggleBg, ColorF(0.16f, 0.44f, 0.62f)),
    PaletteEntry(ColorRole.toggleBorder, ColorF(0.34f, 0.76f, 0.96f)),
    PaletteEntry(ColorRole.onAccent, ColorF(1.0f, 1.0f, 1.0f)),
    PaletteEntry(ColorRole.thumb, ColorF(0.32f, 0.46f, 0.68f)),
    PaletteEntry(ColorRole.thumbBorder, ColorF(0.45f, 0.62f, 0.88f)),
    PaletteEntry(ColorRole.thumbActive, ColorF(0.42f, 0.62f, 0.92f)),
    PaletteEntry(ColorRole.thumbActiveBorder, ColorF(0.62f, 0.80f, 1.0f)),
    PaletteEntry(ColorRole.selectionBg, ColorF(0.22f, 0.40f, 0.70f)),
    PaletteEntry(ColorRole.focusRing, ColorF(0.25f, 0.62f, 1.0f)),
    PaletteEntry(ColorRole.danger, ColorF(0.95f, 0.45f, 0.45f)),
    PaletteEntry(ColorRole.dangerBg, ColorF(0.58f, 0.20f, 0.20f)),
    PaletteEntry(ColorRole.dangerBorder, ColorF(0.88f, 0.36f, 0.36f)),
    PaletteEntry(ColorRole.warning, ColorF(0.95f, 0.80f, 0.30f)),
    PaletteEntry(ColorRole.success, ColorF(0.40f, 0.85f, 0.55f)),
    PaletteEntry(ColorRole.backdrop, ColorF(0.02f, 0.03f, 0.05f, 0.72f)),
    PaletteEntry(ColorRole.shadow, ColorF(0.0f, 0.0f, 0.0f, 0.5f)),
  ]
);

/// Colors of the light theme.
immutable ThemePalette lightPalette = ThemePalette.fromEntries(
  ThemeKind.light, [
    PaletteEntry(ColorRole.windowBg, ColorF(0.90f, 0.91f, 0.93f)),
    PaletteEntry(ColorRole.surface, ColorF(0.96f, 0.965f, 0.975f)),
    PaletteEntry(ColorRole.surfaceRaised, ColorF(1.0f, 1.0f, 1.0f)),
    PaletteEntry(ColorRole.surfaceSunken, ColorF(0.92f, 0.93f, 0.95f)),
    PaletteEntry(ColorRole.fieldBg, ColorF(1.0f, 1.0f, 1.0f)),
    PaletteEntry(ColorRole.border, ColorF(0.72f, 0.75f, 0.80f)),
    PaletteEntry(ColorRole.borderMuted, ColorF(0.82f, 0.84f, 0.88f)),
    PaletteEntry(ColorRole.controlBg, ColorF(0.98f, 0.985f, 0.99f)),
    PaletteEntry(ColorRole.controlBorder, ColorF(0.56f, 0.60f, 0.67f)),
    PaletteEntry(ColorRole.controlHoverBg, ColorF(0.86f, 0.92f, 1.0f)),
    PaletteEntry(ColorRole.controlHoverBorder, ColorF(0.25f, 0.52f, 0.90f)),
    PaletteEntry(ColorRole.controlPressedBg, ColorF(0.80f, 0.84f, 0.90f)),
    PaletteEntry(ColorRole.controlPressedBorder, ColorF(0.35f, 0.50f, 0.75f)),
    PaletteEntry(ColorRole.controlDisabledBg, ColorF(0.93f, 0.935f, 0.945f)),
    PaletteEntry(ColorRole.controlDisabledBorder, ColorF(0.83f, 0.85f, 0.88f)),
    PaletteEntry(ColorRole.text, ColorF(0.10f, 0.12f, 0.16f)),
    PaletteEntry(ColorRole.textMuted, ColorF(0.36f, 0.40f, 0.47f)),
    PaletteEntry(ColorRole.textDisabled, ColorF(0.60f, 0.63f, 0.68f)),
    PaletteEntry(ColorRole.accent, ColorF(0.15f, 0.42f, 0.82f)),
    PaletteEntry(ColorRole.accentBorder, ColorF(0.10f, 0.32f, 0.68f)),
    PaletteEntry(ColorRole.toggleBg, ColorF(0.12f, 0.45f, 0.66f)),
    PaletteEntry(ColorRole.toggleBorder, ColorF(0.08f, 0.36f, 0.55f)),
    PaletteEntry(ColorRole.onAccent, ColorF(1.0f, 1.0f, 1.0f)),
    PaletteEntry(ColorRole.thumb, ColorF(0.62f, 0.70f, 0.82f)),
    PaletteEntry(ColorRole.thumbBorder, ColorF(0.50f, 0.60f, 0.75f)),
    PaletteEntry(ColorRole.thumbActive, ColorF(0.42f, 0.56f, 0.78f)),
    PaletteEntry(ColorRole.thumbActiveBorder, ColorF(0.30f, 0.45f, 0.70f)),
    PaletteEntry(ColorRole.selectionBg, ColorF(0.68f, 0.82f, 1.0f)),
    PaletteEntry(ColorRole.focusRing, ColorF(0.04f, 0.18f, 0.48f)),
    PaletteEntry(ColorRole.danger, ColorF(0.78f, 0.15f, 0.15f)),
    PaletteEntry(ColorRole.dangerBg, ColorF(0.78f, 0.20f, 0.20f)),
    PaletteEntry(ColorRole.dangerBorder, ColorF(0.62f, 0.14f, 0.14f)),
    PaletteEntry(ColorRole.warning, ColorF(0.52f, 0.34f, 0.0f)),
    PaletteEntry(ColorRole.success, ColorF(0.08f, 0.46f, 0.22f)),
    PaletteEntry(ColorRole.backdrop, ColorF(0.10f, 0.12f, 0.16f, 0.45f)),
    PaletteEntry(ColorRole.shadow, ColorF(0.0f, 0.0f, 0.0f, 0.25f)),
  ]
);

/// Colors of the light theme with high contrast. `controlBg` is not quite
/// white, so that the lit edge of raised controls still shows.
immutable ThemePalette lightContrastPalette = ThemePalette.fromEntries(
  ThemeKind.lightContrast, [
    PaletteEntry(ColorRole.windowBg, ColorF(0.90f, 0.91f, 0.93f)),
    PaletteEntry(ColorRole.surface, ColorF(0.96f, 0.965f, 0.975f)),
    PaletteEntry(ColorRole.surfaceRaised, ColorF(1.0f, 1.0f, 1.0f)),
    PaletteEntry(ColorRole.surfaceSunken, ColorF(0.92f, 0.93f, 0.95f)),
    PaletteEntry(ColorRole.fieldBg, ColorF(1.0f, 1.0f, 1.0f)),
    PaletteEntry(ColorRole.border, ColorF(0.42f, 0.45f, 0.51f)),
    PaletteEntry(ColorRole.borderMuted, ColorF(0.58f, 0.61f, 0.66f)),
    PaletteEntry(ColorRole.controlBg, ColorF(0.98f, 0.985f, 0.99f)),
    PaletteEntry(ColorRole.controlBorder, ColorF(0.28f, 0.31f, 0.37f)),
    PaletteEntry(ColorRole.controlHoverBg, ColorF(0.82f, 0.90f, 1.0f)),
    PaletteEntry(ColorRole.controlHoverBorder, ColorF(0.10f, 0.34f, 0.70f)),
    PaletteEntry(ColorRole.controlPressedBg, ColorF(0.74f, 0.79f, 0.87f)),
    PaletteEntry(ColorRole.controlPressedBorder, ColorF(0.16f, 0.28f, 0.50f)),
    PaletteEntry(ColorRole.controlDisabledBg, ColorF(0.93f, 0.935f, 0.945f)),
    PaletteEntry(ColorRole.controlDisabledBorder, ColorF(0.64f, 0.66f, 0.70f)),
    PaletteEntry(ColorRole.text, ColorF(0.0f, 0.0f, 0.0f)),
    PaletteEntry(ColorRole.textMuted, ColorF(0.15f, 0.17f, 0.21f)),
    PaletteEntry(ColorRole.textDisabled, ColorF(0.40f, 0.42f, 0.46f)),
    PaletteEntry(ColorRole.accent, ColorF(0.08f, 0.30f, 0.66f)),
    PaletteEntry(ColorRole.accentBorder, ColorF(0.04f, 0.20f, 0.48f)),
    PaletteEntry(ColorRole.toggleBg, ColorF(0.06f, 0.33f, 0.50f)),
    PaletteEntry(ColorRole.toggleBorder, ColorF(0.03f, 0.22f, 0.36f)),
    PaletteEntry(ColorRole.onAccent, ColorF(1.0f, 1.0f, 1.0f)),
    PaletteEntry(ColorRole.thumb, ColorF(0.36f, 0.47f, 0.64f)),
    PaletteEntry(ColorRole.thumbBorder, ColorF(0.22f, 0.32f, 0.48f)),
    PaletteEntry(ColorRole.thumbActive, ColorF(0.20f, 0.36f, 0.60f)),
    PaletteEntry(ColorRole.thumbActiveBorder, ColorF(0.08f, 0.20f, 0.42f)),
    PaletteEntry(ColorRole.selectionBg, ColorF(0.62f, 0.78f, 1.0f)),
    PaletteEntry(ColorRole.focusRing, ColorF(0.02f, 0.12f, 0.36f)),
    PaletteEntry(ColorRole.danger, ColorF(0.64f, 0.08f, 0.08f)),
    PaletteEntry(ColorRole.dangerBg, ColorF(0.62f, 0.12f, 0.12f)),
    PaletteEntry(ColorRole.dangerBorder, ColorF(0.45f, 0.06f, 0.06f)),
    PaletteEntry(ColorRole.warning, ColorF(0.40f, 0.25f, 0.0f)),
    PaletteEntry(ColorRole.success, ColorF(0.03f, 0.34f, 0.15f)),
    PaletteEntry(ColorRole.backdrop, ColorF(0.10f, 0.12f, 0.16f, 0.45f)),
    PaletteEntry(ColorRole.shadow, ColorF(0.0f, 0.0f, 0.0f, 0.35f)),
  ]
);

/// Creates the model of the current theme with the built-in palettes; it
/// starts with the `defaultThemeKind` theme.
ThemeModel makeThemeModel() {
  return new ThemeModel(darkPalette, lightPalette, lightContrastPalette);
}

private:

alias fromRole = ThemeColor.fromRole;
alias PaletteEntry = ThemePalette.Entry;

version (unittest) {
  /// WCAG contrast ratio of two opaque colors.
  double contrastFromColors(ColorF a, ColorF b) {
    import std.algorithm.comparison : max, min;

    static double linearFromChannel(double c) {
      return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ^^ 2.4;
    }

    static double luminanceFromColor(ColorF c) {
      return 0.2126 * linearFromChannel(c.r) +
        0.7152 * linearFromChannel(c.g) + 0.0722 * linearFromChannel(c.b);
    }

    const double la = luminanceFromColor(a);
    const double lb = luminanceFromColor(b);
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
  }
}

// The text stays readable on the gradient of a raised face: a caption covers
// at most the middle half of it, where the shading has half its strength.
unittest {
  import std.format : format;

  static void check(
    const ref ThemePalette p, ColorRole fg, ColorRole bg, double least
  ) {
    const shades = reliefShadesFromKind(p.kind);
    const ColorF face = p.colorFromRole(bg);
    foreach (end; [
      lerpColor(face, ColorF(1, 1, 1), shades.light * 0.5f),
      lerpColor(face, black, shades.dark * 0.5f)
    ]) {
      const double contrast = contrastFromColors(p.colorFromRole(fg), end);
      assert(contrast >= least,
        format("%s: %s on %s is %.2f", p.kind, fg, bg, contrast));
    }
  }

  with (ColorRole) {
    foreach (p; [&darkPalette, &lightPalette, &lightContrastPalette]) {
      foreach (bg; [controlBg, controlHoverBg]) {
        check(*p, text, bg, 4.5);
      }
      check(*p, onAccent, accent, 4.0);
    }
  }
}

// Contrast (WCAG) of the pairs used by the built-in controls in all palettes;
// disabled text is exempt.
unittest {
  import std.format : format;

  static void check(
    const ref ThemePalette p, ColorRole fg, ColorRole bg, double least
  ) {
    const double contrast = contrastFromColors(
      p.colorFromRole(fg), p.colorFromRole(bg)
    );
    assert(contrast >= least,
      format("%s: %s on %s is %.2f", p.kind, fg, bg, contrast));
  }

  with (ColorRole) {
    foreach (p; [&darkPalette, &lightPalette, &lightContrastPalette]) {
      foreach (bg; [
        windowBg, surface, surfaceRaised, surfaceSunken, fieldBg, controlBg
      ]) {
        check(*p, text, bg, 4.5);
        check(*p, textMuted, bg, 3.0);
        check(*p, focusRing, bg, 3.0);
      }
      foreach (bg; [windowBg, surface, surfaceRaised, surfaceSunken]) {
        foreach (fg; [danger, warning, success]) {
          check(*p, fg, bg, 4.5);
        }
      }
      foreach (bg; [controlHoverBg, controlPressedBg, selectionBg]) {
        check(*p, text, bg, 4.5);
      }
      foreach (bg; [accent, toggleBg, dangerBg]) {
        check(*p, onAccent, bg, 4.5);
      }
      check(*p, focusRing, accent, 1.5);
      check(*p, thumb, surfaceSunken, 1.5);
      check(*p, controlBorder, fieldBg, 1.5);
    }
  }
}

// The high-contrast light theme keeps its promise with stricter limits.
unittest {
  import std.format : format;

  static void check(ColorRole fg, ColorRole bg, double least) {
    const double contrast = contrastFromColors(
      lightContrastPalette.colorFromRole(fg),
      lightContrastPalette.colorFromRole(bg)
    );
    assert(contrast >= least,
      format("%s on %s is %.2f", fg, bg, contrast));
  }

  with (ColorRole) {
    foreach (bg; [
      windowBg, surface, surfaceRaised, surfaceSunken, fieldBg, controlBg
    ]) {
      check(text, bg, 15.0);
      check(textMuted, bg, 9.0);
    }
    foreach (bg; [accent, toggleBg, dangerBg]) {
      check(onAccent, bg, 7.0);
    }
    check(textDisabled, controlDisabledBg, 4.0);
    check(controlBorder, fieldBg, 4.5);
    check(thumb, surfaceSunken, 3.0);
  }
}
