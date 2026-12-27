module yguilib.window;

import std.functional : toDelegate;
import std.math : isFinite;

import glad2.gles2;
import yguilib.clibs.sdl3;
import yguilib.events.app_event : AppEvent;
import yguilib.model : VersionedModel;
import yguilib.render.internal.system_fonts : systemFontFromCodePoint;
import yguilib.render.renderer : Renderer;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;

/// Standard OS mouse cursor shapes.
enum SystemCursor {
  default_,
  nwseResize,
}

/// Snapshot of main window dimensions, scaling factors, and fullscreen state.
struct WindowMetricsSnapshot {
  int width = 0;
  int height = 0;
  int pixelWidth = 0;
  int pixelHeight = 0;
  float pixelScaling = 1.0f;
  float displayScaling = 1.0f;
  float unitsScaling = 1.0f;
  bool fullscreen = false;
}

/**
 * System-owned `VersionedModel` tracking main window size, scaling factors,
 * and fullscreen state. Main-thread only.
 */
final class WindowMetricsModel : VersionedModel {
  /// Returns logical viewport width.
  int getWidth() const nothrow @safe @nogc {
    return fSnap.width;
  }

  /// Returns logical viewport height.
  int getHeight() const nothrow @safe @nogc {
    return fSnap.height;
  }

  /// Returns physical pixel width.
  int getPixelWidth() const nothrow @safe @nogc {
    return fSnap.pixelWidth;
  }

  /// Returns physical pixel height.
  int getPixelHeight() const nothrow @safe @nogc {
    return fSnap.pixelHeight;
  }

  /// Returns physical pixels per logical unit.
  float getPixelScaling() const nothrow @safe @nogc {
    return fSnap.pixelScaling;
  }

  /// Returns display scaling factor.
  float getDisplayScaling() const nothrow @safe @nogc {
    return fSnap.displayScaling;
  }

  /// Returns user units scaling factor.
  float getUnitsScaling() const nothrow @safe @nogc {
    return fSnap.unitsScaling;
  }

  /// Returns true when the window is fullscreen.
  bool isFullscreen() const nothrow @safe @nogc {
    return fSnap.fullscreen;
  }

package(yguilib):
  /// Sets initial metrics during `UiSystemImpl` construction without marking
  /// the store slot dirty.
  void setInitial(in WindowMetricsSnapshot snap) {
    fSnap = snap;
  }

  /// Updates stored metrics and commits only when a field changes.
  void sync(in WindowMetricsSnapshot snap) {
    if (fSnap == snap) {
      return;
    }
    edit();
    fSnap = snap;
    commit();
  }

private:
  WindowMetricsSnapshot fSnap;
}

// TODO support minimum width and height based on view's Size component.
class Window {
  this(int width, int height, string title) {
    assert(width > 0 && height > 0, "window dimensions must be > 0");
    this.width = width;
    this.height = height;
    this.pixelWidth = width;
    this.pixelHeight = height;
    this.fTitle = title;
  }

  float getDefaultScaling() const {
    if (handle !is null) {
      float scale = yguilib_sdl3_get_window_display_scale(handle);
      if (scale > 0.0f) {
        return scale;
      }
    }
    return 1.0f;
  }

  /**
   * Sets the additional scaling factor above displayScaling (e.g. to support
   * zooming in/out UI for user preferences). Defaults to 1.0.
   */
  void setUnitsScaling(float scaling) {
    assert(
      scaling > 0.0f && isFinite(scaling),
      "scaling must be finite and > 0"
    );
    fUnitsScaling = scaling;
    if (renderer !is null) {
      renderer.setUnitsScaling(scaling);
      this.width = renderer.getViewportWidth();
      this.height = renderer.getViewportHeight();
      updateViewRect();
    }
  }

  /**
   * Gets the additional scaling factor above displayScaling (defaults to 1.0).
   */
  float getUnitsScaling() const {
    if (renderer !is null) {
      return renderer.getUnitsScaling();
    }
    return fUnitsScaling;
  }

