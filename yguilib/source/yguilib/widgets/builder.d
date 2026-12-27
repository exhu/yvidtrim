module yguilib.widgets.builder;

import yguilib.events.event_id : EventId, EventIdMap;
import yguilib.model : VersionedModel;
import yguilib.model_registry : ModelId;
import yguilib.model_store : ModelHandle;
import yguilib.render.renderer : Renderer;
import yguilib.render.render_types : ColorF, PointF, RectF, ReliefFill;
import yguilib.style : BoxShadow, defaultBuilderBorderColor,
  defaultBuilderBorderWidth, defaultRoundRadius, defaultTextLabelColor;
import yguilib.theme : isThemeColorArg;
import yguilib.widgets.internal.view_args : checkViewArguments;
import yguilib.widgets.widget : ViewArguments, ViewComponent, Widget,
  WidgetComponent, WidgetComponents, WidgetUpdateScope;
import yguilib.widgets.data_comp : WidgetArrayComponent,
  WidgetArrayProvider;
import yguilib.widgets.drawing_comp : Background, Border, CustomDraw,
  DebugDrawComponent, TextLabel;
import yguilib.widgets.input_comp : CursorCapture, DefaultButton, Focus,
  KeyboardEvent, MouseEvent, ViewportCapture;
import yguilib.widgets.layout_comp : AlignItems, Anchor, AttachedTo, AttachId,
  Dimension, FlexContainer, FlexDirection, FlexWrap, Insets, JustifyContent,
  Size, SizingMode;
import yguilib.widgets.scroll_comp : ScrollableArea;
import yguilib.widgets.switcher_comp : SwitcherComponent, SwitcherModel;
import yguilib.widgets.virtlist_comp : VirtListComponent, VirtListProvider;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.video_comp : VideoFit, VideoStream,
  VideoSurface;
import yguilib.widgets.widget_view : WidgetView;

/// Fluent builder for constructing and configuring widgets with orthogonal
/// per-field modifiers and explicit `.build()` finalization.
final class WidgetBuilder {
  /// Creates a new WidgetBuilder backed by `ui.makeWidget()`.
  static WidgetBuilder make(UiSystem ui) {
    return new WidgetBuilder(ui);
  }

  invariant {
    assert(fUi !is null);
    assert(fWidget !is null);
  }

  /// Attaches the widget to `parentWidget`. `parentWidget` is allowed to be
  /// null (leaves widget detached).
  WidgetBuilder parent(Widget parentWidget) {
    if (parentWidget !is null) {
      parentWidget.addChild(fWidget);
    }
    return this;
  }

  /// Sets the widget name.
  WidgetBuilder name(string widgetName) {
    fWidget.name = widgetName;
    return this;
  }

  /// Sets widget visibility.
  WidgetBuilder visible(bool v) {
    fWidget.visible = v;
    return this;
  }

  /// Sets the enabled state (`Widget.inputEnabled`, default true). A disabled
  /// widget and its subtree show disabled visuals and emit no mouse view
  /// events, drag or cursor capture; with `handleInput` they still block the
  /// pointer.
  WidgetBuilder inputEnabled(bool enabled) {
    fWidget.inputEnabled = enabled;
    return this;
  }

  /// Sets whether this widget is hittable (`Widget.handleInput`): it takes
  /// part in pointer hit-tests and blocks click/hover-through to widgets
  /// behind it. Set implicitly by every `onMouse*` and `cursorCapture`.
  WidgetBuilder handleInput(bool handle) {
    fWidget.handleInput = handle;
    return this;
  }

  /// Enables or disables clipping of this widget's own drawn content.
  WidgetBuilder clipContents(bool clip) {
    fWidget.clipContents = clip;
    return this;
  }

  /// Enables or disables clipping of child widgets to content bounds.
  WidgetBuilder clipChildren(bool clip) {
    fWidget.clipChildren = clip;
    return this;
  }

  /// Sets the widget's local x/y position.
  WidgetBuilder pos(float x, float y) {
    fWidget.rect.x = x;
    fWidget.rect.y = y;
    return this;
  }

  /// Sets the widget's geometry width and height without adding a Size
  /// component.
  WidgetBuilder size(float w, float h) {
    fWidget.rect.width = w;
    fWidget.rect.height = h;
    return this;
  }

  /// Sets the widget's full local bounds rectangle.
  WidgetBuilder bounds(float x, float y, float w, float h) {
    fWidget.rect = RectF(x, y, w, h);
    return this;
  }

  /// Sets the widget's initial rectangle from a RectF.
  WidgetBuilder rect(RectF r) {
    fWidget.rect = r;
    return this;
  }

  /// Configures both width and height in fixed sizing mode and updates rect.
  WidgetBuilder fixedSize(float w, float h) {
    Size sz = ensureSize();
    sz.width = Dimension(w, SizingMode.fixed);
    sz.height = Dimension(h, SizingMode.fixed);
    fWidget.rect.width = w;
    fWidget.rect.height = h;
    return this;
  }

  /// Configures width in fixed sizing mode and updates rect.width.
  WidgetBuilder fixedWidth(float w) {
    ensureSize().width = Dimension(w, SizingMode.fixed);
    fWidget.rect.width = w;
    return this;
  }

  /// Configures height in fixed sizing mode and updates rect.height.
  WidgetBuilder fixedHeight(float h) {
    ensureSize().height = Dimension(h, SizingMode.fixed);
    fWidget.rect.height = h;
    return this;
  }

  /// Configures both width and height in auto sizing mode.
  WidgetBuilder autoSize() {
    Size sz = ensureSize();
    sz.width = Dimension(0, SizingMode.auto_);
    sz.height = Dimension(0, SizingMode.auto_);
    return this;
  }

  /// Configures width in auto sizing mode.
  WidgetBuilder autoWidth() {
    ensureSize().width = Dimension(0, SizingMode.auto_);
    return this;
  }

  /// Configures height in auto sizing mode.
  WidgetBuilder autoHeight() {
    ensureSize().height = Dimension(0, SizingMode.auto_);
    return this;
  }

  /// Configures width in fraction sizing mode with flex-grow weight `wFr`.
  WidgetBuilder fractionWidth(float wFr) {
    ensureSize().width = Dimension(wFr, SizingMode.fraction);
    return this;
  }

  /// Configures height in fraction sizing mode with flex-grow weight `hFr`.
  WidgetBuilder fractionHeight(float hFr) {
    ensureSize().height = Dimension(hFr, SizingMode.fraction);
    return this;
  }

  /// Sets the minimum width constraint.
  WidgetBuilder minWidth(float minW) {
    ensureSize().minWidth = minW;
    return this;
  }

