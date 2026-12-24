/**
 * style.d - The look of all built-in widgets: color triplets, shared
 * palettes, primitive defaults and the style structs of built-in components.
 */
module yguilib.style;

import yguilib.render.font : defaultFontPtSize;
import yguilib.render.render_types : black, ColorF, PointF;
import yguilib.widgets.input_comp : PressRepeat;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.layout_comp : Insets;

/// Triplet of background, border, and text colors for a styled control widget.
struct WidgetColors {
  ColorF bg;
  ColorF border;
  ColorF text;
}

/// Drop shadow of a widget background (see `Background.shadow`).
struct BoxShadow {
  /// Shadow offset from the widget rect, logic units.
  PointF offset;
  /// Blur amount, logic units (see `render.canvas_types.Shadow.blur`).
  float blur = 0;
  /// Shadow colour; alpha 0 disables the shadow.
  ColorF color = ColorF(0, 0, 0, 0);

  /// True when the shadow would produce visible output.
  bool isVisible() const nothrow @safe @nogc {
    return color.a > 0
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
  s.color.a = 0;
  assert(!s.isVisible());
}

/// Shared disabled state palette for composite control buttons.
enum defaultDisabledColors = WidgetColors(
  ColorF(0.11f, 0.12f, 0.15f, 1.0f),
  ColorF(0.19f, 0.21f, 0.25f, 1.0f),
  ColorF(0.39f, 0.42f, 0.48f, 1.0f)
);

/// Default window clear colour.
enum defaultClearColor = ColorF(0.15f, 0.15f, 0.18f, 1.0f);

/// Default corner radius of the `roundBg` / `roundBorder` builder methods.
enum defaultRoundRadius = 6.0f;

/// Default corner radius of a `Background` component.
enum defaultBackgroundRadius = 15.0f;

/// Default corner radius of a `Border` component.
enum defaultBorderRadius = 10.0f;

/// Default width of a `Border` component.
enum defaultBorderWidth = 2.0f;

/// Colour and width of a border created by `WidgetBuilder`.
enum defaultBuilderBorderColor = ColorF(1, 1, 1, 1);
enum defaultBuilderBorderWidth = 1.0f;

/// Default text colour of a `TextLabel` component.
enum defaultTextLabelColor = ColorF(1, 1, 1, 1);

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
  /// Ring colour: a saturated mid-blue that reads on dark and light
  /// backgrounds.
  ColorF color = ColorF(0.25f, 0.62f, 1.0f, 1.0f);
  /// Ring thickness in logic points (grows inwards from the ring rect).
  float lineWidth = 2.0f;
  /// Distance from the widget edge to the ring's outer edge (positive =
  /// inside the widget, so ancestor clipping does not cut it).
  float inset = 1.0f;
  /// Corner radius of the ring (0 draws a square outline).
  float cornerRadius = 3.0f;
}

/// Press animation and state colours of a `StateLook`, e.g. of a button.
struct ButtonStyle {
  /// Resting colours; the builder's bg/border/text settings override them.
  WidgetColors normal = WidgetColors(
    ColorF(0.20f, 0.22f, 0.28f, 1.0f),
    ColorF(0.35f, 0.38f, 0.48f, 1.0f),
    ColorF(0.95f, 0.95f, 0.95f, 1.0f)
  );
  /// Fully pressed colours (text colour is not animated).
  WidgetColors pressed = WidgetColors(
    ColorF(0.12f, 0.13f, 0.17f, 1.0f),
    ColorF(0.55f, 0.60f, 0.75f, 1.0f),
    ColorF(0.95f, 0.95f, 0.95f, 1.0f)
  );
  /// Fully hovered colours, shown only below a `HoverState` and while not
  /// checked (text colour is not animated).
  WidgetColors hovered = WidgetColors(
    ColorF(0.28f, 0.38f, 0.55f, 1.0f),
    ColorF(0.50f, 0.70f, 1.0f, 1.0f),
    ColorF(0.95f, 0.95f, 0.95f, 1.0f)
  );
  /// Resting colours while a toggle/checkable button is checked.
  WidgetColors checked = WidgetColors(
    ColorF(0.16f, 0.44f, 0.62f, 1.0f),
    ColorF(0.34f, 0.76f, 0.96f, 1.0f),
    ColorF(1.0f, 1.0f, 1.0f, 1.0f)
  );
  /// Muted colours shown while the button is disabled.
  WidgetColors disabled = defaultDisabledColors;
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
  ColorF boxBg = ColorF(0.14f, 0.16f, 0.21f, 1.0f);
  /// Box border colour when unchecked.
  ColorF boxBorder = ColorF(0.42f, 0.46f, 0.56f, 1.0f);
  /// Box fill colour while pressed.
  ColorF pressedBoxBg = ColorF(0.10f, 0.12f, 0.16f, 1.0f);
  /// Box fill colour when checked.
  ColorF checkedBoxBg = ColorF(0.16f, 0.44f, 0.62f, 1.0f);
  /// Box border colour when checked.
  ColorF checkedBoxBorder = ColorF(0.34f, 0.76f, 0.96f, 1.0f);
  /// Checkmark stroke colour when checked.
  ColorF checkColor = ColorF(1.0f, 1.0f, 1.0f, 1.0f);
  /// Caption text colour when enabled.
  ColorF textColor = ColorF(0.95f, 0.95f, 0.95f, 1.0f);