  float getDisplayScaling() const {
    if (renderer !is null) {
      return renderer.getDisplayScaling();
    }
    return getDefaultScaling();
  }

  /// Physical pixels per logical unit (display and units scaling); 1.0
  /// before the renderer exists.
  float getPixelScaling() const {
    return renderer !is null ? renderer.getTotalScaling() : 1.0f;
  }

  /**
   * Window coordinates (the unit of SDL input and text input areas) per
   * logical unit; 1.0 before the window exists.
   */
  float getPointsPerUnit() const {
    if (renderer is null || handle is null) {
      return 1.0f;
    }
    const float density = yguilib_sdl3_get_window_pixel_density(handle);
    return renderer.getTotalScaling() / (density > 0.0f ? density : 1.0f);
  }

  void resize(int newWidth, int newHeight) {
    assert(newWidth > 0 && newHeight > 0, "window dimensions must be > 0");
    if (handle !is null) {
      yguilib_sdl3_set_window_size(handle, newWidth, newHeight);
      int pw = newWidth;
      int ph = newHeight;
      yguilib_sdl3_get_window_size_in_pixels(handle, &pw, &ph);
      onResize(pw, ph);
    } else {
      onResize(newWidth, newHeight);
    }
  }

  /// The view widget must have a non-null View component.
  Widget rootWidget;

  string getTitle() const {
    return fTitle;
  }

  /// Updates the window title.
  void setTitle(string title) {
    import std.string : toStringz;

    fTitle = title;
    if (handle !is null) {
      yguilib_sdl3_set_window_title(handle, title.toStringz);
    }
  }

  /// Returns whether the window is in fullscreen mode.
  bool isFullscreen() const {
    return fFullscreen;
  }

  /// Sets whether the window is in fullscreen mode.
  void setFullscreen(bool enabled) {
    fFullscreen = enabled;
    if (handle !is null) {
      yguilib_sdl3_set_window_fullscreen(handle, enabled ? 1 : 0);
    }
  }

package(yguilib):
  /**
   * Requests a PNG screenshot of the next rendered frame, saved to `path`
   * on the main thread after rendering and before the buffer swap. A newer
   * request replaces a pending one; an empty `path` cancels it. This does
   * not trigger a render by itself (see `UiSystem.requestScreenshot`).
   */
  void requestScreenshot(string path) {
    import std.logger : tracef;

    tracef("Window.requestScreenshot(%s)", path);
    fPendingScreenshotPath = path;
  }

  /// True when a screenshot request is waiting for the next frame.
  bool hasPendingScreenshot() const {
    return fPendingScreenshotPath.length > 0;
  }

  /// Returns the pending screenshot path (empty if none) and clears it.
  string takePendingScreenshotPath() {
    const string path = fPendingScreenshotPath;
    fPendingScreenshotPath = null;
    return path;
  }

  /// Sets the color a new window shows until the first frame, normally the
  /// window background of the theme. Frames are not cleared: the widgets must
  /// cover the window.
  void setClearColor(ColorF color) {
    fClearColor = color;
    if (renderer !is null) {
      renderer.clearColor(color);
    }
  }

  /// Returns the color set by `setClearColor`.
  ColorF getClearColor() const {
    return fClearColor;
  }

  void swapBuffers() {
    if (renderer !is null) {
      renderer.flush();
    }
    if (handle !is null) {
      yguilib_sdl3_gl_swap_window(handle);
    }
  }

  /// Refresh rate in Hz of the display showing the window; 0 if unknown.
  float getRefreshHz() const {
    return yguilib_sdl3_get_window_refresh_rate(handle);
  }

  /// True if the user can see the window (not minimized or fully covered).
  bool isShown() const {
    return yguilib_sdl3_is_window_shown(handle) != 0;
  }

  /// True if `swapBuffers` waits for the display.
  bool isVsyncOn() const {
    return fVsyncOn;
  }