  /// Sets the minimum height constraint.
  WidgetBuilder minHeight(float minH) {
    ensureSize().minHeight = minH;
    return this;
  }

  /// Sets the maximum width constraint.
  WidgetBuilder maxWidth(float maxW) {
    ensureSize().maxWidth = maxW;
    return this;
  }

  /// Sets the maximum height constraint.
  WidgetBuilder maxHeight(float maxH) {
    ensureSize().maxHeight = maxH;
    return this;
  }

  /// Sets padding from an Insets struct.
  WidgetBuilder padding(Insets insets) {
    ensureSize().padding = insets;
    return this;
  }

  /// Sets uniform padding on all four sides.
  WidgetBuilder paddingAll(float all) {
    ensureSize().padding = Insets.all(all);
    return this;
  }

  /// Sets vertical and horizontal padding.
  WidgetBuilder paddingVh(float vertical, float horizontal) {
    ensureSize().padding = Insets.vh(vertical, horizontal);
    return this;
  }

  /// Sets left and right padding.
  WidgetBuilder paddingHorizontal(float h) {
    Size sz = ensureSize();
    sz.padding.left = h;
    sz.padding.right = h;
    return this;
  }

  /// Sets top and bottom padding.
  WidgetBuilder paddingVertical(float v) {
    Size sz = ensureSize();
    sz.padding.top = v;
    sz.padding.bottom = v;
    return this;
  }

  /// Sets top padding.
  WidgetBuilder paddingTop(float v) {
    ensureSize().padding.top = v;
    return this;
  }

  /// Sets right padding.
  WidgetBuilder paddingRight(float v) {
    ensureSize().padding.right = v;
    return this;
  }

  /// Sets bottom padding.
  WidgetBuilder paddingBottom(float v) {
    ensureSize().padding.bottom = v;
    return this;
  }

  /// Sets left padding.
  WidgetBuilder paddingLeft(float v) {
    ensureSize().padding.left = v;
    return this;
  }

  /// Sets margin from an Insets struct.
  WidgetBuilder margin(Insets insets) {
    ensureSize().margin = insets;
    return this;
  }

  /// Sets uniform margin on all four sides.
  WidgetBuilder marginAll(float all) {
    ensureSize().margin = Insets.all(all);
    return this;
  }

  /// Sets vertical and horizontal margin.
  WidgetBuilder marginVh(float vertical, float horizontal) {
    ensureSize().margin = Insets.vh(vertical, horizontal);
    return this;
  }

  /// Sets left and right margin.
  WidgetBuilder marginHorizontal(float h) {
    Size sz = ensureSize();
    sz.margin.left = h;
    sz.margin.right = h;
    return this;
  }

  /// Sets top and bottom margin.
  WidgetBuilder marginVertical(float v) {
    Size sz = ensureSize();
    sz.margin.top = v;
    sz.margin.bottom = v;
    return this;
  }

  /// Sets top margin.
  WidgetBuilder marginTop(float v) {
    ensureSize().margin.top = v;
    return this;
  }

  /// Sets right margin.
  WidgetBuilder marginRight(float v) {
    ensureSize().margin.right = v;
    return this;
  }

  /// Sets bottom margin.
  WidgetBuilder marginBottom(float v) {
    ensureSize().margin.bottom = v;
    return this;
  }

  /// Sets left margin.
  WidgetBuilder marginLeft(float v) {
    ensureSize().margin.left = v;
    return this;
  }

  /// Configures a horizontal row FlexContainer.
  WidgetBuilder flexRow() {
    ensureFlex().direction = FlexDirection.row;
    return this;
  }

  /// Configures a vertical column FlexContainer.
  WidgetBuilder flexColumn() {
    ensureFlex().direction = FlexDirection.column;
    return this;
  }

  /// Sets FlexContainer main-axis direction.
  WidgetBuilder flexDirection(FlexDirection dir) {
    ensureFlex().direction = dir;
    return this;
  }

  /// Sets spacing gap between flex children.
  WidgetBuilder gap(float g) {
    ensureFlex().gap = g;
    return this;
  }

  /// Sets FlexContainer main-axis justification.
  WidgetBuilder justify(JustifyContent j) {
    ensureFlex().justify = j;
    return this;
  }

  /// Sets FlexContainer cross-axis item alignment.
  WidgetBuilder alignItems(AlignItems a) {
    ensureFlex().alignItems = a;
    return this;
  }

  /// Sets FlexContainer wrapping behavior.
  WidgetBuilder flexWrap(FlexWrap w) {
    ensureFlex().wrap = w;
    return this;
  }

  /// Sets explicit spacing between wrapped flex lines along the cross axis.
  WidgetBuilder crossGap(float g) {
    ensureFlex().withCrossGap(g);
    return this;
  }

  /// Attaches a pre-configured FlexContainer component.
  WidgetBuilder flexComponent(FlexContainer fc) {
    assert(fc !is null, "FlexContainer must not be null");
    fWidget.components.flexContainer = fc;
    return this;
  }

  /// Sets the left anchor offset.
  WidgetBuilder anchorLeft(float left) {
    import std.typecons : nullable;
    ensureAnchor().left = nullable(left);
    return this;
  }

  /// Sets the top anchor offset.
  WidgetBuilder anchorTop(float top) {
    import std.typecons : nullable;
    ensureAnchor().top = nullable(top);
    return this;
  }

  /// Sets the right anchor offset.
  WidgetBuilder anchorRight(float right) {
    import std.typecons : nullable;
    ensureAnchor().right = nullable(right);
    return this;
  }

  /// Sets the bottom anchor offset.
  WidgetBuilder anchorBottom(float bottom) {
    import std.typecons : nullable;
    ensureAnchor().bottom = nullable(bottom);
    return this;
  }

  /// Names the widget as a target of `attachedTo` (see `AttachId`).
  WidgetBuilder attachId(string attachName) {
    fWidget.components.attachId = new AttachId(attachName);
    return this;
  }

  /// Puts `pivot` of this widget on `targetPoint` of the widget with the
  /// `attachId` `target`; both points are 0..1. To keep the widget in its
  /// parent, pass an `AttachedTo` to `component` instead.
  WidgetBuilder attachedTo(string target, PointF pivot, PointF targetPoint) {
    fWidget.components.attachedTo = new AttachedTo(target)
      .withPivot(pivot)
      .withTargetPoint(targetPoint);
    return this;
  }

  /// Sets the background color (creating a rect Background if absent).
  WidgetBuilder bg(C)(C color) if (isThemeColorArg!C) {
    ensureBg(Background.Style.rect, 0.0f).color = color;
    return this;
  }

