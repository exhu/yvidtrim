/**
 * Tests of the file dialogs (`yguilib.controls.file_dialog`) in a running
 * `UiSystemImpl` with a real temporary directory (GL).
 */
module yguilib.internal.file_dialog_test;

version (unittest):

package(yguilib):

import std.algorithm.iteration : map;
import std.algorithm.searching : canFind, endsWith, startsWith;
import std.array : array;
import std.file : exists, mkdir, rmdirRecurse, tempDir, write;
import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.dialog : activeDialog, isDialogOpen;
import yguilib.controls.file_dialog : FileDialogBuilder, FileDialogEvents,
  FileDialogMode, FileDialogResult, fileDialogWidgetViewName, FileFilter,
  FilePlace, FilePreview, FileTypeIcon, showFileDialog, videoFileIcon;
import yguilib.controls.file_dialog_controller :
  FileDialogWidgetViewController;
import yguilib.controls.internal.file_dialog_view : FileDialogEntry,
  FileDialogWidgetView;
import yguilib.controls.register : registerStandardControls;
import yguilib.controls.ui_layers : UiLayers, UiLayersBuilder;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.internal.access_key_test : letterKey;
import yguilib.internal.uisystem_impl : UiSystemImpl;
import yguilib.render.render_types : RectF;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.window : Window;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.test_fixture : calcAbsRect, fixedColorWidgets,
  verifyAllNamed;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_view : findWidgetView;

/// Records the results of the dialogs.
final class ResultRecorder : DefaultController {
  FileDialogResult[] results;

  this(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    super(ui);
    fEvents = ui.getEvents().set!FileDialogEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (fEvents.result.matches(ev)) {
      results ~= fEvents.result.payload(ev);
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

private:
  FileDialogEvents fEvents;
}

/// Records the calls.
final class RecordingPreview : FilePreview {
  string[] calls;

  override void build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    assert(parent !is null, "parent must not be null");
    calls ~= "build";
    WidgetBuilder.make(ui).parent(parent).name("previewText").text("Preview")
      .autoSize()
      .textColor(ThemeColor.fromRole(ColorRole.text))
      .build();
  }

  override void show(string path) {
    calls ~= path;
  }

  override void clear() {
    calls ~= "clear";
  }
}

/**
 * A window with one file dialog, and a directory with `alpha/inner.mkv`,
 * `beta/`, `clip.mkv` (3 bytes), `movie.mp4` (2 bytes), `notes.txt` (1 byte) and
 * `.hidden.mkv`. It is the home directory while the test runs.
 */
struct FileDialogTestBed {
  Window window;
  UiSystemImpl ui;
  UiLayers layers;
  ResultRecorder recorder;
  FileDialogWidgetViewController controller;
  Widget card;
  FileDialogEntry e;
  string root;

  @disable this();
  @disable this(this);

  this(string title) {
    import std.path : buildPath;
    import std.process : environment;
    import std.uuid : randomUUID;

    root = buildPath(tempDir(), "yguilib_filedialog_" ~ randomUUID().toString);
    mkdir(root);
    mkdir(root ~ "/alpha");
    mkdir(root ~ "/beta");
    write(root ~ "/alpha/inner.mkv", "x");
    write(root ~ "/clip.mkv", "xxx");
    write(root ~ "/movie.mp4", "xx");
    write(root ~ "/notes.txt", "x");
    write(root ~ "/.hidden.mkv", "x");

    yguilib_sdl3_init();
    window = new Window(900, 640, title);
    window.create();
    window.setDisplayScaling(1.0f);
    // Not before: the GL driver puts its cache there.
    fOldHome = environment.get("HOME");
    environment["HOME"] = root;
    ui = new UiSystemImpl(window);
    UiLayersBuilder lb;
    layers = lb.rootRect(RectF(0, 0, 900, 640)).build(ui);
    window.rootWidget = layers.root;
    recorder = new ResultRecorder(ui);
    ui.pushController(recorder);
    controller = registerStandardControls(ui).fileDialog;
    ui.runQueuedSteps();
  }

  void destroy() {
    import std.process : environment;

    if (fOldHome is null) {
      environment.remove("HOME");
    } else {
      environment["HOME"] = fOldHome;
    }
    if (exists(root)) {
      rmdirRecurse(root);
    }
    // Left open by a failed assert.
    while (window.renderer.inTarget()) {
      window.renderer.endTarget();
    }
    window.destroy();
    yguilib_sdl3_quit();
  }

