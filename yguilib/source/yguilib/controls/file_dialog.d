/**
 * file_dialog.d - Dialogs that open a file, save a file or select a directory:
 * `FileDialogBuilder` and `showFileDialog`.
 *
 *     card     ViewComponent, ViewArguments, KeyEvents
 *      |- header   title, Close button
 *      |- path row   Up, path field, New folder (optional)
 *      |- body     places | column headers and list | preview (optional)
 *      |- name row   name field (save), file types (not for directories)
 *      `- footer   Show hidden, status text, Cancel, accept button
 *
 * `build` returns a hidden card for `showFileDialog`; it can be shown again.
 * It ends in one `FileDialogEvents.result` view event sent from the card, after
 * the dialog is closed. Directories are read on a background thread; checking
 * for an existing file and creating a folder are done on the main thread.
 *
 * The controls and nested dialogs need the other standard controls, so call
 * `registerStandardControls`, and create the dialog and popup menu layers
 * (`createUiLayers`) before building.
 */
module yguilib.controls.file_dialog;

import yguilib.controls.file_dialog_controller :
  FileDialogWidgetViewController;
import yguilib.controls.internal.common : EventChoice, orDefault,
  registerWidgetViewPair;
import yguilib.controls.internal.composite_view : findBuilderView;
import yguilib.controls.internal.file_dialog_view : buildFileDialogTree,
  FileDialogSpec, FileDialogWidgetView;
import yguilib.controls.internal.file_icons : fileGlyph, folderGlyph,
  videoFileGlyph;
import yguilib.events.event_id : EventId;
import yguilib.events.payload : ViewEventDef;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.icon_comp : VectorIcon;
import yguilib.widgets.widget : Widget;

/// Registered name of the view of the file dialogs in `UiRegistry`.
enum fileDialogWidgetViewName = "FileDialogWidgetView";

/// Built-in icons for `FileTypeIcon`; the first two are the default ones of
/// directories and files.
enum folderIcon = folderGlyph;
enum fileIcon = fileGlyph; /// ditto
enum videoFileIcon = videoFileGlyph; /// ditto

/// What a file dialog asks for.
enum FileDialogMode {
  /// An existing file.
  openFile,
  /// A file to write, with a name typed by the user.
  saveFile,
  /// A directory. Files are listed but cannot be selected.
  selectDirectory,
}

/// A choice of file types: files matching any of `patterns` are listed.
struct FileFilter {
  /// What the files are, e.g. `Video containers`.
  string name;
  /// Globs (`std.path.globMatch`) for the whole file name, ignoring case, e.g.
  /// `*.mov`. Empty matches every file.
  const(string)[] patterns;

  /// Returns the name and the patterns:
  /// `Video containers (*.mov;*.webm;*.mkv)`.
  string getCaption() const {
    import std.array : join;

    if (patterns.length == 0) {
      return name;
    }
    return name ~ " (" ~ patterns.join(";") ~ ")";
  }
}

/// A directory offered in the sidebar of a file dialog.
struct FilePlace {
  /// Text shown to the user.
  string name;
  /// Absolute path.
  string path;
}

/// The icon of files with one of some suffixes.
struct FileTypeIcon {
  /// Ends of the file name, ignoring case, e.g. `.mkv`.
  const(string)[] suffixes;
  VectorIcon icon;
}

/**
 * Shows a preview of the selected file in a pane of the dialog. Called on the
 * main thread only, and must not block it: a slow preview is loaded by the app
 * and shown later.
 */
interface FilePreview {
  /// Builds the content of the pane `parent`, a column flex container. Called
  /// once, by `FileDialogBuilder.build`.
  void build(UiSystem ui, Widget parent);
  /// The file `path` (absolute) was selected.
  void show(string path);
  /// No file is selected, or the dialog was closed.
  void clear();
}

/// How a file dialog ended.
struct FileDialogResult {
  /// False if the user cancelled.
  bool accepted;
  /// Absolute path of the file or directory; null if cancelled. Its bytes are
  /// those of the file system: a name may be invalid UTF-8.
  string path;
  /// Index of the chosen filter; 0 without filters.
  size_t filterIndex;
}

/// Event set of the file dialogs (prefix `"yguilib.filedialog"`), registered by
/// `registerControlEvents`.
struct FileDialogEvents {
  /// Internal: a button of the dialog.
  EventId pressAccept;
  EventId pressCancel; /// ditto
  EventId pressUp; /// ditto
  EventId pressNewFolder; /// ditto
  EventId pressPlace; /// ditto
  /// Internal: a column header.
  EventId sortByName;
  EventId sortBySize; /// ditto
  EventId sortByModified; /// ditto
  /// Internal: the checkbox or Ctrl+H.
  EventId toggleHidden;
  /// Internal: a text field was committed.
  EventId pathEdited;
  EventId nameEdited; /// ditto
  /// Internal: another file type was chosen.
  EventId filterChanged;
  /// Internal: a click on a row.
  EventId clickRow;
  /// Internal: other rows became visible.
  EventId listMoved;
  /// Internal: keys of the list.
  EventId keyUp;
  EventId keyDown; /// ditto
  EventId keyPageUp; /// ditto
  EventId keyPageDown; /// ditto
  EventId keyHome; /// ditto
  EventId keyEnd; /// ditto
  EventId keyEnter; /// ditto
  EventId keyTyped; /// ditto
  /// Internal: the dialog that asks for the name of a new folder.
  EventId folderNameEdited;
  EventId pressCreateFolder; /// ditto
  EventId pressCancelFolder; /// ditto
  /// Internal: answer to "Replace?" (`MessageBoxResult`).
  EventId replaceChosen;
  /// Internal: a directory was read (`Kind.user`).
  EventId directoryRead;
  /// Internal: the card was resized by its resize grip.
  EventId resized;
  /// Declared event: how the dialog ended, sent from the card.
  ViewEventDef!FileDialogResult result;
}

