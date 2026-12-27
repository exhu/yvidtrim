/**
 * common.d - Shared UI helpers and components for guidemo.
 */
module guidemo.common;

import guidemo.demo_model_helpers : formatPageStatus, isPageActive;
import guidemo.model : DemoModel, DemoPage;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.model : ModelTracker;
import yguilib.model_store : ModelHandle;
import yguilib.render.render_types : ColorF, lerpColor, RectF;
import yguilib.style : darkPalette, lightPalette;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;

/// Background of section cards, the header and the footer.
enum cardBgColor = ThemeColor.fromRole(ColorRole.surfaceRaised);
/// Border of section cards, the header and the footer.
enum cardBorderColor = ThemeColor.fromRole(ColorRole.border);
/// Boxes inside a card: notes, status readouts, demo areas.
enum noteBgColor = ThemeColor.fromRole(ColorRole.surfaceSunken);
/// ditto
enum noteBorderColor = ThemeColor.fromRole(ColorRole.borderMuted);
/// Stronger border of boxes that show an area.
enum frameBorderColor = ThemeColor.fromRole(ColorRole.border);
/// Card titles and other prominent text.
enum bodyTextColor = ThemeColor.fromRole(ColorRole.text);
/// Descriptions and hints.
enum hintTextColor = ThemeColor.fromRole(ColorRole.textMuted);
/// Titles of note boxes and live status texts.
enum highlightTextColor = ThemeColor.fromRole(ColorRole.warning);
/// Counters and readouts of a successful state.
enum positiveTextColor = ThemeColor.fromRole(ColorRole.success);

/*
 * Decorative tints. Each takes the color of the dark theme and derives the
 * light one from its hue: pale fills that carry dark text, darker lines and
 * text.
 */

/// Fill of a decorated box or button; `dark` is its dark theme color.
ThemeColor tintBg(ColorF dark) nothrow @safe @nogc {
  return ThemeColor.fromPair(dark, paleFrom(dark, 0.35f));
}

/// Fill of a hovered button; `dark` is its dark theme color.
ThemeColor tintHoverBg(ColorF dark) nothrow @safe @nogc {
  return ThemeColor.fromPair(dark, paleFrom(dark, 0.6f));
}

/// Fill of a pressed button or a strong mark; `dark` is its dark theme color.
ThemeColor tintPressBg(ColorF dark) nothrow @safe @nogc {
  return ThemeColor.fromPair(dark, paleFrom(dark, 0.85f));
}

/// Border, stroke or small mark; `dark` is its dark theme color.
ThemeColor tintLine(ColorF dark) nothrow @safe @nogc {
  const ColorF h = hueFrom(dark);
  return ThemeColor.fromPair(
    dark, ColorF(h.r * 0.63f, h.g * 0.63f, h.b * 0.63f, dark.a)
  );
}

/// Text on a card or a pale fill; `dark` is its dark theme color.
ThemeColor tintText(ColorF dark) nothrow @safe @nogc {
  const ColorF h = hueFrom(dark);
  return ThemeColor.fromPair(dark, ColorF(
    h.r * h.r * 0.42f, h.g * h.g * 0.42f, h.b * h.b * 0.42f, dark.a
  ));
}

/// Mixes `a` and `b` by `t` in 0..1 for the dark and the light theme, so that
/// the result still follows a theme switch. The high-contrast theme shows the
/// mix of the light one. The ends return `a` and `b` themselves.
ThemeColor lerpThemeColor(in ThemeColor a, in ThemeColor b, float t) {
  if (t <= 0.0f) {
    return a;
  }
  if (t >= 1.0f) {
    return b;
  }
  return ThemeColor.fromPair(
    lerpColor(a.resolve(darkPalette), b.resolve(darkPalette), t),
    lerpColor(a.resolve(lightPalette), b.resolve(lightPalette), t)
  );
}

/**
 * Parameters for constructing a page controller.
 *
 * `P` is the page view class; `T` is the page model tracker or a
 * `<Page>Trackers` struct exposing `static T from(ref T)`.
 */
struct PageControllerParams(P, T) {
  UiSystem ui;
  P page;

  /// Returns the shared demo model tracker (must be set via `withDemoTracker`).
  ref ModelTracker!DemoModel getDemoTracker() return {
    return fDemoTracker.get;
  }

  /// Returns the page tracker(s) (must be set via `withTrackers`).
  ref T getTrackers() return {
    return fTrackers.get;
  }

  /// Sets the UI system.
  ref PageControllerParams withUi(UiSystem ui) return {
    this.ui = ui;
    return this;
  }

  /// Sets the shared demo model tracker.
  ref PageControllerParams withDemoTracker(
    ref ModelTracker!DemoModel otherTracker
  ) return {
    fDemoTracker = ModelTracker!DemoModel.from(otherTracker);
    return this;
  }