  void build(FileDialogBuilder b) {
    card = b.build(ui, layers.dialogLayer);
    auto view = findWidgetView!FileDialogWidgetView(
      ui, fileDialogWidgetViewName
    );
    e = view.entryFromCard(card);
    assert(e !is null);
  }

  void buildMode(FileDialogMode mode) {
    FileDialogBuilder b;
    build(b.mode(mode).newFolderButton(true).filters(testFilters));
  }

  void show(string directory, string fileName) {
    showFileDialog(ui, card, directory, fileName);
    settle();
  }

  /// Runs the event loop until nothing is being read.
  void settle() {
    import core.thread : Thread;
    import core.time : MonoTime, msecs, seconds;

    const end = MonoTime.currTime + 10.seconds;
    ui.runQueuedSteps();
    ui.runQueuedSteps();
    while (e !is null && e.readNumber != 0) {
      assert(MonoTime.currTime < end, "the directory was not read");
      Thread.sleep(1.msecs);
      ui.runQueuedSteps();
    }
    ui.runQueuedSteps();
  }

  void sendKey(AppEvent.Kind kind, in AppEvent.KeyData k) {
    ui.sendAppEvent(AppEvent.keyEvent(kind, k));
    ui.runQueuedSteps();
  }

  void tapKey(Keycode key, Scancode code) {
    sendKey(AppEvent.Kind.keyDown, AppEvent.KeyData(0, key, code, 0, false));
    sendKey(AppEvent.Kind.keyUp, AppEvent.KeyData(0, key, code, 0, false));
    settle();
  }

  void tapLetter(char key, ushort mods) {
    sendKey(AppEvent.Kind.keyDown, letterKey(key, mods, false));
    sendKey(AppEvent.Kind.keyUp, letterKey(key, mods, false));
    settle();
  }

  void tapEnter() {
    tapKey(Keycode.return_, Scancode.return_);
  }

  void tapDown() {
    tapKey(Keycode.down, Scancode.down);
  }

  void tapEsc() {
    tapKey(Keycode.escape, Scancode.escape);
  }

  /// Focuses the text field and replaces its text without committing it.
  void fill(Widget field, string text) {
    ui.focusWidget(field);
    tapLetter('a', Keymod.lctrl);
    if (text.length == 0) {
      tapKey(Keycode.backspace, Scancode.backspace);
      return;
    }
    ui.sendAppEvent(AppEvent.textEvent(
      AppEvent.Kind.textInput, AppEvent.TextData(0, text)
    ));
    settle();
  }

  /// Presses and releases the left button; `clicks` counts them like SDL.
  void clickWidget(Widget w, ubyte clicks) {
    assert(w !is null, "w must not be null");
    const RectF r = calcAbsRect(w);
    AppEvent.MouseData m;
    m.windowId = window.id;
    m.x = r.x + r.width * 0.5f;
    m.y = r.y + r.height * 0.5f;
    ui.sendAppEvent(AppEvent.mouseEvent(AppEvent.Kind.mouseMotion, m));
    m.button = 1;
    m.clicks = clicks;
    m.down = true;
    ui.sendAppEvent(AppEvent.mouseEvent(AppEvent.Kind.mouseButtonDown, m));
    m.down = false;
    ui.sendAppEvent(AppEvent.mouseEvent(AppEvent.Kind.mouseButtonUp, m));
    settle();
  }

  void doubleClick(string label) {
    clickWidget(row(label), 1);
    // The second click hits what is there now.
    clickWidget(row(label), 2);
  }

  /// Presses the widget `<prefix><suffix>`.
  void press(string suffix) {
    clickWidget(part(suffix), 1);
  }

  /// Returns the widget named `<prefix><suffix>` of any dialog.
  Widget part(string suffix) {
    Widget w = findNamed(layers.root, "fileDialog" ~ suffix);
    assert(w !is null, suffix);
    return w;
  }

  /// Returns the row that shows `label`.
  Widget row(string label) {
    foreach (w; e.viewport.getChildren()) {
      if (w.visible && w.getChildren().length == 4 &&
          w.getChildren()[1].components.textLabel.caption == label) {
        return w;
      }
    }
    assert(false, "no row " ~ label);
  }

  const(string)[] labels() {
    return e.model.getRows().length.iotaArray
      .map!(i => e.model.entryFromRow(i).label).array;
  }

  /// Label of the selected row; null for none.
  string selected() {
    const row = e.model.getSelectedRow();
    return row.isNull ? null : e.model.entryFromRow(row.get).label;
  }

  string status() {
    return e.status.components.textLabel.caption;
  }