  /// Sets a rounded background color (creating a round Background if absent).
  WidgetBuilder roundBg(C)(C color) if (isThemeColorArg!C) {
    Background b = ensureBg(Background.Style.round, defaultRoundRadius);
    b.color = color;
    b.style = Background.Style.round;
    return this;
  }

  /// Sets the background style.
  WidgetBuilder bgStyle(Background.Style style) {
    ensureBg(Background.Style.rect, 0.0f).style = style;
    return this;
  }

  /// Sets the background corner radius.
  /// Only takes effect when `bgStyle` is `Background.Style.round`.
  WidgetBuilder bgRadius(float cornerRadius) {
    ensureBg(Background.Style.rect, 0.0f).cornerRadius = cornerRadius;
    return this;
  }

  /// Sets the background drop shadow (creating a rect Background if
  /// absent); a colour with alpha 0 disables it.
  WidgetBuilder boxShadow(C)(PointF offset, float blur, C color)
  if (isThemeColorArg!C) {
    ensureBg(Background.Style.rect, 0.0f).shadow = BoxShadow(
      offset, blur, color
    );
    return this;
  }

  /// Sets how raised (1) or sunken (-1) the background looks with
  /// `ControlLook.relief`, and its gradient (creating a rect Background if
  /// absent).
  WidgetBuilder relief(float value, ReliefFill fill) {
    assert(value >= -1.0f && value <= 1.0f, "relief must be in [-1, 1]");
    Background b = ensureBg(Background.Style.rect, 0.0f);
    b.relief = value;
    b.reliefFill = fill;
    return this;
  }

  /// Attaches a pre-configured Background component.
  WidgetBuilder bgComponent(Background b) {
    assert(b !is null, "Background must not be null");
    fWidget.components.background = b;
    return this;
  }

  /// Sets the border color (creating a rect Border if absent).
  WidgetBuilder border(C)(C color) if (isThemeColorArg!C) {
    ensureBorder(Border.Style.rect, 0.0f).color = color;
    return this;
  }

  /// Sets a rounded border color (creating a round Border if absent).
  WidgetBuilder roundBorder(C)(C color) if (isThemeColorArg!C) {
    Border b = ensureBorder(Border.Style.round, defaultRoundRadius);
    b.color = color;
    b.style = Border.Style.round;
    return this;
  }

  /// Sets the border stroke width in logical points.
  WidgetBuilder borderWidth(float width) {
    ensureBorder(Border.Style.rect, 0.0f).width = width;
    return this;
  }

  /// Sets the border style.
  WidgetBuilder borderStyle(Border.Style style) {
    ensureBorder(Border.Style.rect, 0.0f).style = style;
    return this;
  }

  /// Sets the border corner radius.
  /// Only takes effect when `borderStyle` is `Border.Style.round` or
  /// `Border.Style.roundDashed`.
  WidgetBuilder borderRadius(float cornerRadius) {
    ensureBorder(Border.Style.rect, 0.0f).cornerRadius = cornerRadius;
    return this;
  }

  /// Sets the dash length for dashed borders.
  WidgetBuilder borderDashLen(float dashLen) {
    ensureBorder(Border.Style.rect, 0.0f).dashLen = dashLen;
    return this;
  }

  /// Sets the gap length between dashes for dashed borders.
  WidgetBuilder borderDashGap(float gap) {
    ensureBorder(Border.Style.rect, 0.0f).gap = gap;
    return this;
  }

  /// Attaches a pre-configured Border component.
  WidgetBuilder borderComponent(Border b) {
    assert(b !is null, "Border must not be null");
    fWidget.components.border = b;
    return this;
  }

  /// Enables or disables debug drawing for this widget.
  WidgetBuilder debugDraw(bool enabled, bool recursive) {
    auto comp = ensureDebugDraw();
    comp.enabled = enabled;
    comp.recursive = recursive;
    return this;
  }

  /// Enables recursive debug drawing for this widget and its descendants.
  WidgetBuilder debugDrawRecursive(bool enabled) {
    return debugDraw(enabled, true);
  }

  /// Sets the foreground and background colors for debug drawing.
  WidgetBuilder debugDrawColors(ColorF fgColor, ColorF bgColor) {
    auto comp = ensureDebugDraw();
    comp.fgColor = fgColor;
    comp.bgColor = bgColor;
    comp.hiddenFgColor = ColorF(fgColor.r, fgColor.g, fgColor.b, 0.4);
    comp.hiddenBgColor = ColorF(bgColor.r, bgColor.g, bgColor.b, 0.4);
    return this;
  }

  /// Attaches a pre-configured DebugDrawComponent.
  WidgetBuilder debugDrawComponent(DebugDrawComponent comp) {
    assert(comp !is null, "DebugDrawComponent must not be null");
    fWidget.components.debugDraw = comp;
    return this;
  }

  /// Sets the TextLabel caption (`caption` is allowed to be null).
  WidgetBuilder text(string caption) {
    ensureText().caption = caption;
    return this;
  }

  /// Sets the TextLabel text color.
  WidgetBuilder textColor(C)(C color) if (isThemeColorArg!C) {
    ensureText().color = color;
    return this;
  }

  /// Sets the TextLabel font size in points.
  WidgetBuilder fontSize(float pt) {
    ensureText().fontSize = pt;
    return this;
  }

  /// Sets the TextLabel font name (`fontName` is allowed to be null/empty).
  WidgetBuilder font(string fontName) {
    ensureText().font = fontName;
    return this;
  }

  /// Sets the TextLabel horizontal alignment.
  WidgetBuilder textAlign(TextLabel.Alignment align_) {
    ensureText().alignment = align_;
    return this;
  }

  /// Enables or disables multiline wrapping on TextLabel.
  WidgetBuilder multiline(bool multi) {
    ensureText().multiline = multi;
    return this;
  }

  /// Enables or disables overflow ellipsis truncation on TextLabel.
  WidgetBuilder ellipsis(bool enabled) {
    ensureText().overflowEllipsis = enabled;
    return this;
  }

  /// Attaches a pre-configured TextLabel component.
  WidgetBuilder textComponent(TextLabel tl) {
    assert(tl !is null, "TextLabel must not be null");
    fWidget.components.textLabel = tl;
    return this;
  }

  /// Attaches a CustomDraw delegate (`drawFunc` is allowed to be null).
  WidgetBuilder onDraw(void delegate(Renderer, in Widget) drawFunc) {
    if (fWidget.components.customDraw is null) {
      fWidget.components.customDraw = new CustomDraw();
    }
    fWidget.components.customDraw.drawFunc = drawFunc;
    return this;
  }

