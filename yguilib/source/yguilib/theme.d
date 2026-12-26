/**
 * theme.d - Theme types: color roles, palettes, `ThemeColor` references and
 * the switchable `ThemeModel`. The palette values are in `yguilib.style`.
 *
 * Widgets store a `ThemeColor`; it is looked up in the current palette when
 * the widget is painted. A theme switch needs one repaint and no layout.
 */
module yguilib.theme;

import yguilib.model : VersionedModel;
import yguilib.render.render_types : ColorF;

/// The available themes.
enum ThemeKind {
  dark,
  light,
  /// A light theme with black text and darker labels and outlines.
  lightContrast,
}

/// True if `kind` is a theme with a light background.
bool isLight(ThemeKind kind) pure nothrow @safe @nogc {
  return kind != ThemeKind.dark;
}

/// The theme a `ThemeModel` starts with.
enum defaultThemeKind = ThemeKind.lightContrast;

/// How controls are drawn; independent of the `ThemeKind`.
enum ControlLook {
  /// Raised and sunken faces: gradients, highlights and inner shadows.
  relief,
  /// Plain fills and borders.
  flat,
}

/// Purpose of a color. Each palette has one color per role except `none`.
enum ColorRole {
  /// Not a role: the `ThemeColor` holds its own colors.
  none,
  /// Window behind all panels.
  windowBg,
  /// Panels and content areas.
  surface,
  /// Dialogs, menus and tooltips.
  surfaceRaised,
  /// Scrollbar tracks and other grooves.
  surfaceSunken,
  /// Text fields and checkbox boxes.
  fieldBg,
  border,
  /// Separators and other faint lines.
  borderMuted,
  controlBg,
  controlBorder,
  controlHoverBg,
  controlHoverBorder,
  controlPressedBg,
  controlPressedBorder,
  controlDisabledBg,
  controlDisabledBorder,
  text,
  textMuted,
  textDisabled,
  /// Active tab, highlighted menu item.
  accent,
  accentBorder,
  /// Checked toggle buttons and checkboxes.
  toggleBg,
  toggleBorder,
  /// Text and marks on `accent`, `toggleBg` and `dangerBg`.
  onAccent,
  thumb,
  thumbBorder,
  thumbActive,
  thumbActiveBorder,
  /// Background of selected text.
  selectionBg,
  focusRing,
  /// Text or mark of an error.
  danger,
  dangerBg,
  dangerBorder,
  warning,
  success,
  /// Dim behind modal dialogs.
  backdrop,
  shadow,
}

/// A theme: its kind and one color per role.
struct ThemePalette {
  /// Color of one role, to build a palette.
  struct Entry {
    ColorRole role;
    ColorF color;
  }

  /// Builds a palette from one entry for every role except `none`.
  static ThemePalette fromEntries(
    ThemeKind kind, in Entry[] entries
  ) pure nothrow @safe {
    ThemePalette p;
    p.kind = kind;
    bool[ColorRole.max + 1] seen;
    foreach (ref e; entries) {
      assert(e.role != ColorRole.none, "none has no palette color");
      assert(!seen[e.role], "duplicate palette role");
      seen[e.role] = true;
      p.fColors[e.role] = e.color;
    }
    foreach (isSet; seen[1 .. $]) {
      assert(isSet, "palette role without a color");
    }
    return p;
  }

  /// Returns the color of `role`, which must not be `none`.
  ColorF colorFromRole(ColorRole role) const pure nothrow @safe @nogc {
    assert(role != ColorRole.none, "none has no palette color");
    return fColors[role];
  }

  ThemeKind kind;

private:
  ColorF[ColorRole.max + 1] fColors;
}

/**
 * Color of a widget part: either a palette role, or a pair of literal colors
 * for the dark theme and the light ones. A plain `ColorF` becomes a pair of
 * equal colors and so looks the same in all themes.
 */
struct ThemeColor {
  /// Makes a color that is the same in all themes.
  this(ColorF color) pure nothrow @safe @nogc {
    fDark = color;
    fLight = color;
  }

  /// Returns a reference to the palette color of `role` (not `none`).
  static ThemeColor fromRole(ColorRole role) pure nothrow @safe @nogc {
    assert(role != ColorRole.none, "role must not be none");
    ThemeColor c;
    c.fRole = role;
    return c;
  }

  /// Returns a color with one value for the dark theme and one for the light
  /// ones.
  static ThemeColor fromPair(
    ColorF dark, ColorF light
  ) pure nothrow @safe @nogc {
    ThemeColor c;
    c.fDark = dark;
    c.fLight = light;
    return c;
  }

  ref ThemeColor opAssign(ColorF color) return pure nothrow @safe @nogc {
    fRole = ColorRole.none;
    fDark = color;
    fLight = color;
    fAlphaFactor = 1.0f;
    return this;
  }