  /// Asserts that the dialog has closed with one result, and returns it.
  FileDialogResult takeResult() {
    assert(!isDialogOpen(ui, card), "the dialog must be closed");
    assert(recorder.results.length == 1, "there must be one result");
    const result = recorder.results[0];
    recorder.results = null;
    return result;
  }

  void verifyOpen() {
    assert(activeDialog(ui) is card, "the dialog must be on top");
    assert(recorder.results.length == 0, "there must be no result");
  }

private:
  string fOldHome;
}

const(FileFilter)[] testFilters() {
  return [
    FileFilter("Matroska", ["*.mkv"]), FileFilter("All files", ["*"])
  ];
}

size_t[] iotaArray(size_t count) {
  import std.range : iota;

  return iota(count).array;
}

/// Returns the first widget named `name` below `w`, or null.
Widget findNamed(Widget w, string name) {
  assert(w !is null, "w must not be null");
  if (w.name == name) {
    return w;
  }
  foreach (child; w.getChildren()) {
    if (Widget found = findNamed(child, name)) {
      return found;
    }
  }
  return null;
}

// Names, colors, defaults, and the columns above the rows.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_look");
  scope (exit) t.destroy();
  FileDialogBuilder b;
  t.build(b.mode(FileDialogMode.saveFile).newFolderButton(true)
    .preview(new RecordingPreview()).filters(testFilters)
    .typeIcons([FileTypeIcon([".mkv"], videoFileIcon)])
    .places([FilePlace("Videos here", t.root ~ "/alpha")]));
  t.show(t.root, null);
  verifyAllNamed(t.layers.root);
  assert(fixedColorWidgets(t.card).length == 0);
  assert(fixedColorWidgets(t.e.folderCard).length == 0);
  assert(t.part("HeaderTitle").components.textLabel.caption == "Save file");
  assert(t.part("AcceptBtn").components.textLabel.caption == "Save");
  assert(t.labels() == ["alpha", "beta", "clip.mkv"]);
  assert(t.e.places[0].name == "Home" && t.e.places[$ - 1].name ==
    "Videos here", "places of the app come last");
  assert(t.e.placeButtons[0].components.stateLook.isChecked);

  // The right edges of the columns match.
  Widget row = t.row("clip.mkv");
  assert(row.getChildren()[2].components.textLabel.caption.length != 0);
  static float right(Widget w) {
    const r = calcAbsRect(w);
    return r.x + r.width;
  }

  assert(right(row.getChildren()[2]) <= right(t.part("SortSizeBtn")));
  assert(calcAbsRect(row.getChildren()[2]).x >=
    calcAbsRect(t.part("SortSizeBtn")).x);
  assert(calcAbsRect(row.getChildren()[3]).x >=
    calcAbsRect(t.part("SortModifiedBtn")).x);
  assert(right(row.getChildren()[3]) <= right(t.part("SortModifiedBtn")));

  // The card shrinks with the window.
  assert(calcAbsRect(t.card).width <= 900 && calcAbsRect(t.card).x >= 0);
  t.press("Place" ~ lastIndexText(t.e.places.length) ~ "Btn");
  assert(t.labels() == ["inner.mkv"]);
}

string lastIndexText(size_t count) {
  import std.conv : to;

  return (count - 1).to!string;
}

// Open: a click selects, a double click enters a directory or accepts.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_open");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.openFile);
  t.show(t.root, null);
  assert(t.ui.getFocusedWidget() is t.e.list);
  t.press("AcceptBtn");
  t.verifyOpen();
  assert(t.status() == "Select a file");

  t.clickWidget(t.row("clip.mkv"), 1);
  t.verifyOpen();
  assert(t.selected() == "clip.mkv" && t.status() == "");
  assert(t.row("clip.mkv").components.stateLook.isChecked);
  t.clickWidget(t.row("alpha"), 1);
  assert(!t.row("clip.mkv").components.stateLook.isChecked);
  t.press("AcceptBtn");
  t.verifyOpen();
  assert(t.labels() == ["inner.mkv"], "accept enters a directory");
  t.press("UpBtn");
  assert(t.selected() == "alpha", "Up selects where it came from");

  t.clickWidget(t.row("clip.mkv"), 1);
  t.press("AcceptBtn");
  assert(t.takeResult() == FileDialogResult(true, t.root ~ "/clip.mkv", 0));

  t.show(t.root, null);
  assert(t.selected() is null, "shown again without the old state");
  t.clickWidget(t.row("alpha"), 1);
  t.clickWidget(t.row("alpha"), 2);
  t.verifyOpen();
  assert(t.e.model.getDirectory() == t.root ~ "/alpha");
  t.doubleClick("inner.mkv");
  assert(t.takeResult().path == t.root ~ "/alpha/inner.mkv");
}