  /// Sets the page tracker(s), sharing models with `otherTrackers`.
  ref PageControllerParams withTrackers(ref T otherTrackers) return {
    fTrackers = T.from(otherTrackers);
    return this;
  }

  /// Sets the page view.
  ref PageControllerParams withPage(P page) return {
    this.page = page;
    return this;
  }

private:
  import std.typecons : Nullable;

  Nullable!(ModelTracker!DemoModel) fDemoTracker;
  Nullable!T fTrackers;
}

/**
 * Parameters for constructing a model-driven page controller.
 *
 * `P` is the page view class; `H` is a `ModelHandle!M` or a `<Page>Models`
 * struct holding handles.
 */
struct PageModelParams(P, H) {
  UiSystem ui;
  P page;

  /// Returns the shared demo model handle (must be set via `withDemo`).
  ModelHandle!DemoModel getDemo() {
    return fDemo.get;
  }

  /// Returns the page model handle(s) (must be set via `withModels`).
  H getModels() {
    return fModels.get;
  }

  /// Sets the UI system.
  ref PageModelParams withUi(UiSystem ui) return {
    this.ui = ui;
    return this;
  }

  /// Sets the shared demo model handle.
  ref PageModelParams withDemo(ModelHandle!DemoModel demo) return {
    fDemo = demo;
    return this;
  }

  /// Sets the page model handle(s).
  ref PageModelParams withModels(H models) return {
    fModels = models;
    return this;
  }

  /// Sets the page view.
  ref PageModelParams withPage(P page) return {
    this.page = page;
    return this;
  }

private:
  import std.typecons : Nullable;

  Nullable!(ModelHandle!DemoModel) fDemo;
  Nullable!H fModels;
}

/// Returns true if `ev` matches `targetKey` (case-insensitive for ASCII
/// letters) or `targetScan`.
bool isKey(in AppEvent ev, Keycode targetKey, Scancode targetScan) {
  if (ev.getKeyData().scancode == targetScan) {
    return true;
  }
  if (ev.getKeyData().key == targetKey) {
    return true;
  }
  // Handle potential uppercase ASCII keycode
  if (targetKey >= 'a' && targetKey <= 'z') {
    if (ev.getKeyData().key == (targetKey - 32)) {
      return true;
    }
  }
  return false;
}

/// Factory function to create standard section cards across all demo pages.
Widget makeSectionCard(
  UiSystem ui,
  Widget parent,
  RectF rect,
  string title,
  string name
) {
  const string cardName = (name.length > 0) ? name : "sectionCard";
  auto card = WidgetBuilder.make(ui)
    .parent(parent)
    .name(cardName)
    .rect(rect)
    .roundBg(cardBgColor)
    .bgRadius(8.0f)
    .border(cardBorderColor)
    .borderWidth(1.0f)
    .build();

  WidgetBuilder.make(ui)
    .parent(card)
    .name(cardName ~ "Title")
    .rect(RectF(12, 10, rect.width - 24, 20))
    .text(title)
    .textColor(bodyTextColor)
    .build();

  return card;
}

/// Focus group name of every demo page root (only the active page is
/// visible, so only its group is in the focus scope).
enum string contentFocusGroupName = "content";

/**
 * Makes `w` the root of the focus group `groupName` (F6 / Shift+F6 jump
 * between groups, Tab / Shift+Tab cycle inside one). `w` itself is not
 * focusable; its focusable descendants become the group members.
 */
void markFocusGroup(Widget w, string groupName) {
  import yguilib.widgets.input_comp : Focus;

  assert(w !is null, "w must not be null");
  if (w.components.focus is null) {
    w.components.focus = new Focus();
  }
  w.components.focus.focusRoot = true;
  w.components.focus.skip = true;
  w.components.focus.focusGroupName = groupName;
}

/// Synchronizes the shared `DemoModel.statusText` for an active page.
/// Returns true if `statusText` was updated.
bool syncPageStatus(
  ref ModelTracker!DemoModel demoTracker,
  DemoPage page,
  string statusDetails
) {
  const auto m = demoTracker.getModel();
  if (!isPageActive(m, page)) {
    return false;
  }
  const string statusText = formatPageStatus(page, statusDetails);
  if (m.statusText == statusText) {
    return false;
  }
  auto dm = demoTracker.edit();
  dm.statusText = statusText;
  demoTracker.commit(dm);
  return true;
}

/// Synchronizes the shared `DemoModel.statusText` for an active page using
/// `ModelHandle`. Returns true if `statusText` was updated.
bool syncPageStatusHandle(
  ref ModelHandle!DemoModel demo,
  DemoPage page,
  string statusDetails
) {
  const auto m = demo.get();
  if (!isPageActive(m, page)) {
    return false;
  }
  const string statusText = formatPageStatus(page, statusDetails);
  if (m.statusText == statusText) {
    return false;
  }
  demo.mutate((dm) { dm.statusText = statusText; });
  return true;
}

