/**
 * options.d - Option structs shared by control builders: `SizeOptions`,
 * `ControlOptions` and `ActivationOptions`.
 */
module yguilib.controls.options;

import std.typecons : Nullable, nullable;
import yguilib.commands.registry : CommandDef;
import yguilib.events.event_id : EventId;
import yguilib.render.render_types : RectF;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : Anchor, Dimension, Size, SizingMode;
import yguilib.widgets.tooltip_comp : Tooltip;

/**
 * How a control is sized. Width, height and min/max constraints are tracked
 * independently, so setting one axis keeps the control's default sizing on the
 * other. The `with...` methods return a changed copy.
 */
struct SizeOptions {
  /// A fixed `w` x `h` size.
  static SizeOptions fixed(float w, float h) {
    return SizeOptions().withFixedSize(w, h);
  }

  /// Both width and height sized to content.
  static SizeOptions autoSize() {
    return SizeOptions().withAutoSize();
  }

  /// The custom `Size` component `sz` (must not be null).
  static SizeOptions fromSize(Size sz) {
    return SizeOptions().withSize(sz);
  }

  /// Sets a custom `Size` component (`sz` must not be null), dropping all
  /// earlier axis and min/max overrides.
  SizeOptions withSize(Size sz) {
    assert(sz !is null, "sz must not be null");
    fCustom = sz;
    fWidth.nullify();
    fHeight.nullify();
    fMinWidth.nullify();
    fMinHeight.nullify();
    fMaxWidth.nullify();
    fMaxHeight.nullify();
    return this;
  }

  /// Sets a fixed `w` x `h` size.
  SizeOptions withFixedSize(float w, float h) {
    fWidth = Dimension(w, SizingMode.fixed);
    fHeight = Dimension(h, SizingMode.fixed);
    return this;
  }

  /// Sets width in fixed sizing mode.
  SizeOptions withFixedWidth(float w) {
    fWidth = Dimension(w, SizingMode.fixed);
    return this;
  }

  /// Sets height in fixed sizing mode.
  SizeOptions withFixedHeight(float h) {
    fHeight = Dimension(h, SizingMode.fixed);
    return this;
  }

  /// Sizes both width and height to content.
  SizeOptions withAutoSize() {
    fWidth = Dimension(0.0f, SizingMode.auto_);
    fHeight = Dimension(0.0f, SizingMode.auto_);
    return this;
  }

  /// Sizes width to content.
  SizeOptions withAutoWidth() {
    fWidth = Dimension(0.0f, SizingMode.auto_);
    return this;
  }

  /// Sizes height to content.
  SizeOptions withAutoHeight() {
    fHeight = Dimension(0.0f, SizingMode.auto_);
    return this;
  }

  /// Sets width in fraction sizing mode with flex-grow weight `wFr`.
  SizeOptions withFractionWidth(float wFr) {
    fWidth = Dimension(wFr, SizingMode.fraction);
    return this;
  }

  /// Sets height in fraction sizing mode with flex-grow weight `hFr`.
  SizeOptions withFractionHeight(float hFr) {
    fHeight = Dimension(hFr, SizingMode.fraction);
    return this;
  }

  /// Sets the minimum width constraint.
  SizeOptions withMinWidth(float minW) {
    fMinWidth = minW;
    return this;
  }

  /// Sets the minimum height constraint.
  SizeOptions withMinHeight(float minH) {
    fMinHeight = minH;
    return this;
  }

  /// Sets the maximum width constraint.
  SizeOptions withMaxWidth(float maxW) {
    fMaxWidth = maxW;
    return this;
  }

  /// Sets the maximum height constraint.
  SizeOptions withMaxHeight(float maxH) {
    fMaxHeight = maxH;
    return this;
  }

package(yguilib):

  /// Returns `Dimension(v, SizingMode.fixed)` when `v > 0`, else `auto_`.
  static Dimension fixedOrAuto(float v) nothrow @safe @nogc {
    return v > 0.0f
      ? Dimension(v, SizingMode.fixed)
      : Dimension(0.0f, SizingMode.auto_);
  }