// Select a directory: the selected one or the shown one; files are dimmed.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_directory");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.selectDirectory);
  t.show(t.root, null);
  assert(t.labels().canFind("notes.txt"), "filters are ignored");
  assert(findNamed(t.card, "fileDialogFilterBox") is null);
  t.clickWidget(t.row("clip.mkv"), 1);
  assert(t.selected() is null);
  t.press("AcceptBtn");
  assert(t.takeResult() == FileDialogResult(true, t.root, 0));

  t.show(t.root, null);
  t.clickWidget(t.row("beta"), 1);
  t.press("AcceptBtn");
  assert(t.takeResult().path == t.root ~ "/beta");

  t.show(t.root, null);
  t.tapKey(Keycode.end, Scancode.end);
  assert(t.selected() == "beta", "End is the last directory");
  t.tapEnter();
  t.verifyOpen();
  assert(t.e.model.getDirectory() == t.root ~ "/beta");
  assert(t.status() == "No matching files");
}

// Keys of the list.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_keys");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.openFile);
  t.show(t.root, null);
  long now = 0;
  t.controller.clockMs = () => now;

  t.tapEnter();
  t.verifyOpen();
  t.tapDown();
  assert(t.selected() == "alpha");
  t.tapDown();
  t.tapDown();
  t.tapDown();
  assert(t.selected() == "clip.mkv");
  t.tapKey(Keycode.home, Scancode.home);
  assert(t.selected() == "alpha");
  t.tapKey(Keycode.pagedown, Scancode.pagedown);
  assert(t.selected() == "clip.mkv");
  t.tapKey(Keycode.pageup, Scancode.pageup);
  assert(t.selected() == "alpha");

  t.tapEnter();
  assert(t.labels() == ["inner.mkv"]);
  t.tapKey(Keycode.backspace, Scancode.backspace);
  assert(t.selected() == "alpha");

  // The letters add up for a second.
  t.tapLetter('c', 0);
  assert(t.selected() == "clip.mkv");
  t.tapLetter('b', 0);
  assert(t.selected() == "clip.mkv", "nothing starts with cb");
  now += 1000;
  t.tapLetter('b', 0);
  assert(t.selected() == "beta");

  t.tapLetter('h', Keymod.lctrl);
  assert(t.labels() == ["alpha", "beta", ".hidden.mkv", "clip.mkv"]);
  assert(t.selected() == "beta" && t.e.hiddenModel.getChecked());
  t.press("HiddenBox");
  assert(t.labels() == ["alpha", "beta", "clip.mkv"]);
  assert(!t.e.hiddenModel.getChecked());

  t.ui.focusWidget(t.e.list);
  t.tapLetter('c', 0);
  now += 1000;
  t.tapLetter('c', 0);
  t.tapEnter();
  assert(t.takeResult().path == t.root ~ "/clip.mkv");
}

// The selected row is scrolled into view, and no more than needed.
unittest {
  import std.format : format;

  auto t = FileDialogTestBed("test_file_dialog_scroll");
  scope (exit) t.destroy();
  foreach (i; 0 .. 60) {
    write(t.root ~ format("/file%02d.mkv", i), "");
  }
  t.buildMode(FileDialogMode.openFile);
  t.show(t.root, "file40.mkv");
  float offset() {
    return t.e.viewport.components.virtList.getMainOffset();
  }

  void verifyVisible() {
    const area = calcAbsRect(t.e.viewport);
    const r = calcAbsRect(t.row(t.selected()));
    assert(r.y >= area.y - 1 && r.y + r.height <= area.y + area.height + 1);
  }

  assert(t.selected() == "file40.mkv", "the entry to select");
  verifyVisible();
  t.tapKey(Keycode.home, Scancode.home);
  assert(offset() == 0);
  t.tapDown();
  assert(offset() == 0);
  foreach (_; 0 .. 30) {
    t.tapDown();
    verifyVisible();
  }
  assert(offset() > 0);
  const float before = offset();
  t.tapKey(Keycode.up, Scancode.up);
  assert(offset() == before);
  t.tapKey(Keycode.end, Scancode.end);
  verifyVisible();
  t.tapKey(Keycode.pageup, Scancode.pageup);
  verifyVisible();
}