  /// Sets the mouse-down view event id and makes the widget hittable.
  WidgetBuilder onMouseDown(EventId id) {
    ensureMouseEvent().mouseDown = checkedId(id);
    return this;
  }

  /// Sets the mouse-up view event id and makes the widget hittable.
  WidgetBuilder onMouseUp(EventId id) {
    ensureMouseEvent().mouseUp = checkedId(id);
    return this;
  }

  /// Sets the click view event id (`MouseEvent.click`) and makes the widget
  /// hittable.
  WidgetBuilder onClick(EventId id) {
    ensureMouseEvent().click = checkedId(id);
    return this;
  }

  /// Sets the Enter/Space view event id (`KeyboardEvent.activate`). The widget
  /// also needs `focus`.
  WidgetBuilder onActivate(EventId id) {
    if (fWidget.components.keyboardEvent is null) {
      fWidget.components.keyboardEvent = new KeyboardEvent();
    }
    fWidget.components.keyboardEvent.activate = checkedId(id);
    return this;
  }

  /// Sets the mouse-enter view event id.
  WidgetBuilder onMouseEnter(EventId id) {
    ensureMouseEvent().mouseEnter = checkedId(id);
    return this;
  }

  /// Sets the mouse-leave view event id.
  WidgetBuilder onMouseLeave(EventId id) {
    ensureMouseEvent().mouseLeave = checkedId(id);
    return this;
  }

  /// Sets the mouse-move view event id.
  WidgetBuilder onMouseMove(EventId id) {
    ensureMouseEvent().mouseMove = checkedId(id);
    return this;
  }

  /// Sets the mouse-drag view event id, makes the widget hittable, and
  /// sets cursor capture.
  WidgetBuilder onMouseDrag(EventId id, CursorCapture capture) {
    auto me = ensureMouseEvent();
    me.mouseDrag = checkedId(id);
    me.cursorCapture = capture;
    return this;
  }

  /// Sets the mouse-wheel view event id and makes the widget hittable.
  WidgetBuilder onMouseWheel(EventId id) {
    ensureMouseEvent().mouseWheel = checkedId(id);
    return this;
  }

  /// Sets the pinch view event id and makes the widget hittable.
  WidgetBuilder onPinch(EventId id) {
    ensureMouseEvent().pinch = checkedId(id);
    return this;
  }

  /// Sets the cursor capture mode on mouse press for this widget.
  WidgetBuilder cursorCapture(CursorCapture capture) {
    ensureMouseEvent().cursorCapture = capture;
    return this;
  }

  /// Configures persistent viewport capture (`contextName` may be empty to
  /// use `capturedInputContext`). Sets `handleInput = true` when
  /// `captureOnClick` is true.
  WidgetBuilder viewportCapture(string contextName, bool captureOnClick) {
    auto vc = ensureViewportCapture();
    vc.contextName = contextName;
    vc.captureOnClick = captureOnClick;
    if (captureOnClick) {
      fWidget.handleInput = true;
    }
    return this;
  }

  /// Sets the view event ids sent when persistent viewport capture starts
  /// (`entered`) and ends (`left`). Either id may be null.
  WidgetBuilder onViewportCapture(EventId entered, EventId left) {
    auto vc = ensureViewportCapture();
    vc.captureEntered = checkedId(entered);
    vc.captureLeft = checkedId(left);
    return this;
  }

  /// Attaches a ViewComponent marking this widget as a view boundary.
  WidgetBuilder getView() {
    ensureView();
    return this;
  }

  /// Sets event rename mappings on the widget's ViewComponent: each `from`
  /// id is renamed to its `to` id, a null `to` suppresses the event. All ids
  /// must be registered.
  WidgetBuilder viewEvents(ref const EventIdMap map) {
    auto vc = ensureView();
    vc.renameIds.clear();
    foreach (ref const p; map.entries()) {
      checkedId(p.from);
      if (!p.to.isNull) {
        checkedId(p.to);
      }
    }
    vc.renameIds.append(map);
    return this;
  }

  /// Sets the WidgetView name on the widget's ViewComponent
  /// (`widgetViewName` is allowed to be null/empty).
  WidgetBuilder viewName(string widgetViewName) {
    ensureView().widgetViewName = widgetViewName;
    return this;
  }

  /// Declares that this view sends `declared` (registered, not null).
  WidgetBuilder declareEvent(EventId declared) {
    assert(!declared.isNull, "declared event must not be null");
    ensureView().declaredEvents ~= checkedId(declared);
    return this;
  }

  /// Declares that this view needs a model of type `type` (registered in
  /// `UiSystem.getModels()`) as the argument `param`.
  WidgetBuilder declareModel(string param, ModelId type) {
    assert(param.length > 0, "param must not be empty");
    ensureView().declaredModels[param] = type;
    return this;
  }

  /// Passes the user event sent instead of the event `declared` of this view;
  /// a null `user` suppresses it. Checked in `build()`.
  WidgetBuilder argEvent(EventId declared, EventId user) {
    ensureViewArgs().events.set(declared, checkedId(user));
    return this;
  }

  /// Passes `model` as the argument `param` of this view. Checked in
  /// `build()`.
  WidgetBuilder argModel(string param, VersionedModel model) {
    assert(model !is null, "model must not be null");
    ensureViewArgs().models[param] = model;
    return this;
  }

  /// Attaches a ScrollableArea component and enables child clipping.
  WidgetBuilder scrollableArea() {
    fWidget.clipChildren = true;
    ensureScrollableArea();
    return this;
  }

  /// Sets the ScrollableArea initial offset and enables child clipping.
  WidgetBuilder scrollOffset(float x, float y) {
    fWidget.clipChildren = true;
    ensureScrollableArea().offset = PointF(x, y);
    return this;
  }

  /// Sets whether ScrollSystem clamps the scroll offset and enables child
  /// clipping.
  WidgetBuilder scrollClamp(bool clamp) {
    fWidget.clipChildren = true;
    ensureScrollableArea().clampOffset = clamp;
    return this;
  }

  /// Sets the ScrollableArea scroll-changed event id (`id` is allowed to be
  /// null) and enables child clipping.
  WidgetBuilder onScrollChanged(EventId id) {
    fWidget.clipChildren = true;
    ensureScrollableArea().scrollChangedEvent = checkedId(id);
    return this;
  }