  /// Applies positive fixed dimensions of `sz` to `r` (matching
  /// `WidgetBuilder.fixedWidth`/`fixedHeight`). `sz` is allowed to be null
  /// (returns `r` unchanged).
  static RectF resolveInitialRect(RectF r, const Size sz) nothrow @safe @nogc {
    if (sz is null) {
      return r;
    }
    if (sz.width.mode == SizingMode.fixed && sz.width.value > 0.0f) {
      r.width = sz.width.value;
    }
    if (sz.height.mode == SizingMode.fixed && sz.height.value > 0.0f) {
      r.height = sz.height.value;
    }
    return r;
  }

  /// True when a custom `Size` component was supplied via `withSize`.
  bool hasCustomSize() const nothrow @safe @nogc {
    return fCustom !is null;
  }

  /// True when an explicit `minWidth` override was set.
  bool hasMinWidth() const nothrow @safe @nogc {
    return !fMinWidth.isNull;
  }

  /**
   * Produces the final `Size` component using `defaultWidth` and
   * `defaultHeight` for any unspecified axes. Preserves object identity when
   * `withSize` was used.
   */
  Size resolve(Dimension defaultWidth, Dimension defaultHeight) {
    Size sz = fCustom !is null ? fCustom : new Size();
    if (fCustom is null) {
      sz.width = defaultWidth;
      sz.height = defaultHeight;
    }
    if (!fWidth.isNull) {
      sz.width = fWidth.get;
    }
    if (!fHeight.isNull) {
      sz.height = fHeight.get;
    }
    applyBounds(sz);
    return sz;
  }

  /// `resolve` with both axes sized to content by default.
  Size resolveAuto() {
    return resolve(
      Dimension(0.0f, SizingMode.auto_), Dimension(0.0f, SizingMode.auto_));
  }

  /// `resolve` with a fixed `w` x `h` default.
  Size resolveFixed(float w, float h) {
    return resolve(
      Dimension(w, SizingMode.fixed), Dimension(h, SizingMode.fixed));
  }

  /// `resolve` with a fixed default of the size of `rect`.
  Size resolveFixedRect(RectF rect) {
    return resolveFixed(rect.width, rect.height);
  }

  /// `resolve` with a default per axis: fixed when `rect` has a positive
  /// extent, else sized to content.
  Size resolveFromRect(RectF rect) {
    return resolve(fixedOrAuto(rect.width), fixedOrAuto(rect.height));
  }

private:
  Size fCustom;
  Nullable!Dimension fWidth;
  Nullable!Dimension fHeight;
  Nullable!float fMinWidth;
  Nullable!float fMinHeight;
  Nullable!float fMaxWidth;
  Nullable!float fMaxHeight;

  /// Writes the min/max overrides into `sz`.
  void applyBounds(Size sz) const {
    if (!fMinWidth.isNull) {
      sz.minWidth = fMinWidth.get;
    }
    if (!fMinHeight.isNull) {
      sz.minHeight = fMinHeight.get;
    }
    if (!fMaxWidth.isNull) {
      sz.maxWidth = fMaxWidth.get;
    }
    if (!fMaxHeight.isNull) {
      sz.maxHeight = fMaxHeight.get;
    }
  }
}

/**
 * How a control takes part in the widget tree: visibility, focus, anchor and
 * tooltip. The `with...` methods return a changed copy.
 */
struct ControlOptions {
  /// Initial visibility (`Widget.visible`).
  bool visible = true;
  /// Whether the control gets a `Focus` component, so Tab can reach it.
  bool focusable = true;
  /// Custom `Anchor` component; null adds none.
  Anchor anchor;
  /**
   * Tooltip text. Not set: the control's default (that of its command, if
   * any). Set: replaces the default; when empty or null a button shows its
   * caption and a checkbox shows no tooltip.
   */
  Nullable!string tooltip;

  /// Sets the initial visibility.
  ControlOptions withVisible(bool on) {
    visible = on;
    return this;
  }

  /// Sets whether the control is focusable.
  ControlOptions withFocusable(bool on) {
    focusable = on;
    return this;
  }

  /// Sets a custom `Anchor` component (`a` must not be null).
  ControlOptions withAnchor(Anchor a) {
    assert(a !is null, "a must not be null");
    anchor = a;
    return this;
  }