// Enter in the path field goes there and never accepts.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_path");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.selectDirectory);
  t.show(t.root, null);
  string pathText() {
    return t.e.pathField.components.textEdit.getDisplayText();
  }

  assert(pathText() == t.root);
  t.fill(t.e.pathField, t.root ~ "/alpha");
  t.tapEnter();
  t.verifyOpen();
  assert(t.e.model.getDirectory() == t.root ~ "/alpha");
  t.fill(t.e.pathField, "../beta");
  t.tapEnter();
  assert(t.e.model.getDirectory() == t.root ~ "/beta");
  assert(pathText() == t.root ~ "/beta");
  t.fill(t.e.pathField, "~/alpha");
  t.tapEnter();
  assert(t.e.model.getDirectory() == t.root ~ "/alpha");

  t.fill(t.e.pathField, t.root ~ "/nowhere");
  t.tapEnter();
  t.verifyOpen();
  assert(t.status().endsWith(t.root ~ "/nowhere"));
  assert(t.e.model.getDirectory() == t.root ~ "/alpha");
  assert(t.labels() == ["inner.mkv"], "the directory is kept");

  // Unchanged: reads the directory again.
  mkdir(t.root ~ "/alpha/new");
  t.fill(t.e.pathField, t.root ~ "/alpha");
  t.tapEnter();
  t.verifyOpen();
  assert(t.labels() == ["new", "inner.mkv"]);
  // Leaving the field without a change does nothing.
  t.clickWidget(t.row("new"), 1);
  t.ui.focusWidget(t.e.pathField);
  t.ui.focusWidget(t.e.list);
  t.settle();
  assert(t.selected() == "new");

  // The click that commits the path is not lost.
  t.fill(t.e.pathField, t.root ~ "/beta");
  t.press("AcceptBtn");
  assert(t.takeResult().path == t.root ~ "/beta");
}

// Open after typing a path only goes there.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_path_open");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.openFile);
  t.show(t.root, null);
  t.fill(t.e.pathField, "alpha");
  t.press("AcceptBtn");
  t.verifyOpen();
  assert(t.labels() == ["inner.mkv"] && t.status() == "");
}

// Clicks on the headers, and another filter.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_sort");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.openFile);
  t.show(t.root, null);
  t.tapLetter('t', Keymod.lalt);
  t.tapDown();
  t.tapEnter();
  assert(t.e.model.getFilterIndex() == 1);
  assert(t.labels() ==
    ["alpha", "beta", "clip.mkv", "movie.mp4", "notes.txt"]);
  t.press("SortSizeBtn");
  assert(t.labels()[2 .. $] == ["notes.txt", "movie.mp4", "clip.mkv"]);
  assert(t.e.sortArrows[1].visible && !t.e.sortArrows[0].visible);
  t.press("SortSizeBtn");
  assert(t.labels()[2 .. $] == ["clip.mkv", "movie.mp4", "notes.txt"]);
  t.press("SortNameBtn");
  t.press("SortNameBtn");
  assert(t.labels() ==
    ["beta", "alpha", "notes.txt", "movie.mp4", "clip.mkv"]);
  assert(t.row("notes.txt") !is null, "the rows are bound again");
  t.clickWidget(t.row("notes.txt"), 1);
  t.press("AcceptBtn");
  assert(t.takeResult() == FileDialogResult(true, t.root ~ "/notes.txt", 1));
}

// Save: suffix, refused names, and a name taken from the list.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_save");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.saveFile);
  t.show(t.root, "out.mkv");
  assert(t.ui.getFocusedWidget() is t.e.nameField);
  t.tapEnter();
  assert(t.takeResult() == FileDialogResult(true, t.root ~ "/out.mkv", 0));

  t.show(t.root, null);
  t.fill(t.e.nameField, "new");
  t.tapEnter();
  assert(t.takeResult().path == t.root ~ "/new.mkv");

  t.show(t.root, null);
  foreach (name; ["", "a/b", ".", ".."]) {
    t.fill(t.e.nameField, name);
    t.tapEnter();
    t.verifyOpen();
    assert(t.status().length != 0, name);
    assert(t.ui.getFocusedWidget() is t.e.nameField);
  }
  mkdir(t.root ~ "/dir.mkv");
  t.fill(t.e.nameField, "dir");
  t.press("AcceptBtn");
  t.verifyOpen();
  assert(t.status().startsWith("This is a directory"));

  // Without a name a selected directory is entered; the typed name is kept.
  t.fill(t.e.nameField, "");
  t.clickWidget(t.row("alpha"), 1);
  t.press("AcceptBtn");
  t.verifyOpen();
  assert(t.e.model.getDirectory() == t.root ~ "/alpha");
  t.fill(t.e.nameField, "kept");
  t.press("UpBtn");
  assert(t.e.nameText.text == "kept");
  t.press("AcceptBtn");
  assert(t.takeResult().path == t.root ~ "/kept.mkv");
}