  /// Attaches a pre-configured ScrollableArea component and enables child
  /// clipping.
  WidgetBuilder scrollableAreaComponent(ScrollableArea sa) {
    assert(sa !is null, "ScrollableArea must not be null");
    fWidget.clipChildren = true;
    fWidget.components.scrollableArea = sa;
    return this;
  }

  /// Sets the WidgetArrayComponent provider (`provider` is allowed to be
  /// null).
  WidgetBuilder widgetArray(WidgetArrayProvider provider) {
    ensureWidgetArray().provider = provider;
    return this;
  }

  /// Sets the item count on WidgetArrayComponent.
  WidgetBuilder widgetArrayCount(size_t itemsCount) {
    ensureWidgetArray().itemsCount = itemsCount;
    return this;
  }

  /// Attaches a pre-configured WidgetArrayComponent.
  WidgetBuilder widgetArrayComponent(WidgetArrayComponent wa) {
    assert(wa !is null, "WidgetArrayComponent must not be null");
    fWidget.components.widgetArray = wa;
    return this;
  }

  /// Attaches a VirtListComponent with `provider` (`provider` is allowed to
  /// be null) and enables child clipping.
  WidgetBuilder virtList(VirtListProvider provider) {
    fWidget.clipChildren = true;
    ensureVirtList().provider = provider;
    return this;
  }

  /// Sets the item count on VirtListComponent.
  WidgetBuilder virtListCount(size_t count) {
    ensureVirtList().itemsCount = count;
    return this;
  }

  /// Sets the main-axis layout direction on VirtListComponent.
  WidgetBuilder virtListDirection(FlexDirection dir) {
    ensureVirtList().direction = dir;
    return this;
  }

  /// Sets the item spacing gap on VirtListComponent.
  WidgetBuilder virtListGap(float gap) {
    ensureVirtList().gap = gap;
    return this;
  }

  /// Enables or disables cross-axis stretching on VirtListComponent items.
  WidgetBuilder virtListStretchCross(bool stretch) {
    ensureVirtList().stretchCrossAxis = stretch;
    return this;
  }

  /// Sets the VirtListComponent metrics-changed event id (`id` is allowed to
  /// be null).
  WidgetBuilder onVirtListMetricsChanged(EventId id) {
    ensureVirtList().metricsChangedEvent = checkedId(id);
    return this;
  }

  /// Attaches a VideoSurface view of `stream` (non-null); several
  /// widgets may show the same stream.
  WidgetBuilder videoSurface(VideoStream stream) {
    fWidget.components.videoSurface = new VideoSurface(stream);
    return this;
  }

  /// Sets the VideoSurface tint multiplied into the video; call
  /// `videoSurface` first.
  WidgetBuilder videoTint(C)(C tint) if (isThemeColorArg!C) {
    assert(fWidget.components.videoSurface !is null,
      "call videoSurface first");
    fWidget.components.videoSurface.tint = tint;
    return this;
  }

  /// Sets the VideoSurface fit mode; call `videoSurface` first.
  WidgetBuilder videoFit(VideoFit fit) {
    assert(fWidget.components.videoSurface !is null,
      "call videoSurface first");
    fWidget.components.videoSurface.fit = fit;
    return this;
  }

  /// Sets the VideoSurface presented-frame event id (`id` is allowed to be
  /// null); call `videoSurface` first.
  WidgetBuilder videoPresentedEvent(EventId id) {
    assert(fWidget.components.videoSurface !is null,
      "call videoSurface first");
    fWidget.components.videoSurface.presentedEvent = checkedId(id);
    return this;
  }

  /// Attaches a Focus component with initial focused state.
  WidgetBuilder focus(bool focused) {
    ensureFocus().focused = focused;
    return this;
  }

  /// Sets whether the Focus component skips this widget in tab traversal.
  WidgetBuilder focusSkip(bool skip) {
    ensureFocus().skip = skip;
    return this;
  }

  /// Marks this widget as a focus-cycling root.
  WidgetBuilder focusRoot(bool root) {
    ensureFocus().focusRoot = root;
    return this;
  }

  /// Sets the name used by `FocusControl.focusGroupWithName` to find the
  /// focus group started by this widget.
  WidgetBuilder focusGroupName(string name) {
    ensureFocus().focusGroupName = name;
    return this;
  }

  /// Marks this widget as a modal focus scope while it is visible and
  /// input-enabled.
  WidgetBuilder focusModalRoot(bool modal) {
    ensureFocus().modalRoot = modal;
    return this;
  }

  /// Sets the view event id sent when this widget gains focus.
  WidgetBuilder onFocusIn(EventId id) {
    ensureFocus().focusIn = checkedId(id);
    return this;
  }

  /// Sets the view event id sent when this widget loses focus.
  WidgetBuilder onFocusOut(EventId id) {
    ensureFocus().focusOut = checkedId(id);
    return this;
  }

  /// Marks this widget as the default button activated by Enter.
  WidgetBuilder defaultButton(bool isDefault) {
    if (isDefault) {
      if (fWidget.components.defaultButton is null) {
        fWidget.components.defaultButton = new DefaultButton();
      }
    } else {
      fWidget.components.defaultButton = null;
    }
    return this;
  }

  /// Attaches a `SwitcherComponent` backed by `handle`'s `SwitcherModel`.
  WidgetBuilder switcher(ModelHandle!SwitcherModel handle) {
    import yguilib.widgets.internal.switcher_system : SwitcherSystem;

    assert(handle.isAlive(), "switcher handle must be alive");
    ModelHandle!SwitcherModel resolved = handle;
    if (auto store = fUi.getModelStore()) {
      resolved = store.ensureRegisteredForWidget(fWidget, handle.rawModel());
    }
    fWidget.components.switcher = new SwitcherComponent(resolved);
    if (auto sys = fUi.findWidgetSystem!SwitcherSystem()) {
      sys.watchWidget(fWidget);
    }
    return this;
  }

  /// Attaches a `SwitcherComponent` backed by `model`, registering it as
  /// widget-owned when `fUi.getModelStore()` is available.
  WidgetBuilder switcherModel(SwitcherModel model) {
    assert(model !is null, "switcher model must not be null");
    return switcher(ModelHandle!SwitcherModel(model));
  }

  /// Attaches a `SwitcherComponent` backed by `handle`'s `SwitcherModel`.
  WidgetBuilder switcherHandle(ModelHandle!SwitcherModel handle) {
    return switcher(handle);
  }

  /// Sets whether `SwitcherComponent` hides the container when no valid
  /// child is selected; call `switcher` or `component` first.
  WidgetBuilder switcherHideWhenEmpty(bool hide) {
    assert(fWidget.components.switcher !is null, "call switcher first");
    fWidget.components.switcher.hideWhenEmpty = hide;
    return this;
  }