  void create() {
    if (handle !is null) {
      return;
    }
    scope (failure) destroy();
    import std.string : toStringz;

    handle = yguilib_sdl3_create_window(fTitle.toStringz, width, height);
    if (handle is null) {
      throw new Exception("Failed to create SDL window: " ~ fTitle);
    }
    glContext = yguilib_sdl3_gl_create_context(handle);
    if (glContext is null) {
      throw new Exception(
        "Failed to create OpenGL ES 3.0 context for window: " ~ getTitle()
      );
    }
    // queried after the context: a no-MSAA fallback may recreate the window
    id = yguilib_sdl3_get_window_id(handle);
    if (fFullscreen) {
      yguilib_sdl3_set_window_fullscreen(handle, 1);
    }
    makeCurrent();
    enableVsync();
    if (!gladLoadGLES2(&yguilib_sdl3_gl_get_proc_address)) {
      throw new Exception(
        "Failed to load OpenGL ES functions via glad for window: " ~ getTitle()
      );
    }
    clearWithColor(fClearColor);
    swapBuffers();

    int pw = width;
    int ph = height;
    yguilib_sdl3_get_window_size_in_pixels(handle, &pw, &ph);
    pixelWidth = pw;
    pixelHeight = ph;

    float defaultScale = getDefaultScaling();
    renderer = new Renderer(pw, ph, defaultScale);
    version (unittest) {
      // Tests must not depend on the installed fonts.
    } else {
      renderer.setFallbackFinder(toDelegate(&systemFontFromCodePoint));
    }
    if (fUnitsScaling != 1.0f) {
      renderer.setUnitsScaling(fUnitsScaling);
    }
    this.width = renderer.getViewportWidth();
    this.height = renderer.getViewportHeight();
    updateViewRect();
  }

  void destroy() {
    if (renderer !is null) {
      renderer.destroy();
      renderer = null;
    }
    if (glContext !is null) {
      yguilib_sdl3_gl_destroy_context(glContext);
      glContext = null;
    }
    if (handle !is null) {
      yguilib_sdl3_destroy_window(handle);
      handle = null;
    }
    id = 0;
  }

  void handleWindowEvent(in AppEvent event) {
    if (event.getKind() == AppEvent.Kind.windowResized) {
      if (event.getWindow().scale > 0.0f &&
          event.getWindow().scale != getDisplayScaling()) {
        onDisplayScaleChanged(event.getWindow().scale);
      }
      onResize(event.getWindow().width, event.getWindow().height);
    } else if (event.getKind() == AppEvent.Kind.windowExposed) {
      if (event.getWindow().width > 0 && event.getWindow().height > 0 &&
        (event.getWindow().width != pixelWidth ||
          event.getWindow().height != pixelHeight)) {
        onResize(event.getWindow().width, event.getWindow().height);
      }
    } else if (event.getKind() == AppEvent.Kind.windowDisplayScaleChanged) {
      onDisplayScaleChanged(event.getWindow().scale);
      if (event.getWindow().width > 0 && event.getWindow().height > 0) {
        onResize(event.getWindow().width, event.getWindow().height);
      }
    } else if (event.getKind() == AppEvent.Kind.windowEnterFullscreen ||
        event.getKind() == AppEvent.Kind.windowLeaveFullscreen) {
      fFullscreen = (event.getKind() == AppEvent.Kind.windowEnterFullscreen);
      if (event.getWindow().width > 0 && event.getWindow().height > 0 &&
          (event.getWindow().width != pixelWidth ||
            event.getWindow().height != pixelHeight)) {
        onResize(event.getWindow().width, event.getWindow().height);
      }
    }
  }

  void startTextInput() {
    if (handle !is null) {
      yguilib_sdl3_start_text_input(handle);
    }
  }

  /// Puts UTF-8 text on the system clipboard. Logs a warning on failure.
  void setClipboardText(string text) {
    import std.logger : warningf;
    import std.string : toStringz;

    if (yguilib_sdl3_set_clipboard_text(toStringz(text)) != 0) {
      warningf("clipboardText: SDL failed (%s bytes)", text.length);
    }
  }