  /// Muted box fill colour when disabled.
  ColorF disabledBoxBg = defaultDisabledColors.bg;
  /// Muted box border colour when disabled.
  ColorF disabledBoxBorder = defaultDisabledColors.border;
  /// Muted checkmark colour when disabled.
  ColorF disabledCheckColor = defaultDisabledColors.text;
  /// Muted caption colour when disabled.
  ColorF disabledTextColor = defaultDisabledColors.text;
}

/// Visual styling and positioning options for a tooltip popup layer.
struct TooltipStyle {
  WidgetColors colors = WidgetColors(
    ColorF(0.10f, 0.12f, 0.16f, 0.94f),
    ColorF(0.36f, 0.42f, 0.54f, 0.96f),
    ColorF(0.95f, 0.96f, 0.98f, 1.0f)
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
    PointF(2.0f, 3.0f), 6.0f, ColorF(0, 0, 0, 0.4f)
  );
}

/// Visual styling and placement options of a popup menu.
struct PopupMenuStyle {
  ColorF bg = ColorF(0.12f, 0.14f, 0.18f, 0.98f);
  ColorF border = ColorF(0.32f, 0.37f, 0.47f, 1.0f);
  ColorF text = ColorF(0.92f, 0.94f, 0.98f, 1.0f);
  ColorF disabledText = ColorF(0.45f, 0.48f, 0.55f, 1.0f);
  ColorF shortcutText = ColorF(0.62f, 0.67f, 0.76f, 1.0f);
  ColorF highlightBg = ColorF(0.20f, 0.45f, 0.85f, 1.0f);
  ColorF highlightText = ColorF(1.0f, 1.0f, 1.0f, 1.0f);
  ColorF separator = ColorF(0.28f, 0.32f, 0.40f, 1.0f);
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
    PointF(3.0f, 4.0f), 8.0f, ColorF(0, 0, 0, 0.45f)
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
  ColorF bg = ColorF(0.10f, 0.11f, 0.14f, 1.0f);
  ColorF border = ColorF(0.35f, 0.38f, 0.48f, 1.0f);
  ColorF text = ColorF(0.95f, 0.95f, 0.95f, 1.0f);
  ColorF selectionBg = ColorF(0.22f, 0.40f, 0.70f, 1.0f);
  ColorF caret = ColorF(0.95f, 0.95f, 0.95f, 1.0f);
  ColorF preeditUnderline = ColorF(0.95f, 0.80f, 0.30f, 1.0f);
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

  ColorF trackBg = ColorF(0.10f, 0.12f, 0.15f, 1.0f);
  ColorF trackBorder = ColorF(0.20f, 0.23f, 0.29f, 1.0f);