  /// Sets whether the switcher's auto size covers its largest child,
  /// hidden ones included; call `switcher` or `component` first.
  WidgetBuilder switcherSizeToLargest(bool enabled) {
    assert(fWidget.components.switcher !is null, "call switcher first");
    fWidget.components.switcher.sizeToLargest = enabled;
    return this;
  }

  /**
   * Attaches or replaces the component `comp` of type `C`: a built-in type
   * (`WidgetComponents.isBuiltinComponent!C`, e.g. `Size`, `Anchor`,
   * `Tooltip`, `TextEditComponent`) is written to its `WidgetComponents`
   * field and must not be null; any other type is a user custom component
   * (`WidgetComponents.set`) and is allowed to be null (removes it).
   */
  WidgetBuilder component(C : WidgetComponent)(C comp) {
    static if (WidgetComponents.isBuiltinComponent!C) {
      assert(comp !is null, "built-in component must not be null");
      enum size_t index = WidgetComponents.builtinFieldIndex!C;
      fWidget.components.tupleof[index] = comp;
    } else {
      fWidget.components.set!C(comp);
    }
    return this;
  }

  /// Configures and attaches a child widget using this builder's UiSystem.
  /// `config` is allowed to be null.
  WidgetBuilder child(scope void delegate(WidgetBuilder) config) {
    auto cb = new WidgetBuilder(fUi).parent(fWidget);
    if (config !is null) {
      config(cb);
    }
    cb.build();
    return this;
  }

  /// Attaches one or more already-built child widgets to this widget.
  WidgetBuilder children(Widget[] childWidgets...) {
    foreach (cw; childWidgets) {
      assert(cw !is null, "Child widget must not be null");
      fWidget.addChild(cw);
    }
    return this;
  }

  /// Finalizes construction, asserts that `ViewArguments` match what the
  /// `ViewComponent` declares, registers any named WidgetView with `UiSystem`,
  /// updates `parentView` scope, and returns the constructed `Widget`.
  Widget build() {
    checkViewArguments(fWidget, fUi.getEvents(), fUi.getModels());
    if (ViewComponent v = fWidget.components.view) {
      if (v.widgetViewName.length > 0 && fUi.getWidgetViews() !is null) {
        if (WidgetView wv = fUi.getWidgetViews().findByName(v.widgetViewName)) {
          wv.registerViewWidget(fWidget);
        }
      }
    }
    fWidget.update(WidgetUpdateScope.parentView);
    return fWidget;
  }

package(yguilib):
  @disable this();

  this(UiSystem ui) {
    assert(ui !is null, "UiSystem must not be null");
    fUi = ui;
    fWidget = ui.makeWidget();
  }

private:
  Size ensureSize() {
    return fWidget.ensureSize();
  }

  FlexContainer ensureFlex() {
    if (fWidget.components.flexContainer is null) {
      fWidget.components.flexContainer = new FlexContainer();
    }
    return fWidget.components.flexContainer;
  }

  Anchor ensureAnchor() {
    if (fWidget.components.anchor is null) {
      fWidget.components.anchor = new Anchor();
    }
    return fWidget.components.anchor;
  }

  Background ensureBg(Background.Style defaultStyle, float defaultRadius) {
    if (fWidget.components.background is null) {
      fWidget.components.background = new Background(
        ColorF(0, 0, 0, 0),
        defaultStyle,
        defaultRadius
      );
    }
    return fWidget.components.background;
  }

  Border ensureBorder(Border.Style defaultStyle, float defaultRadius) {
    if (fWidget.components.border is null) {
      auto b = new Border(
        defaultBuilderBorderColor, defaultBuilderBorderWidth, defaultStyle
      );
      b.cornerRadius = defaultRadius;
      fWidget.components.border = b;
    }
    return fWidget.components.border;
  }

  TextLabel ensureText() {
    if (fWidget.components.textLabel is null) {
      fWidget.components.textLabel =
        new TextLabel("", defaultTextLabelColor);
    }
    return fWidget.components.textLabel;
  }

  DebugDrawComponent ensureDebugDraw() {
    if (fWidget.components.debugDraw is null) {
      fWidget.components.debugDraw = new DebugDrawComponent();
    }
    return fWidget.components.debugDraw;
  }

  // Returns `id` after asserting it is null or registered in `fUi`.
  EventId checkedId(EventId id) {
    assert(
      id.isNull || fUi.getEvents().isRegistered(id),
      "event id is not registered in this UiSystem"
    );
    return id;
  }

  // Every mouse hook makes the widget hittable (`handleInput`).
  MouseEvent ensureMouseEvent() {
    fWidget.handleInput = true;
    if (fWidget.components.mouseEvent is null) {
      fWidget.components.mouseEvent = new MouseEvent();
    }
    return fWidget.components.mouseEvent;
  }

  ViewportCapture ensureViewportCapture() {
    if (fWidget.components.viewportCapture is null) {
      fWidget.components.viewportCapture = new ViewportCapture();
    }
    return fWidget.components.viewportCapture;
  }

  ViewComponent ensureView() {
    if (fWidget.components.view is null) {
      fWidget.components.view = new ViewComponent();
    }
    return fWidget.components.view;
  }

  ViewArguments ensureViewArgs() {
    if (fWidget.components.viewArgs is null) {
      fWidget.components.viewArgs = new ViewArguments();
    }
    return fWidget.components.viewArgs;
  }

  ScrollableArea ensureScrollableArea() {
    if (fWidget.components.scrollableArea is null) {
      fWidget.components.scrollableArea = new ScrollableArea();
    }
    return fWidget.components.scrollableArea;
  }

  WidgetArrayComponent ensureWidgetArray() {
    if (fWidget.components.widgetArray is null) {
      fWidget.components.widgetArray = new WidgetArrayComponent();
    }
    return fWidget.components.widgetArray;
  }

  VirtListComponent ensureVirtList() {
    fWidget.clipChildren = true;
    if (fWidget.components.virtList is null) {
      fWidget.components.virtList = new VirtListComponent();
    }
    return fWidget.components.virtList;
  }

  Focus ensureFocus() {
    if (fWidget.components.focus is null) {
      fWidget.components.focus = new Focus();
    }
    return fWidget.components.focus;
  }

  UiSystem fUi;
  Widget fWidget;
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.widget_view : WidgetViewBase;

  auto ui = new UiSystemImpl(null);