  /// Attaches a tooltip showing `hintText`.
  ControlOptions withTooltipText(string hintText) {
    tooltip = nullable(hintText);
    return this;
  }

  /// Attaches a tooltip whose text is taken from the caption (buttons only).
  ControlOptions withCaptionTooltip() {
    tooltip = nullable(string.init);
    return this;
  }

package(yguilib):

  /// Applies anchor, visibility and focus to the control root `b`. The
  /// control places the tooltip itself.
  void applyTo(WidgetBuilder b) {
    assert(b !is null, "b must not be null");
    if (anchor !is null) {
      b.component(anchor);
    }
    if (!visible) {
      b.visible(false);
    }
    if (focusable) {
      b.focus(false);
    }
  }

  /// Attaches `Tooltip` to `b` when `tooltip` is set. When
  /// `allowCaptionTooltip` is false, an empty/null string adds no tooltip.
  void applyTooltipTo(WidgetBuilder b, bool allowCaptionTooltip) const {
    assert(b !is null, "b must not be null");
    if (tooltip.isNull) {
      return;
    }
    const string text = tooltip.get;
    if (allowCaptionTooltip || text.length > 0) {
      b.component(Tooltip.withText(text));
    }
  }
}

/**
 * What activating a control does: send a view event or fire a command, never
 * both. The default does neither.
 */
struct ActivationOptions {
  /// Sends view event `id` (registered in the build `ui`; null = none).
  static ActivationOptions fromAction(EventId id) {
    ActivationOptions o;
    o.fAction = id;
    return o;
  }

  /**
   * Fires command `def` (source `button`, press phase). The control mirrors
   * the command's states. The command must be registered
   * (`CommandRegistry.registerSet`) and its key bindings added before the
   * control is built: the tooltip text is composed at build time.
   */
  static ActivationOptions fromCommand(in CommandDef def) {
    assert(!def.id.isNull, "command is not registered");
    ActivationOptions o;
    o.fCommand = def.id;
    return o;
  }

package(yguilib):

  /// The view event to send (null = none).
  EventId getAction() const {
    return fAction;
  }

  /// The command to fire (null = none).
  EventId getCommand() const {
    return fCommand;
  }

private:
  EventId fAction;
  EventId fCommand;
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  auto anchor = new Anchor();

  ControlOptions defaults;
  assert(defaults.visible && defaults.focusable);
  assert(defaults.anchor is null && defaults.tooltip.isNull);
  auto plain = WidgetBuilder.make(ui);
  defaults.applyTo(plain);
  auto w = plain.build();
  assert(w.visible && w.components.focus !is null);
  assert(w.components.anchor is null);

  auto changed = ControlOptions()
    .withVisible(false)
    .withFocusable(false)
    .withAnchor(anchor)
    .withTooltipText("Hint");
  assert(changed.tooltip.get == "Hint");
  auto other = WidgetBuilder.make(ui);
  changed.applyTo(other);
  auto o = other.build();
  assert(!o.visible && o.components.focus is null);
  assert(o.components.anchor is anchor);

  const caption = ControlOptions().withCaptionTooltip();
  assert(!caption.tooltip.isNull && caption.tooltip.get is null);

  const id = ui.getEvents().register("test.options");
  const sends = ActivationOptions.fromAction(id);
  assert(sends.getAction() == id && sends.getCommand().isNull);
}

