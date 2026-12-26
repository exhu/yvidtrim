/**
 * selectable_text.d - Read-only text that can be selected and copied:
 * `SelectableTextBuilder`.
 *
 * One widget with a `TextViewComponent`, without a scrollbar or a controller;
 * `TextViewSystem` handles the mouse selection, Ctrl+A and Ctrl+C. A press
 * focuses it, but Tab does not reach it (`Focus.noTabStop`).
 */
module yguilib.controls.selectable_text;

import yguilib.controls.internal.common : ControlBase;
import yguilib.controls.options : SizeOptions;
import yguilib.render.font : defaultFontPtSize;
import yguilib.render.render_types : RectF;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.input_comp : Focus;
import yguilib.widgets.text_view_comp : TextViewComponent;
import yguilib.widgets.widget : Widget;

/**
 * Fluent builder of a selectable read-only text. By default an axis with a
 * positive `rect` extent is fixed and the other one fits the text; a fitted
 * width is that of the widest row, so set `SizeOptions.withMaxWidth` to wrap.
 */
struct SelectableTextBuilder {
  /// Sets the widget name (defaults to `"selectableText"` when empty).
  ref SelectableTextBuilder name(string widgetName) return {
    fBase.setName(widgetName);
    return this;
  }

  /// Sets the shown text.
  ref SelectableTextBuilder text(string value) return {
    fText = value;
    return this;
  }

  /// False shows the text as one line, its line breaks turned into spaces.
  ref SelectableTextBuilder multiline(bool on) return {
    fMultiline = on;
    return this;
  }

  /// False breaks rows only at line breaks.
  ref SelectableTextBuilder wrap(bool on) return {
    fWrap = on;
    return this;
  }

  /// Sets the font size in points.
  ref SelectableTextBuilder fontSize(float pt) return {
    fFontSize = pt;
    return this;
  }

  /// Sets the text color.
  ref SelectableTextBuilder color(ThemeColor value) return {
    fColor = value;
    return this;
  }

  /// Sets the alignment of the rows.
  ref SelectableTextBuilder textAlign(TextLabel.Alignment value) return {
    fAlignment = value;
    return this;
  }

  /// Replaces the sizing options.
  ref SelectableTextBuilder sizing(SizeOptions opts) return {
    fBase.setSizing(opts);
    return this;
  }

  /// Builds the widget. `parent` may be null.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");

    auto view = new TextViewComponent();
    view.color = fColor;
    view.fontSize = fFontSize;
    view.alignment = fAlignment;
    view.wrap = fWrap;
    view.fitContent = true;
    view.setText(fMultiline ? fText : singleLineFromText(fText));

    auto focus = new Focus();
    focus.noTabStop = true;

    auto size = fBase.sizing().resolveFromRect(rect);
    return WidgetBuilder.make(ui)
      .parent(parent)
      .name(fBase.resolvedName())
      .rect(SizeOptions.resolveInitialRect(rect, size))
      .component(size)
      .component(view)
      .component(focus)
      .handleInput(true)
      .build();
  }

private:
  ControlBase fBase = ControlBase.withDefaultName("selectableText");
  string fText = "";
  bool fMultiline = true;
  bool fWrap = true;
  float fFontSize = defaultFontPtSize;
  ThemeColor fColor = ThemeColor.fromRole(ColorRole.text);
  TextLabel.Alignment fAlignment = TextLabel.Alignment.left;

  /// Returns `text` with each line break replaced by a space.
  static string singleLineFromText(string text) {
    import std.array : replace;

    return text.replace("\r\n", " ").replace("\n", " ").replace("\r", " ");
  }
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.layout_comp : SizingMode;

  auto ui = makeHeadlessUiSystem();
  SelectableTextBuilder b;
  auto w = b.text("a\r\nb\nc\rd").build(ui, null, RectF(0, 0, 0, 0));
  assert(w.name == "selectableText");
  assert(w.handleInput);
  assert(w.getChildren().length == 0);
  assert(w.components.focus.noTabStop && !w.components.focus.skip);
  assert(w.components.size.width.mode == SizingMode.auto_);
  assert(w.components.size.height.mode == SizingMode.auto_);
  auto view = w.components.textView;
  assert(view.getText() == "a\r\nb\nc\rd");
  assert(view.wrap && view.fitContent);
  assert(view.pressTarget is null);

  const color = ThemeColor.fromRole(ColorRole.danger);
  auto line = b
    .name("line")
    .multiline(false)
    .wrap(false)
    .fontSize(18.0f)
    .color(color)
    .textAlign(TextLabel.Alignment.center)
    .sizing(SizeOptions().withMaxWidth(120.0f))
    .build(ui, null, RectF(0, 0, 0, 30));
  view = line.components.textView;
  assert(line.name == "line");
  assert(view.getText() == "a b c d");
  assert(!view.wrap);
  assert(view.fontSize == 18.0f && view.color == color);
  assert(view.alignment == TextLabel.Alignment.center);
  assert(line.components.size.maxWidth == 120.0f);
  assert(line.components.size.height.mode == SizingMode.fixed);
  assert(line.rect.height == 30.0f);
}