  bool opEquals(in ThemeColor other) const pure nothrow @safe @nogc {
    return fRole == other.fRole && fDark == other.fDark &&
      fLight == other.fLight && fAlphaFactor == other.fAlphaFactor;
  }

  /// True if this is the literal `color` in all themes; a role never is.
  bool opEquals(in ColorF color) const pure nothrow @safe @nogc {
    return fRole == ColorRole.none && fDark == color && fLight == color;
  }

  size_t toHash() const pure nothrow @safe {
    return hashOf(fRole, hashOf(fDark, hashOf(fLight, hashOf(fAlphaFactor))));
  }

  /// Returns this color with its alpha multiplied by `factor`.
  ThemeColor withAlphaFactor(float factor) const pure nothrow @safe @nogc {
    ThemeColor c = this;
    if (fRole == ColorRole.none) {
      // Only roles need the factor; equal pairs stay equal this way.
      c.fDark.a *= factor;
      c.fLight.a *= factor;
    } else {
      c.fAlphaFactor *= factor;
    }
    return c;
  }

  /// Returns the color to paint with `palette`.
  ColorF resolve(
    const ref ThemePalette palette
  ) const pure nothrow @safe @nogc {
    if (fRole == ColorRole.none) {
      return isLight(palette.kind) ? fLight : fDark;
    }
    ColorF c = palette.colorFromRole(fRole);
    c.a *= fAlphaFactor;
    return c;
  }

  /// True if the color is the same in all themes. False for every role.
  bool isFixed() const pure nothrow @safe @nogc {
    return fRole == ColorRole.none && fDark == fLight;
  }

  /// False if the color is fully transparent in all themes. A role counts as
  /// visible unless its alpha factor is 0.
  bool isVisible() const pure nothrow @safe @nogc {
    return fRole == ColorRole.none ? fDark.a > 0.0f || fLight.a > 0.0f
      : fAlphaFactor > 0.0f;
  }

  /// Returns the role, or `none` for literal colors.
  ColorRole getRole() const pure nothrow @safe @nogc {
    return fRole;
  }

private:
  ColorRole fRole = ColorRole.none;
  /// Literal colors; unused (initial) for a role.
  ColorF fDark;
  ColorF fLight;
  /// Alpha multiplier of a role; 1 for literal colors.
  float fAlphaFactor = 1.0f;
}

/// True for the types that color setters accept: `ColorF` and `ThemeColor`.
enum bool isThemeColorArg(C) = is(immutable C == immutable ColorF) ||
  is(immutable C == immutable ThemeColor);

/// Converts the argument of a color setter.
ThemeColor themeColorFrom(C)(in C color) if (isThemeColorArg!C) {
  static if (is(immutable C == immutable ColorF)) {
    return ThemeColor(color);
  } else {
    return color;
  }
}

/// The current theme of a `UiSystem` (`getTheme()`). Main-thread only.
final class ThemeModel : VersionedModel {
  @disable this();

  /// Starts with the `defaultThemeKind` theme and the relief look. The kind of
  /// each palette must match its parameter.
  this(
    const ref ThemePalette dark,
    const ref ThemePalette light,
    const ref ThemePalette lightContrast
  ) {
    assert(dark.kind == ThemeKind.dark, "dark must be a dark palette");
    assert(light.kind == ThemeKind.light, "light must be a light palette");
    assert(
      lightContrast.kind == ThemeKind.lightContrast,
      "lightContrast must be a high-contrast light palette"
    );
    fDark = dark;
    fLight = light;
    fLightContrast = lightContrast;
  }

  ThemeKind getKind() const nothrow @safe {
    return fKind;
  }

  /// Switches the theme; the UI repaints in the next event loop step.
  void setKind(ThemeKind kind) {
    if (kind == fKind) {
      return;
    }
    edit();
    fKind = kind;
    commit();
  }

  ControlLook getLook() const nothrow @safe {
    return fLook;
  }

  /// Switches the look of the controls; the UI repaints in the next event
  /// loop step.
  void setLook(ControlLook look) {
    if (look == fLook) {
      return;
    }
    edit();
    fLook = look;
    commit();
  }

  /// Returns the palette of the current theme.
  ref const(ThemePalette) getPalette() const return nothrow @safe {
    final switch (fKind) {
      case ThemeKind.dark:
        return fDark;
      case ThemeKind.light:
        return fLight;
      case ThemeKind.lightContrast:
        return fLightContrast;
    }
  }

  /// Returns the color to draw for `color` in the current theme.
  ColorF colorFrom(in ThemeColor color) const nothrow @safe {
    return color.resolve(getPalette());
  }

private:
  ThemeKind fKind = defaultThemeKind;
  ControlLook fLook = ControlLook.relief;
  ThemePalette fDark;
  ThemePalette fLight;
  ThemePalette fLightContrast;
}