  WidgetColors arrow = WidgetColors(
    ColorF(0.16f, 0.19f, 0.25f, 1.0f),
    ColorF(0.28f, 0.33f, 0.42f, 1.0f),
    ColorF(0.88f, 0.92f, 0.98f, 1.0f)
  );
  WidgetColors thumb = WidgetColors(
    ColorF(0.32f, 0.46f, 0.68f, 1.0f),
    ColorF(0.45f, 0.62f, 0.88f, 1.0f),
    ColorF(1.0f, 1.0f, 1.0f, 1.0f)
  );
  WidgetColors thumbDrag = WidgetColors(
    ColorF(0.42f, 0.62f, 0.92f, 1.0f),
    ColorF(0.62f, 0.80f, 1.0f, 1.0f),
    ColorF(1.0f, 1.0f, 1.0f, 1.0f)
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
enum tabActiveBg = ColorF(0.20f, 0.45f, 0.85f, 1.0f);
enum tabActiveBorder = ColorF(0.40f, 0.70f, 1.0f, 1.0f);
enum tabActiveText = ColorF(1.0f, 1.0f, 1.0f, 1.0f);

enum tabInactiveBg = ColorF(0.16f, 0.18f, 0.23f, 1.0f);
enum tabInactiveBorder = ColorF(0.30f, 0.35f, 0.45f, 1.0f);
enum tabInactiveText = ColorF(0.80f, 0.85f, 0.95f, 1.0f);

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
}

/// Visual styling and layout configuration for a `TabbedPanel`.
struct TabbedPanelStyle {
  TabControlStyle tabs;
  float tabGap = 4.0f;
  float panelGap = 0.0f;
  ColorF contentBg = ColorF(0.08f, 0.10f, 0.14f, 1.0f);
  ColorF contentBorder = ColorF(0.30f, 0.35f, 0.45f, 1.0f);
  float contentRadius = 6.0f;
  float contentBorderWidth = 1.0f;
  Insets contentPadding = Insets.all(12.0f);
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
  ColorF viewportBg = ColorF(0.08f, 0.10f, 0.13f, 1.0f);
  ColorF viewportBorder = ColorF(0.24f, 0.30f, 0.40f, 1.0f);
  ColorF cornerBg = ColorF(0.10f, 0.12f, 0.15f, 1.0f);
  ColorF cornerBorder = ColorF(0.20f, 0.23f, 0.29f, 1.0f);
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
  float scrollbarThickness = 18.0f;
  float scrollbarGap = 6.0f;
  float lineStep = defaultScrollableTextBoxLineStep;
  float wheelStep = defaultScrollableTextBoxWheelStep;
  float cornerRadius = 6.0f;
  float borderWidth = 1.0f;
  float fontSize = 13.0f;
  Insets viewportPadding = Insets.all(10.0f);
  ColorF viewportBg = ColorF(0.07f, 0.09f, 0.12f, 1.0f);
  ColorF viewportBorder = ColorF(0.22f, 0.26f, 0.34f, 1.0f);
  ColorF textColor = ColorF(0.88f, 0.91f, 0.96f, 1.0f);
  TextLabel.Alignment textAlign = TextLabel.Alignment.left;
  ScrollbarStyle scrollbarStyle;
}

/// Visual styling and sizing of the built-in dialog parts.
struct DialogStyle {
  /// Backdrop colour of the dialog layer: a semitransparent dim.
  ColorF backdrop = ColorF(0.02f, 0.03f, 0.05f, 0.72f);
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
  /// Corner radius of a dialog card background.
  float cardRadius = 8.0f;
  /// Default dialog card background colour.
  ColorF cardBg = ColorF(0.11f, 0.13f, 0.17f, 0.98f);
  /// Default dialog card border colour.
  ColorF cardBorder = ColorF(0.32f, 0.38f, 0.48f, 1.0f);
  /// Border width of a dialog card.
  float cardBorderWidth = 1.0f;
  /// Default dialog card drop shadow (right-bottom).
  BoxShadow cardShadow = BoxShadow(
    PointF(4.0f, 6.0f), 16.0f, ColorF(0, 0, 0, 0.5f)
  );
  /// Height of a dialog header row.
  float headerHeight = 30.0f;
  /// Gap between the title and the Close button of a dialog header.
  float headerGap = 12.0f;
  /// Initial height of the dialog header title label.
  float titleHeight = 24.0f;
  /// Default dialog header title colour.
  ColorF titleColor = ColorF(0.95f, 0.97f, 1.0f, 1.0f);
  /// Dialog header title font size in points.
  float titleFontSize = 16.0f;
  /// Width of the header Close button.
  float closeButtonWidth = 76.0f;
  /// Height of the header Close button.
  float closeButtonHeight = 28.0f;
  /// Corner radius of the header Close button.
  float closeButtonRadius = 4.0f;
  /// Caption padding of the header Close button.
  Insets closeButtonPadding = Insets.vh(4.0f, 10.0f);
  /// Caption font size of the header Close button in points.
  float closeButtonFontSize = 12.5f;
}

/// Default popup menu backdrop colour: fully transparent (no background).
enum ColorF defaultPopupMenuBackdropColor = ColorF(0.0f, 0.0f, 0.0f, 0.0f);

/// Default content layer background colour: transparent (no background).
enum ColorF defaultContentBgColor = ColorF(0.0f, 0.0f, 0.0f, 0.0f);