// Replace: No goes back to the name, Yes accepts.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_replace");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.saveFile);
  t.show(t.root, null);
  t.clickWidget(t.row("clip.mkv"), 1);
  assert(t.e.nameText.text == "clip.mkv");
  t.press("AcceptBtn");
  assert(t.recorder.results.length == 0);
  assert(t.e.replaceBox !is null && activeDialog(t.ui) is t.e.replaceBox);
  t.press("ReplaceNoBtn");
  t.verifyOpen();
  assert(t.e.replaceBox is null);
  assert(t.ui.getFocusedWidget() is t.e.nameField);

  t.tapEnter();
  assert(activeDialog(t.ui) is t.e.replaceBox);
  t.tapEnter();
  t.verifyOpen();
  t.doubleClick("clip.mkv");
  assert(activeDialog(t.ui) is t.e.replaceBox);
  t.press("ReplaceYesBtn");
  assert(t.takeResult().path == t.root ~ "/clip.mkv");
}

// New folder: errors are shown in its dialog, and it is selected.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_folder");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.selectDirectory);
  t.show(t.root, null);
  t.press("NewFolderBtn");
  assert(activeDialog(t.ui) is t.e.folderCard);
  assert(t.ui.getFocusedWidget() is t.e.folderField);
  assert(t.e.folderPlace.components.textLabel.caption == "In " ~ t.root);
  assert(!t.e.folderError.visible);
  foreach (name; ["", "x/y", "alpha"]) {
    t.fill(t.e.folderField, name);
    t.tapEnter();
    assert(activeDialog(t.ui) is t.e.folderCard);
    assert(t.e.folderError.visible, name);
    assert(t.e.folderError.components.textLabel.caption.length != 0);
  }
  t.tapEsc();
  t.verifyOpen();

  t.press("NewFolderBtn");
  assert(!t.e.folderError.visible, "without the old error and name");
  assert(t.e.folderField.components.textEdit.getDisplayText() == "");
  t.fill(t.e.folderField, "gamma");
  t.press("FolderCreateBtn");
  t.verifyOpen();
  assert(exists(t.root ~ "/gamma") && t.selected() == "gamma");
  assert(t.ui.getFocusedWidget() is t.e.list);

  // Gone meanwhile: creating fails, and Up finds the nearest parent.
  t.tapEnter();
  assert(t.e.model.getDirectory() == t.root ~ "/gamma");
  rmdirRecurse(t.root ~ "/gamma");
  t.press("NewFolderBtn");
  t.fill(t.e.folderField, "sub");
  t.tapEnter();
  assert(t.e.folderError.visible);
  t.press("FolderCancelBtn");
  t.press("UpBtn");
  assert(t.e.model.getDirectory() == t.root);
  assert(t.labels().canFind("alpha"));
}

// Esc and Close cancel; a result that comes later changes nothing.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_cancel");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.openFile);
  foreach (way; 0 .. 3) {
    t.show(t.root, null);
    if (way == 0) {
      t.tapEsc();
    } else {
      t.press(way == 1 ? "CloseBtn" : "CancelBtn");
    }
    assert(t.takeResult() == FileDialogResult(false, null, 0));
  }

  // Only the last of two reads counts.
  showFileDialog(t.ui, t.card, t.root ~ "/alpha", null);
  showFileDialog(t.ui, t.card, t.root ~ "/beta", null);
  t.settle();
  waitForReads(t);
  assert(t.e.model.getDirectory() == t.root ~ "/beta");

  // Closed or released while reading.
  showFileDialog(t.ui, t.card, t.root, null);
  t.tapEsc();
  waitForReads(t);
  assert(!t.takeResult().accepted);
  assert(t.e.model.getDirectory().length == 0);
  showFileDialog(t.ui, t.card, t.root, null);
  t.ui.releaseWidget(t.card);
  t.e = null;
  waitForReads(t);
  assert(findNamed(t.layers.root, "fileDialogFolderCard") is null);
  assert(t.recorder.results.length == 0);
}