  // Basic hierarchy, flex, roundBg, border, child, and children tests
  auto root = WidgetBuilder.make(ui)
    .name("root")
    .bounds(10, 20, 800, 600)
    .flexRow()
    .gap(12.0f)
    .justify(JustifyContent.center)
    .alignItems(AlignItems.center)
    .roundBg(ColorF(0.1f, 0.12f, 0.15f, 1.0f))
    .bgRadius(8.0f)
    .border(ColorF(0.3f, 0.35f, 0.4f, 1.0f))
    .borderWidth(1.5f)
    .child((WidgetBuilder b) {
      b.name("child1")
        .fixedSize(100.0f, 40.0f)
        .paddingVh(4.0f, 8.0f)
        .margin(Insets.horizontal(10.0f).withTop(14.0f).withBottom(15.0f))
        .text("Child 1")
        .textColor(ColorF(1, 1, 1, 1))
        .fontSize(14.0f)
        .textAlign(TextLabel.Alignment.center)
        .multiline(true)
        .ellipsis(false)
        .onMouseDown(ui.getEvents().register("test.child1Click"));
    })
    .children(
      WidgetBuilder.make(ui)
        .name("child2")
        .pos(5, 8)
        .size(120, 40)
        .autoSize()
        .minWidth(50.0f)
        .minHeight(20.0f)
        .maxWidth(200.0f)
        .maxHeight(100.0f)
        .text("Child 2")
        .build()
    )
    .build();

  assert(root !is null);
  assert(root.name == "root");
  assert(root.rect == RectF(10, 20, 800, 600));
  assert(root.getChildren().length == 2);
  assert(root.components.flexContainer !is null);
  assert(root.components.flexContainer.direction == FlexDirection.row);
  assert(root.components.flexContainer.gap == 12.0f);
  assert(root.components.background.style == Background.Style.round);
  assert(root.components.background.cornerRadius == 8.0f);
  assert(root.components.border.width == 1.5f);

  auto c1 = root.getChildren()[0];
  assert(c1.name == "child1");
  assert(c1.rect.width == 100.0f && c1.rect.height == 40.0f);
  assert(c1.components.size.padding.top == 4.0f);
  assert(c1.components.size.padding.left == 8.0f);
  assert(c1.components.size.margin.left == 10.0f);
  assert(c1.components.size.margin.top == 14.0f);
  assert(c1.components.size.margin.bottom == 15.0f);
  assert(c1.components.textLabel.caption == "Child 1");
  assert(c1.components.textLabel.fontSize == 14.0f);
  assert(c1.components.textLabel.alignment == TextLabel.Alignment.center);
  assert(c1.components.textLabel.multiline);
  assert(!c1.components.textLabel.overflowEllipsis);
  assert(c1.inputEnabled);
  assert(c1.handleInput);
  assert(c1.components.mouseEvent.mouseDown ==
    ui.getEvents().find("test.child1Click"));

  auto c2 = root.getChildren()[1];
  assert(c2.name == "child2");
  assert(c2.rect == RectF(5, 8, 120, 40));
  assert(c2.components.size.minWidth == 50.0f);
  assert(c2.components.size.maxHeight == 100.0f);

  // Orthogonal padding/margin/anchor/border/fraction/visibility modifiers
  auto anchored = WidgetBuilder.make(ui)
    .parent(root)
    .name("anchored")
    .size(40, 24)
    .visible(false)
    .inputEnabled(false)
    .handleInput(true)
    .clipContents(false)
    .clipChildren(true)
    .bg(ColorF(0.2f, 0.3f, 0.4f, 1.0f))
    .bgStyle(Background.Style.none)
    .border(ColorF(0.9f, 0.8f, 0.7f, 1.0f))
    .borderStyle(Border.Style.dashed)
    .borderDashLen(6.0f)
    .borderDashGap(3.0f)
    .anchorRight(5.0f)
    .anchorBottom(2.0f)
    .attachId("anchoredId")
    .attachedTo("otherId", PointF(0.0f, 1.0f), PointF(1.0f, 0.5f))
    .paddingTop(1.0f)
    .paddingRight(2.0f)
    .paddingBottom(3.0f)
    .paddingLeft(4.0f)
    .fractionWidth(1.0f)
    .fixedHeight(30.0f)
    .build();

  assert(!anchored.visible);
  assert(!anchored.inputEnabled);
  assert(anchored.handleInput);
  assert(!anchored.clipContents);
  assert(anchored.clipChildren);
  assert(anchored.components.background.style == Background.Style.none);
  assert(anchored.components.border.style == Border.Style.dashed);
  assert(anchored.components.border.dashLen == 6.0f);
  assert(anchored.components.border.gap == 3.0f);
  assert(anchored.components.anchor.right.get == 5.0f);
  assert(anchored.components.anchor.bottom.get == 2.0f);
  assert(anchored.components.anchor.left.isNull);
  assert(anchored.components.attachId.name == "anchoredId");
  assert(anchored.components.attachedTo.target == "otherId");
  assert(anchored.components.attachedTo.pivot == PointF(0.0f, 1.0f));
  assert(anchored.components.attachedTo.targetPoint == PointF(1.0f, 0.5f));
  assert(anchored.components.size.padding == Insets(1, 2, 3, 4));
  assert(anchored.components.size.width.mode == SizingMode.fraction);
  assert(anchored.components.size.height.mode == SizingMode.fixed);
  assert(anchored.components.size.height.value == 30.0f);

  // Automatic WidgetView registration via viewName + UiSystem
  final class TestWidgetView : WidgetViewBase {
    override string getWidgetViewName() {
      return "TestViewName";
    }
  }
  auto testView = new TestWidgetView();
  ui.getWidgetViews().register(testView.getWidgetViewName(), testView);

  const btnEv = ui.getEvents().register("test.btn");
  const pressEv = ui.getEvents().register("test.press");
  EventIdMap viewRenameMap;
  viewRenameMap.set(btnEv, pressEv);
  auto viewRoot = WidgetBuilder.make(ui)
    .name("viewRoot")
    .viewEvents(viewRenameMap)
    .viewName("TestViewName")
    .child((WidgetBuilder b) {
      b.name("viewChild");
    })
    .build();

  assert(viewRoot.components.view !is null);
  assert(*viewRoot.components.view.renameIds.lookup(btnEv) == pressEv);
  assert(testView.isWidgetRegistered(viewRoot));
  assert(viewRoot.getChildren()[0].getParentView() is viewRoot);