unittest {
  const autoDim = Dimension(0.0f, SizingMode.auto_);
  static Dimension px(float v) {
    return Dimension(v, SizingMode.fixed);
  }

  SizeOptions defaults;
  assert(!defaults.hasCustomSize() && !defaults.hasMinWidth());
  auto plain = defaults.resolve(px(10), px(20));
  assert(plain.width == px(10) && plain.height == px(20));
  assert(plain.minWidth == 0 && plain.maxWidth == float.infinity);
  assert(plain !is defaults.resolve(px(10), px(20)));

  auto fixedSz = SizeOptions.fixed(30, 40).resolveAuto();
  assert(fixedSz.width == px(30) && fixedSz.height == px(40));
  auto autoSz = SizeOptions.autoSize().resolveFixed(5, 6);
  assert(autoSz.width == autoDim && autoSz.height == autoDim);

  auto wide = SizeOptions().withFractionWidth(2).resolveFixed(5, 6);
  assert(wide.width == Dimension(2, SizingMode.fraction));
  assert(wide.height == px(6));
  auto tall = SizeOptions().withFractionHeight(3).resolveFixed(5, 6);
  assert(tall.width == px(5));
  assert(tall.height == Dimension(3, SizingMode.fraction));
  auto axes = SizeOptions().withFixedWidth(7).withAutoHeight()
    .resolveFixed(5, 6);
  assert(axes.width == px(7) && axes.height == autoDim);
  auto other = SizeOptions().withAutoWidth().withFixedHeight(8)
    .resolveFixed(5, 6);
  assert(other.width == autoDim && other.height == px(8));

  auto bounded = SizeOptions()
    .withMinWidth(1)
    .withMinHeight(2)
    .withMaxWidth(3)
    .withMaxHeight(4);
  assert(bounded.hasMinWidth());
  auto b = bounded.resolveAuto();
  assert(b.minWidth == 1 && b.minHeight == 2);
  assert(b.maxWidth == 3 && b.maxHeight == 4);

  // `withSize` drops earlier overrides and keeps the object.
  auto custom = Size.fixed(11, 12);
  auto reset = bounded.withFixedSize(1, 1).withSize(custom);
  assert(reset.hasCustomSize() && !reset.hasMinWidth());
  assert(reset.resolveFixed(5, 6) is custom);
  assert(custom.width == px(11) && custom.height == px(12));
  assert(custom.minWidth == 0 && custom.maxHeight == float.infinity);
  auto later = SizeOptions.fromSize(custom).withFixedWidth(13)
    .withMinHeight(2);
  assert(later.resolveAuto() is custom);
  assert(custom.width == px(13) && custom.height == px(12));
  assert(custom.minHeight == 2);

  auto fromRect = defaults.resolveFixedRect(RectF(1, 2, 14, 0));
  assert(fromRect.width == px(14) && fromRect.height == px(0));
  auto content = defaults.resolveFromRect(RectF(1, 2, 14, 0));
  assert(content.width == px(14) && content.height == autoDim);
  auto initial = defaults.resolveFromRect(RectF.init);
  assert(initial.width == px(1) && initial.height == px(1));
  auto unset = defaults.resolveFromRect(RectF(0, 0, float.nan, float.nan));
  assert(unset.width == autoDim && unset.height == autoDim);
  assert(SizeOptions.fixedOrAuto(-1) == autoDim);

  const rect = RectF(1, 2, 5, 5);
  assert(SizeOptions.resolveInitialRect(rect, null) == rect);
  assert(SizeOptions.resolveInitialRect(rect, Size.autoSize()) == rect);
  assert(SizeOptions.resolveInitialRect(rect, Size.fixed(0, -1)) == rect);
  assert(SizeOptions.resolveInitialRect(rect, custom) == RectF(1, 2, 13, 12));
  const filled = SizeOptions.resolveInitialRect(RectF.init, custom);
  assert(filled.width == 13 && filled.height == 12);
  const nanRect = RectF(0, 0, float.nan, float.nan);
  const sized = SizeOptions.resolveInitialRect(nanRect, custom);
  assert(sized.width == 13 && sized.height == 12);
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  Tooltip applied(ControlOptions opts, bool allowCaption) {
    auto b = WidgetBuilder.make(ui);
    opts.applyTooltipTo(b, allowCaption);
    return b.build().components.tooltip;
  }

  foreach (allowCaption; [true, false]) {
    assert(applied(ControlOptions(), allowCaption) is null);
    auto hint = ControlOptions().withTooltipText("Hint");
    assert(applied(hint, allowCaption).text == "Hint");
  }
  auto empty = ControlOptions().withTooltipText("");
  auto captioned = ControlOptions().withCaptionTooltip();
  assert(applied(captioned, true) !is null && applied(empty, true) !is null);
  assert(applied(captioned, false) is null && applied(empty, false) is null);
}