  /// Returns clipboard text, or null when empty or not text.
  string getClipboardText() {
    import std.string : fromStringz;

    char* p = yguilib_sdl3_get_clipboard_text();
    if (p is null) {
      return null;
    }
    scope (exit) {
      yguilib_sdl3_free(p);
    }
    return fromStringz(p).idup;
  }

  void stopTextInput() {
    if (handle !is null) {
      yguilib_sdl3_stop_text_input(handle);
    }
  }

  /// Places the IME area; all values are in logical units.
  void updateTextInputArea(int x, int y, int w, int h, int cursor) {
    if (handle !is null) {
      const float k = getPointsPerUnit();
      yguilib_sdl3_Rect rect = yguilib_sdl3_Rect(
        cast(int)(x * k), cast(int)(y * k),
        cast(int)(w * k), cast(int)(h * k)
      );
      yguilib_sdl3_set_text_input_area(handle, &rect, cast(int)(cursor * k));
    }
  }

  void clearTextInputArea() {
    if (handle !is null) {
      yguilib_sdl3_set_text_input_area(handle, null, 0);
    }
  }

  void setDisplayScaling(float scaling) {
    assert(
      scaling > 0.0f && isFinite(scaling),
      "scaling must be finite and > 0"
    );
    onDisplayScaleChanged(scaling);
  }

  /// Sets the OS mouse cursor shape, skipping redundant calls.
  void setSystemCursor(SystemCursor cursor) {
    if (cursor == fCurrentCursor) {
      return;
    }
    fCurrentCursor = cursor;
    if (handle is null) {
      return;
    }
    const yguilib_sdl3_SystemCursor sdlCursor =
      cursor == SystemCursor.nwseResize
      ? yguilib_sdl3_SystemCursor.nwseResize
      : yguilib_sdl3_SystemCursor.default_;
    yguilib_sdl3_set_system_cursor(sdlCursor);
  }

  /// Returns the last system cursor requested on this window.
  SystemCursor getSystemCursor() const nothrow @safe @nogc {
    return fCurrentCursor;
  }

  /// Returns the current dimensions, scaling factors, and fullscreen state.
  WindowMetricsSnapshot getMetricsSnapshot() const {
    return WindowMetricsSnapshot(
      width,
      height,
      pixelWidth,
      pixelHeight,
      getPixelScaling(),
      getDisplayScaling(),
      getUnitsScaling(),
      fFullscreen
    );
  }

  Renderer renderer;
  uint id;
  int width;
  int height;

private:
  void clearWithColor(ColorF color) {
    if (handle !is null && glContext !is null) {
      if (renderer !is null) {
        renderer.flush();
        // the renderer tracks the clear color (see Renderer.clearColor)
        renderer.clearColor(color);
      } else {
        glClearColor(color.r, color.g, color.b, color.a);
      }
      glClear(GL_COLOR_BUFFER_BIT);
    }
  }

  void updateViewRect() {
    if (rootWidget !is null && renderer !is null) {
      const RectF newRect = RectF(
        0,
        0,
        renderer.getLogicWidth(),
        renderer.getLogicHeight()
      );
      if (rootWidget.rect != newRect) {
        rootWidget.rect = newRect;
        rootWidget.update(WidgetUpdateScope.all);
      }
    }
  }

  void onResize(int newPixelWidth, int newPixelHeight) {
    this.pixelWidth = newPixelWidth;
    this.pixelHeight = newPixelHeight;
    if (renderer !is null) {
      renderer.viewport(newPixelWidth, newPixelHeight);
      this.width = renderer.getViewportWidth();
      this.height = renderer.getViewportHeight();
    } else {
      this.width = newPixelWidth;
      this.height = newPixelHeight;
    }
    updateViewRect();
  }