/// Registers the file dialog view and controller in `ui` and returns the
/// controller; the caller pushes it (`UiSystem.pushController`).
FileDialogWidgetViewController registerFileDialog(UiSystem ui) {
  return registerWidgetViewPair!(
    FileDialogWidgetView,
    FileDialogWidgetViewController
  )(ui);
}

/**
 * Shows the dialog `card` made by `FileDialogBuilder` and starts reading
 * `directory`, an absolute path. If that is empty or cannot be read, the home
 * directory is shown. `fileName` is the name to save, or the entry to select;
 * it is allowed to be null.
 */
void showFileDialog(
  UiSystem ui, Widget card, string directory, string fileName
) {
  assert(ui !is null, "ui must not be null");
  assert(card !is null, "card must not be null");
  auto ctrl = cast(FileDialogWidgetViewController)
    ui.getWidgetViewControllers().findByName("FileDialogWidgetViewController");
  assert(ctrl !is null, "call registerFileDialog first");
  ctrl.show(card, directory, fileName);
}

/// Fluent builder of a file dialog. See the module comment for what must exist.
struct FileDialogBuilder {
  /// Sets the widget name prefix (default `"fileDialog"`): `<prefix>Card`,
  /// `<prefix>List`, `<prefix>AcceptBtn` and so on.
  ref FileDialogBuilder namePrefix(string prefix) return {
    fPrefix = prefix;
    return this;
  }

  /// Sets what the dialog asks for (default `openFile`).
  ref FileDialogBuilder mode(FileDialogMode value) return {
    fSpec.mode = value;
    return this;
  }

  /// Sets the header title (the default depends on the mode).
  ref FileDialogBuilder title(string value) return {
    fSpec.title = value;
    return this;
  }

  /// Sets the caption of the accept button (default Open, Save or Select).
  ref FileDialogBuilder acceptText(string value) return {
    fSpec.acceptText = value;
    return this;
  }

  /// Sets the file types to choose from; the first one is chosen. None: all
  /// files are listed. Ignored when selecting a directory.
  ref FileDialogBuilder filters(const(FileFilter)[] values) return {
    fSpec.filters = values;
    return this;
  }

  /// Sets icons for file types; the first match wins.
  ref FileDialogBuilder typeIcons(const(FileTypeIcon)[] values) return {
    fSpec.typeIcons = values;
    return this;
  }

  /// Adds places after the default ones (Home, the user directories and `/`).
  ref FileDialogBuilder places(const(FilePlace)[] values) return {
    fSpec.places = values;
    return this;
  }

  /// Adds a button that creates a folder.
  ref FileDialogBuilder newFolderButton(bool on) return {
    fSpec.hasNewFolder = on;
    return this;
  }

  /// Adds a preview pane; `value` is allowed to be null (none). Each dialog
  /// needs its own one.
  ref FileDialogBuilder preview(FilePreview value) return {
    fSpec.preview = value;
    return this;
  }

  /// Sets the view event sent with the result (default
  /// `FileDialogEvents.result`); null sends none.
  ref FileDialogBuilder event(EventId id) return {
    fEvent.setId(id);
    return this;
  }

  /// Enables or disables the bottom-right resize grip (default true).
  ref FileDialogBuilder resizable(bool on) return {
    fSpec.resizable = on;
    return this;
  }

  /**
   * Builds the hidden card under `parent` (normally `ui.getDialogLayer()`).
   * Dialogs are shown by name, so those existing at the same time need
   * their own `namePrefix`. Releasing the card releases its nested dialogs.
   */
  Widget build(UiSystem ui, Widget parent) {
    import std.algorithm.searching : canFind;

    assert(ui !is null, "ui must not be null");
    assert(parent !is null, "parent must not be null");
    auto view = findBuilderView!FileDialogWidgetView(
      ui, null, fileDialogWidgetViewName
    );
    assert(view !is null, "call registerFileDialog first");
    FileDialogSpec spec = fSpec;
    spec.prefix = orDefault(fPrefix, "fileDialog");
    assert(!parent.getChildren().canFind!(c => c.name == spec.prefix ~ "Card"),
      "another file dialog has this namePrefix");
    spec.resultEvent = fEvent.resolve(
      ui.getEvents(), ui.getEvents().set!FileDialogEvents().result.id
    );
    auto entry = buildFileDialogTree(ui, parent, spec);
    view.bindDialog(entry);
    return entry.card;
  }

private:
  string fPrefix;
  FileDialogSpec fSpec;
  EventChoice fEvent;
}

unittest {
  const video = FileFilter("Video containers", ["*.mov", "*.webm", "*.mkv"]);
  assert(video.getCaption() == "Video containers (*.mov;*.webm;*.mkv)");
  assert(FileFilter("All files", ["*"]).getCaption() == "All files (*)");
  assert(FileFilter("All files").getCaption() == "All files");
}