unittest {
  auto demoModel = new DemoModel();
  auto tracker = ModelTracker!DemoModel(demoModel);

  const string expectedStatus = formatPageStatus(
    DemoPage.layoutPainter,
    "status"
  );

  // Initially active (layoutPainter): status published
  assert(syncPageStatus(tracker, DemoPage.layoutPainter, "status"));
  assert(tracker.getModel().statusText == expectedStatus);

  // Second call with same statusDetails does not re-dirty
  assert(!syncPageStatus(tracker, DemoPage.layoutPainter, "status"));

  // Switch activePage away from layoutPainter: status untouched
  auto m = tracker.edit();
  m.activePage = DemoPage.textLabel;
  tracker.commit(m);
  assert(!syncPageStatus(tracker, DemoPage.layoutPainter, "status"));
  assert(tracker.getModel().statusText == expectedStatus);
}

unittest {
  import yguilib.model_store : ModelStore;

  auto store = new ModelStore();
  auto demo = store.createShared!DemoModel();
  const string expectedStatus = formatPageStatus(
    DemoPage.layoutPainter,
    "status"
  );

  assert(syncPageStatusHandle(demo, DemoPage.layoutPainter, "status"));
  assert(demo.get().statusText == expectedStatus);
  assert(!syncPageStatusHandle(demo, DemoPage.layoutPainter, "status"));

  demo.mutate((m) { m.activePage = DemoPage.textLabel; });
  assert(!syncPageStatusHandle(demo, DemoPage.layoutPainter, "status"));
  assert(demo.get().statusText == expectedStatus);
}

// markFocusGroup makes a non-focusable named group root
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto w = new Widget(ui.nextWidgetId());
  markFocusGroup(w, contentFocusGroupName);
  assert(w.components.focus !is null);
  assert(w.components.focus.focusRoot);
  assert(w.components.focus.skip);
  assert(w.components.focus.focusGroupName == "content");

  // An existing Focus component is reused
  auto f = w.components.focus;
  markFocusGroup(w, "other");
  assert(w.components.focus is f);
  assert(f.focusGroupName == "other");
}

private:

/// Returns `c` scaled to full brightness; grey for black. Keeps the alpha.
ColorF hueFrom(ColorF c) nothrow @safe @nogc {
  import std.algorithm.comparison : max;

  const float top = max(c.r, c.g, c.b);
  return top > 0.0f ? ColorF(c.r / top, c.g / top, c.b / top, c.a)
    : ColorF(1.0f, 1.0f, 1.0f, c.a);
}

/// Returns white tinted with the hue of `c` by `strength` in 0..1.
ColorF paleFrom(ColorF c, float strength) nothrow @safe @nogc {
  ColorF pale = lerpColor(ColorF(1.0f, 1.0f, 1.0f), hueFrom(c), strength);
  pale.a = c.a;
  return pale;
}

// Tints keep the dark literal; their light colors are readable.
unittest {
  static float grey(ColorF c) {
    return 0.21f * c.r + 0.72f * c.g + 0.07f * c.b;
  }

  foreach (dark; [
    ColorF(0.18f, 0.35f, 0.60f), ColorF(0.18f, 0.50f, 0.30f),
    ColorF(0.65f, 0.20f, 0.25f), ColorF(0.95f, 0.70f, 0.30f, 0.5f),
    ColorF(0.40f, 0.24f, 0.55f),
  ]) {
    foreach (c; [
      tintBg(dark), tintHoverBg(dark), tintPressBg(dark), tintLine(dark),
      tintText(dark)
    ]) {
      assert(c.resolve(darkPalette) == dark && !c.isFixed());
      assert(c.resolve(lightPalette).a == dark.a);
    }
    const float bg = grey(tintBg(dark).resolve(lightPalette));
    const float hover = grey(tintHoverBg(dark).resolve(lightPalette));
    const float press = grey(tintPressBg(dark).resolve(lightPalette));
    const float line = grey(tintLine(dark).resolve(lightPalette));
    const float text = grey(tintText(dark).resolve(lightPalette));
    assert(bg > hover && hover > press && press > line && line > text);
    assert(bg > 0.75f && text < 0.42f);
  }
  assert(tintLine(ColorF(0, 0, 0, 1)).resolve(lightPalette).r > 0.0f);
}

// lerpThemeColor keeps the ends and mixes both themes.
unittest {
  const a = ThemeColor.fromRole(ColorRole.controlBg);
  const b = tintBg(ColorF(0.65f, 0.20f, 0.25f, 1.0f));
  assert(lerpThemeColor(a, b, 0.0f) == a);
  assert(lerpThemeColor(a, b, 1.0f) == b);
  const mid = lerpThemeColor(a, b, 0.5f);
  foreach (p; [&darkPalette, &lightPalette]) {
    assert(mid.resolve(*p) == lerpColor(a.resolve(*p), b.resolve(*p), 0.5f));
  }
}