  // DebugDrawComponent builder helpers
  auto dbgWidget = WidgetBuilder.make(ui)
    .name("dbg")
    .debugDrawRecursive(true)
    .debugDrawColors(ColorF(1, 0, 0, 1), ColorF(0, 0, 0, 1))
    .build();
  assert(dbgWidget.components.debugDraw !is null);
  assert(dbgWidget.components.debugDraw.enabled);
  assert(dbgWidget.components.debugDraw.recursive);
  assert(dbgWidget.components.debugDraw.fgColor == ColorF(1, 0, 0, 1));
  assert(dbgWidget.components.debugDraw.bgColor == ColorF(0, 0, 0, 1));

  // ScrollableArea, WidgetArray, Focus, DefaultButton, and custom component
  final class DummyArrayProvider : WidgetArrayProvider {
    override void addWidget(Widget parent) {}
    override void updateWidgetAt(Widget w, size_t index) {}
  }
  final class ExtraDataComponent : WidgetComponent {
    int tag;
    this(int tag) {
      this.tag = tag;
    }
  }

  const scrolledEv = ui.getEvents().register("test.scrolled");
  const focusInEv = ui.getEvents().register("test.featureFocusIn");
  const focusOutEv = ui.getEvents().register("test.featureFocusOut");
  const capEnterEv = ui.getEvents().register("test.capEnter");
  const capLeaveEv = ui.getEvents().register("test.capLeave");
  auto arrProvider = new DummyArrayProvider();
  auto extra = new ExtraDataComponent(42);
  auto featureWidget = WidgetBuilder.make(ui)
    .name("featureWidget")
    .scrollableArea()
    .scrollOffset(10.0f, 20.0f)
    .scrollClamp(false)
    .onScrollChanged(scrolledEv)
    .widgetArray(arrProvider)
    .widgetArrayCount(4)
    .focus(true)
    .focusSkip(false)
    .focusRoot(true)
    .focusGroupName("features")
    .focusModalRoot(true)
    .onFocusIn(focusInEv)
    .onFocusOut(focusOutEv)
    .viewportCapture("vp3d", true)
    .onViewportCapture(capEnterEv, capLeaveEv)
    .defaultButton(true)
    .component(extra)
    .build();

  assert(featureWidget.clipChildren);
  assert(featureWidget.handleInput);
  assert(featureWidget.components.viewportCapture !is null);
  assert(featureWidget.components.viewportCapture.contextName == "vp3d");
  assert(featureWidget.components.viewportCapture.captureOnClick);
  assert(featureWidget.components.viewportCapture.captureEntered == capEnterEv);
  assert(featureWidget.components.viewportCapture.captureLeft == capLeaveEv);
  assert(featureWidget.components.scrollableArea.offset == PointF(10, 20));
  assert(!featureWidget.components.scrollableArea.clampOffset);
  assert(featureWidget.components.scrollableArea.scrollChangedEvent ==
    scrolledEv);
  assert(featureWidget.components.widgetArray.provider is arrProvider);
  assert(featureWidget.components.widgetArray.itemsCount == 4);
  assert(featureWidget.components.focus.focused);
  assert(!featureWidget.components.focus.skip);
  assert(featureWidget.components.focus.focusRoot);
  assert(featureWidget.components.focus.focusGroupName == "features");
  assert(featureWidget.components.focus.modalRoot);
  assert(featureWidget.components.focus.focusIn == focusInEv);
  assert(featureWidget.components.focus.focusOut == focusOutEv);
  assert(featureWidget.components.defaultButton !is null);
  assert(featureWidget.components.get!ExtraDataComponent() is extra);
}

// videoSurface, videoFit, videoTint and videoPresentedEvent configure a
// VideoSurface.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.render.render_types : brightWhite;
  import yguilib.video.clock : SystemClock;
  import yguilib.video.frame_queue : VideoFrameQueue;

  auto ui = new UiSystemImpl(null);
  auto queue = new VideoFrameQueue(2);
  auto clock = new SystemClock();
  auto stream = new VideoStream(queue, clock);
  const presentedEv = ui.getEvents().register("test.framePresented");
  auto w = WidgetBuilder.make(ui)
    .name("video")
    .fixedSize(160, 90)
    .videoSurface(stream)
    .videoFit(VideoFit.cover)
    .videoTint(ColorF(0.5f, 0.5f, 0.5f, 1))
    .videoPresentedEvent(presentedEv)
    .build();
  auto vs = w.components.videoSurface;
  assert(vs !is null);
  assert(vs.getStream() is stream);
  assert(vs.getStream().getQueue() is queue
    && vs.getStream().getClock() is clock);
  assert(vs.fit == VideoFit.cover);
  assert(vs.tint == ColorF(0.5f, 0.5f, 0.5f, 1));
  assert(vs.presentedEvent == presentedEv);

  // A second widget shows the same stream with the default tint.
  auto mirror = WidgetBuilder.make(ui)
    .videoSurface(stream)
    .build();
  assert(mirror.components.videoSurface.getStream() is stream);
  assert(mirror.components.videoSurface !is vs);
  assert(mirror.components.videoSurface.tint == brightWhite);
}

// flexWrap and crossGap configure FlexContainer wrapping options.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  auto w = WidgetBuilder.make(ui)
    .name("wrapBox")
    .flexRow()
    .flexWrap(FlexWrap.wrap)
    .gap(6.0f)
    .crossGap(10.0f)
    .build();
  assert(w.components.flexContainer !is null);
  assert(w.components.flexContainer.wrap == FlexWrap.wrap);
  assert(w.components.flexContainer.gap == 6.0f);
  assert(w.components.flexContainer.effectiveCrossGap() == 10.0f);
}

// Declared events and models with their arguments; build() checks them.
unittest {
  import core.exception : AssertError;
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  static final class ArgModel : VersionedModel {
  }

  auto ui = new UiSystemImpl(null);
  const toggled = ui.getEvents().register("test.toggled");
  const user = ui.getEvents().register("test.user");
  const type = ui.getModels().register!ArgModel("test.argModel");
  auto model = new ArgModel();

  auto w = WidgetBuilder.make(ui)
    .name("composite")
    .rect(RectF(0, 0, 10, 10))
    .declareEvent(toggled)
    .declareModel("model", type)
    .argEvent(toggled, user)
    .argModel("model", model)
    .build();
  assert(w.components.view.declaredEvents == [toggled]);
  assert(*w.components.viewArgs.events.lookup(toggled) == user);
  assert(w.components.viewArgs.models["model"] is model);

  bool threw = false;
  try {
    WidgetBuilder.make(ui)
      .name("noModel")
      .rect(RectF(0, 0, 10, 10))
      .declareModel("model", type)
      .build();
  } catch (AssertError) {
    threw = true;
  }
  assert(threw, "a missing model must assert");
}