// A name that is not UTF-8 is shown as a label, and keeps its bytes.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_bytes");
  scope (exit) t.destroy();
  mkdir(t.root ~ "/d\xff");
  write(t.root ~ "/d\xff/a\xff.mkv", "");
  t.buildMode(FileDialogMode.saveFile);
  t.show(t.root, null);
  t.doubleClick("d\uFFFD");
  assert(t.e.model.getDirectory() == t.root ~ "/d\xff");
  // The label in the unchanged path field stands for the real directory.
  t.fill(t.e.pathField, t.root ~ "/d\uFFFD");
  t.tapEnter();
  assert(t.e.model.getDirectory() == t.root ~ "/d\xff" && t.status() == "");
  t.clickWidget(t.row("a\uFFFD.mkv"), 1);
  t.press("AcceptBtn");
  t.press("ReplaceYesBtn");
  assert(t.takeResult().path == t.root ~ "/d\xff/a\xff.mkv");
}

/// Gives late reads the time to arrive.
void waitForReads(ref FileDialogTestBed t) {
  import core.thread : Thread;
  import core.time : msecs;

  foreach (_; 0 .. 10) {
    Thread.sleep(5.msecs);
    t.ui.runQueuedSteps();
  }
}

// Without a usable directory Home is shown.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_fallback");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.openFile);
  foreach (directory; [null, "relative", t.root ~ "/nowhere"]) {
    t.show(directory, null);
    assert(t.e.model.getDirectory() == t.root);
    assert(t.status() == "");
  }
}

// Alt+letter works for the buttons and the fields.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_access_keys");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.saveFile);
  t.show(t.root ~ "/alpha", null);
  t.tapLetter('l', Keymod.lalt);
  assert(t.ui.getFocusedWidget() is t.e.pathField);
  t.tapLetter('n', Keymod.lalt);
  assert(t.ui.getFocusedWidget() is t.e.nameField);
  t.tapLetter('u', Keymod.lalt);
  assert(t.e.model.getDirectory() == t.root);
  t.tapLetter('h', Keymod.lalt);
  assert(t.e.model.getShowHidden());
  t.fill(t.e.nameField, "typed");
  t.tapLetter('s', Keymod.lalt);
  assert(t.takeResult().path == t.root ~ "/typed.mkv");
}

// The preview follows the selected file and is cleared at the end.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_preview");
  scope (exit) t.destroy();
  auto preview = new RecordingPreview();
  FileDialogBuilder b;
  t.build(b.preview(preview));
  assert(preview.calls == ["build"]);
  t.show(t.root, null);
  assert(preview.calls == ["build"]);
  preview.calls = null;
  t.clickWidget(t.row("clip.mkv"), 1);
  t.clickWidget(t.row("clip.mkv"), 1);
  t.clickWidget(t.row("alpha"), 1);
  t.clickWidget(t.row("movie.mp4"), 1);
  t.tapEsc();
  assert(preview.calls == [
    t.root ~ "/clip.mkv", "clear", t.root ~ "/movie.mp4", "clear"
  ]);
}

// In a small window the card is smaller and has no preview.
unittest {
  auto t = FileDialogTestBed("test_file_dialog_small");
  scope (exit) t.destroy();
  FileDialogBuilder b;
  t.build(b.preview(new RecordingPreview()));
  t.show(t.root, null);
  assert(t.e.previewPane.visible);
  t.tapEsc();
  t.window.resize(620, 420);
  t.layers.root.rect = RectF(0, 0, 620, 420);
  t.show(t.root, "clip.mkv");
  const r = calcAbsRect(t.card);
  assert(r.x >= 0 && r.x + r.width <= 620);
  assert(r.y >= 0 && r.y + r.height <= 420);
  assert(!t.e.previewPane.visible);
  assert(calcAbsRect(t.row("clip.mkv").getChildren()[1]).width > 50);
}