  void enableVsync() {
    import std.logger : tracef;

    fVsyncOn = yguilib_sdl3_gl_set_swap_interval(1) == 0;
    tracef("Window: vsync %s, display %s Hz", fVsyncOn ? "on" : "off",
      getRefreshHz());
  }

  void makeCurrent() {
    if (handle !is null && glContext !is null) {
      yguilib_sdl3_gl_make_current(handle, glContext);
    }
  }

  void onDisplayScaleChanged(float newScale) {
    if (!(newScale > 0.0f && isFinite(newScale))) {
      return;
    }
    if (renderer !is null) {
      renderer.setDisplayScaling(newScale);
      this.width = renderer.getViewportWidth();
      this.height = renderer.getViewportHeight();
      updateViewRect();
    }
  }


  int pixelWidth;
  int pixelHeight;
  float fUnitsScaling = 1.0f;
  bool fFullscreen = false;
  bool fVsyncOn = false;
  ColorF fClearColor;
  string fTitle;
  string fPendingScreenshotPath;
  SystemCursor fCurrentCursor = SystemCursor.default_;

  yguilib_sdl3_Window* handle;
  yguilib_sdl3_GLContext* glContext;
}

unittest {
  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto window = new Window(320, 240, "test_gl_window");
  assert(window.width == 320);
  assert(window.height == 240);
  assert(window.getTitle() == "test_gl_window");
  assert(window.handle is null);

  window.create();
  scope(exit) window.destroy();

  assert(window.handle !is null);
  assert(window.glContext !is null);
  assert(window.id > 0);
  assert(window.renderer !is null);
  assert(window.renderer.getViewportWidth() == 320);
  assert(window.renderer.getViewportHeight() == 240);

  window.startTextInput();
  window.updateTextInputArea(10, 10, 100, 20, 2);
  window.clearTextInputArea();
  window.stopTextInput();

  const float scale = window.getDisplayScaling();
  window.onResize(640, 480);
  assert(window.width == cast(int)(640.0f / scale));
  assert(window.height == cast(int)(480.0f / scale));
  assert(window.renderer.getViewportWidth() == window.width);
  assert(window.renderer.getViewportHeight() == window.height);

  window.makeCurrent();
  window.swapBuffers();

  assert(window.getDefaultScaling() >= 1.0f);
  assert(window.getUnitsScaling() == 1.0f);

  window.setUnitsScaling(2.0f);
  assert(window.getUnitsScaling() == 2.0f);
  assert(window.width == cast(int)(640.0f / (scale * 2.0f)));
  assert(window.height == cast(int)(480.0f / (scale * 2.0f)));
  const float density = yguilib_sdl3_get_window_pixel_density(window.handle);
  assert(window.getPointsPerUnit() == scale * 2.0f / density);

  window.onDisplayScaleChanged(1.5f);
  // Custom scaling was set to 2.0f, so it retains custom scaling
  assert(window.getUnitsScaling() == 2.0f);
  assert(window.getDisplayScaling() == 1.5f);
  assert(window.width == cast(int)(640.0f / (1.5f * 2.0f)));
  assert(window.height == cast(int)(480.0f / (1.5f * 2.0f)));

  // Screenshot request/take/cancel lifecycle.
  assert(!window.hasPendingScreenshot());
  window.requestScreenshot("/tmp/test.png");
  assert(window.hasPendingScreenshot());
  assert(window.takePendingScreenshotPath() == "/tmp/test.png");
  assert(!window.hasPendingScreenshot());
  assert(window.takePendingScreenshotPath() is null);

  // updateViewRect() updates rootWidget.rect when attached.
  auto root = new Widget(1);
  window.rootWidget = root;
  window.resize(400, 300);
  assert(root.rect.width == window.renderer.getLogicWidth());
  assert(root.rect.height == window.renderer.getLogicHeight());

  // handleWindowEvent covers windowResized, windowExposed, and scale change.
  window.handleWindowEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowResized,
    AppEvent.WindowData(window.id, 800, 600, 2.0f)
  ));
  assert(window.getDisplayScaling() == 2.0f);
  assert(window.pixelWidth == 800);
  assert(window.pixelHeight == 600);

  window.handleWindowEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowExposed,
    AppEvent.WindowData(window.id, 900, 700, 0.0f)
  ));
  assert(window.pixelWidth == 900);
  assert(window.pixelHeight == 700);

  window.handleWindowEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowDisplayScaleChanged,
    AppEvent.WindowData(window.id, 900, 700, 1.0f)
  ));
  assert(window.getDisplayScaling() == 1.0f);

  // Fullscreen state updates via isFullscreen() and window fullscreen events.
  assert(!window.isFullscreen());
  window.setFullscreen(true);
  assert(window.isFullscreen());
  window.setFullscreen(false);
  assert(!window.isFullscreen());

  window.handleWindowEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowEnterFullscreen,
    AppEvent.WindowData(window.id, 1280, 720, 1.0f)
  ));
  assert(window.isFullscreen());
  assert(window.pixelWidth == 1280);
  assert(window.pixelHeight == 720);

  window.handleWindowEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowLeaveFullscreen,
    AppEvent.WindowData(window.id, 800, 600, 1.0f)
  ));
  assert(!window.isFullscreen());
  assert(window.pixelWidth == 800);
  assert(window.pixelHeight == 600);

  auto preFsWin = new Window(320, 240, "pre_fs_window");
  preFsWin.setFullscreen(true);
  assert(preFsWin.isFullscreen());
  preFsWin.create();
  scope(exit) preFsWin.destroy();
  assert(preFsWin.isFullscreen());

  // Invalid dimensions and scaling are rejected by assertions.
  import core.exception : AssertError;
  import std.exception : assertThrown;

  assertThrown!AssertError(new Window(0, 100, "bad"));
  assertThrown!AssertError(new Window(100, -5, "bad"));
  assertThrown!AssertError(window.resize(0, 100));
  assertThrown!AssertError(window.setUnitsScaling(0.0f));
  assertThrown!AssertError(window.setUnitsScaling(float.nan));
}