version (unittest) {
  import yguilib.style : darkPalette, lightContrastPalette, lightPalette,
    makeThemeModel;
}

// Literal colors: construction, assignment and comparison with ColorF.
unittest {
  const red = ColorF(1, 0, 0, 1);
  const blue = ColorF(0, 0, 1, 0.5f);
  ThemeColor c = red;
  assert(c == red && red == c && c != blue && c.isFixed());
  assert(c.resolve(darkPalette) == red && c.resolve(lightPalette) == red);
  assert(ThemeColor.init == ColorF.init);

  c = ThemeColor.fromPair(red, blue);
  assert(c != red && c != blue && !c.isFixed());
  assert(c.resolve(darkPalette) == red && c.resolve(lightPalette) == blue);
  assert(c.resolve(lightContrastPalette) == blue);
  assert(ThemeColor.fromPair(red, red) == ThemeColor(red));

  c = blue;
  assert(c == blue && c.isFixed());
  assert(themeColorFrom(red) == red);
  assert(themeColorFrom(c) == c);
}

// Roles follow the palette; alpha factors.
unittest {
  auto c = ThemeColor.fromRole(ColorRole.text);
  assert(c.getRole() == ColorRole.text && !c.isFixed() && c.isVisible());
  assert(c.resolve(darkPalette) == darkPalette.colorFromRole(ColorRole.text));
  assert(
    c.resolve(lightPalette) == lightPalette.colorFromRole(ColorRole.text)
  );
  assert(c != c.resolve(darkPalette));
  assert(c != ThemeColor.fromRole(ColorRole.accent));

  const half = c.withAlphaFactor(0.5f);
  assert(half != c && half.withAlphaFactor(2.0f) == c);
  assert(half.resolve(darkPalette).a == c.resolve(darkPalette).a * 0.5f);
  assert(!c.withAlphaFactor(0.0f).isVisible());

  const lit = ThemeColor(ColorF(1, 1, 1, 0.5f)).withAlphaFactor(0.5f);
  assert(lit == ColorF(1, 1, 1, 0.25f) && lit.isFixed());
  assert(!lit.withAlphaFactor(0.0f).isVisible());

  // Assigning a literal drops the role and its factor.
  c = half;
  c = ColorF(1, 0, 0, 1);
  assert(c == ThemeColor(ColorF(1, 0, 0, 1)));
}

// Equal colors have equal hashes, different ones differ.
unittest {
  const red = ColorF(1, 0, 0, 1);
  const role = ThemeColor.fromRole(ColorRole.text);
  assert(hashOf(ThemeColor(red)) == hashOf(ThemeColor.fromPair(red, red)));
  assert(hashOf(ThemeColor(red)) != hashOf(ThemeColor(ColorF(0, 1, 0, 1))));
  assert(hashOf(role) != hashOf(ThemeColor.fromRole(ColorRole.accent)));
  assert(hashOf(role) != hashOf(role.withAlphaFactor(0.5f)));
  assert(hashOf(ThemeColor.fromPair(red, ColorF(0, 1, 0, 1))) !=
    hashOf(ThemeColor(red)));
}

// ThemeModel commits only real changes.
unittest {
  auto m = makeThemeModel();
  assert(m.getKind() == ThemeKind.lightContrast);
  assert(m.getPalette().kind == ThemeKind.lightContrast);
  const v = m.getModelVersion();
  m.setKind(ThemeKind.lightContrast);
  assert(m.getModelVersion() == v);
  m.setKind(ThemeKind.light);
  assert(m.getModelVersion() == v + 1);
  assert(m.getPalette().kind == ThemeKind.light);
  const text = ThemeColor.fromRole(ColorRole.text);
  assert(m.colorFrom(text) == text.resolve(lightPalette));

  m.setKind(ThemeKind.dark);
  assert(m.getModelVersion() == v + 2);
  assert(m.getPalette().kind == ThemeKind.dark);
  assert(m.colorFrom(text) == text.resolve(darkPalette));
  assert(m.colorFrom(text) != text.resolve(lightPalette));
}

// The look is independent of the theme and commits only real changes, too.
unittest {
  auto m = makeThemeModel();
  assert(m.getLook() == ControlLook.relief);
  const v = m.getModelVersion();
  m.setLook(ControlLook.relief);
  assert(m.getModelVersion() == v);
  m.setLook(ControlLook.flat);
  assert(m.getModelVersion() == v + 1);
  assert(m.getLook() == ControlLook.flat);
  assert(m.getKind() == ThemeKind.lightContrast);
  m.setKind(ThemeKind.light);
  assert(m.getLook() == ControlLook.flat);
}