// Single-click open mode enters directories, opens files, ignores a rapid
// second click, and switches dynamically at runtime.
unittest {
  import yguilib.settings : MouseOpenAction;

  auto t = FileDialogTestBed("test_file_dialog_single_click");
  scope (exit) t.destroy();
  assert(t.ui.getSettings().getMouseOpenAction() ==
    MouseOpenAction.doubleClick);
  t.buildMode(FileDialogMode.openFile);
  t.show(t.root, null);

  // Default double-click mode only selects on a single click.
  t.clickWidget(t.row("alpha"), 1);
  assert(t.e.model.getDirectory() == t.root);
  assert(t.selected() == "alpha");

  // Switching to single-click takes effect immediately on the open dialog.
  t.ui.getSettings().setMouseOpenAction(MouseOpenAction.singleClick);
  t.clickWidget(t.row("alpha"), 1);
  assert(t.e.model.getDirectory() == t.root ~ "/alpha");

  // A rapid second click (clicks == 2) is ignored in single-click mode.
  t.clickWidget(t.row("inner.mkv"), 2);
  assert(isDialogOpen(t.ui, t.card));
  assert(t.e.model.getDirectory() == t.root ~ "/alpha");

  // Single-clicking a file accepts and closes the dialog.
  t.clickWidget(t.row("inner.mkv"), 1);
  const res = t.takeResult();
  assert(res.accepted && res.path == t.root ~ "/alpha/inner.mkv");

  // Save mode: single-clicking an existing file asks before replacing.
  t.ui.releaseWidget(t.card);
  t.buildMode(FileDialogMode.saveFile);
  t.show(t.root, null);
  t.clickWidget(t.row("clip.mkv"), 1);
  assert(t.e.replaceBox !is null);
  t.press("ReplaceNoBtn");
  assert(t.e.replaceBox is null);
  t.press("CancelBtn");
  assert(!t.takeResult().accepted);

  // Select-directory mode: single-clicking enters folders; files stay disabled.
  t.ui.releaseWidget(t.card);
  t.buildMode(FileDialogMode.selectDirectory);
  t.show(t.root, null);
  t.clickWidget(t.row("clip.mkv"), 1);
  assert(t.e.model.getDirectory() == t.root);
  t.clickWidget(t.row("alpha"), 1);
  assert(t.e.model.getDirectory() == t.root ~ "/alpha");
}

// Double-click open mode updates row selection visuals right after a single
// click without requiring any mouse movement afterward, and on keyboard moves.
unittest {
  import yguilib.controls.internal.file_dialog_view : look;

  auto t = FileDialogTestBed("test_file_dialog_select_visual");
  scope (exit) t.destroy();
  t.buildMode(FileDialogMode.openFile);
  t.show(t.root, null);

  long fakeNowNs = 1_000_000_000L;
  t.ui.timerClock(() => fakeNowNs);

  void advanceFrames() {
    foreach (_; 0 .. 30) {
      if (t.ui.getNextWaitTimeoutMs() < 0) {
        break;
      }
      fakeNowNs += 20_000_000L;
      t.ui.runQueuedSteps();
    }
    assert(t.ui.getNextWaitTimeoutMs() < 0);
  }

  AppEvent.MouseData moveToRow(Widget w) {
    const RectF r = calcAbsRect(w);
    AppEvent.MouseData m;
    m.windowId = t.window.id;
    m.x = r.x + r.width * 0.5f;
    m.y = r.y + r.height * 0.5f;
    t.ui.sendAppEvent(AppEvent.mouseEvent(AppEvent.Kind.mouseMotion, m));
    t.ui.runQueuedSteps();
    advanceFrames();
    return m;
  }

  void singleClickWithoutMove(AppEvent.MouseData m) {
    m.button = 1;
    m.clicks = 1;
    m.down = true;
    t.ui.sendAppEvent(AppEvent.mouseEvent(AppEvent.Kind.mouseButtonDown, m));
    t.ui.runQueuedSteps();
    m.down = false;
    t.ui.sendAppEvent(AppEvent.mouseEvent(AppEvent.Kind.mouseButtonUp, m));
    t.ui.runQueuedSteps();
  }

  const rowStyle = look.rowStyle();

  // Hover then single-click "alpha" without moving the mouse afterward.
  Widget alpha = t.row("alpha");
  const mAlpha = moveToRow(alpha);
  assert(alpha.components.background.color == rowStyle.hovered.bg);
  singleClickWithoutMove(mAlpha);
  advanceFrames();
  assert(t.selected() == "alpha");
  assert(alpha.components.background.color == rowStyle.checked.bg);

  // Move to "clip.mkv", click without moving afterward: "alpha" clears at once
  // and "clip.mkv" settles to checked.
  Widget clip = t.row("clip.mkv");
  const mClip = moveToRow(clip);
  assert(clip.components.background.color == rowStyle.hovered.bg);
  singleClickWithoutMove(mClip);
  assert(alpha.components.background.color == rowStyle.normal.bg);
  advanceFrames();
  assert(t.selected() == "clip.mkv");
  assert(clip.components.background.color == rowStyle.checked.bg);

  // Non-scrolling keyboard navigation updates selection visuals immediately
  // (the previously selected row is still under the pointer, so it hovers).
  t.tapKey(Keycode.up, Scancode.up);
  assert(t.selected() == "beta");
  assert(t.row("beta").components.background.color == rowStyle.checked.bg);
  advanceFrames();
  assert(clip.components.background.color == rowStyle.hovered.bg);
}