// WindowMetricsModel no-op skip on unchanged sync and version bump on changes.
unittest {
  auto model = new WindowMetricsModel();
  const auto v0 = model.getModelVersion();

  // Default snapshot matches initial state, so sync skips commit.
  model.sync(WindowMetricsSnapshot());
  assert(model.getModelVersion() == v0);

  // Size change bumps version.
  const auto s1 = WindowMetricsSnapshot(
    800, 600, 1600, 1200, 2.0f, 2.0f, 1.0f, false
  );
  model.sync(s1);
  const auto v1 = model.getModelVersion();
  assert(v1 > v0);
  assert(model.getWidth() == 800);
  assert(model.getHeight() == 600);
  assert(model.getPixelWidth() == 1600);
  assert(model.getPixelHeight() == 1200);
  assert(model.getPixelScaling() == 2.0f);
  assert(model.getDisplayScaling() == 2.0f);
  assert(model.getUnitsScaling() == 1.0f);
  assert(!model.isFullscreen());

  // Identical sync skips edit()/commit().
  model.sync(s1);
  assert(model.getModelVersion() == v1);

  // Scale change bumps version.
  const auto s2 = WindowMetricsSnapshot(
    800, 600, 1600, 1200, 2.5f, 2.0f, 1.25f, false
  );
  model.sync(s2);
  const auto v2 = model.getModelVersion();
  assert(v2 > v1);
  assert(model.getPixelScaling() == 2.5f);
  assert(model.getUnitsScaling() == 1.25f);

  // Fullscreen change bumps version.
  const auto s3 = WindowMetricsSnapshot(
    800, 600, 1600, 1200, 2.5f, 2.0f, 1.25f, true
  );
  model.sync(s3);
  assert(model.getModelVersion() > v2);
  assert(model.isFullscreen());
}
