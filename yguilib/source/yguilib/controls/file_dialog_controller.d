/**
 * file_dialog_controller.d - Controller of the file dialogs
 * (`yguilib.controls.file_dialog`): the only writer of their models.
 */
module yguilib.controls.file_dialog_controller;

import std.typecons : Nullable, nullable;
import yguilib.controller : HandleResult;
import yguilib.controls.combobox : ComboBoxSelection;
import yguilib.controls.dialog : activeDialog, closeDialog, isDialogOpen,
  showDialog;
import yguilib.controls.file_dialog : FileDialogEvents, FileDialogMode,
  FileDialogResult;
import yguilib.controls.internal.file_dialog_model : errorFromNewName,
  FileDialogStatus, FileSortColumn, nameWithFilterSuffix, pathFromTyped;
import yguilib.controls.internal.file_dialog_view : FileDialogEntry,
  FileDialogWidgetView, fitCardSize, look, PendingAction;
import yguilib.controls.message_box : MessageBoxBuilder, MessageBoxButtons,
  MessageBoxIcon, MessageBoxResult;
import yguilib.controls.resize_grip : ResizeGripSize;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : Keycode;
import yguilib.internal.dir_reader : DirListing, DirReadRequest,
  dirReadResultFromEvent, labelFromName, nameFromPath, normalizedPath,
  pathFromName, startDirRead;
import yguilib.internal.user_dirs : homeDirectory;
import yguilib.settings : MouseOpenAction;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.dialog_layer_comp : DialogLayerEvents;
import yguilib.widgets.input_comp : MouseEvent;
import yguilib.widgets.text_edit_comp : TextEditModel, TextEditPayload;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_sync : updateVisibility;
import yguilib.widgets.widget_view : passViewEvent, WidgetViewControllerBase;

/// Turns the internal events of the file dialogs into model changes, reads
/// directories and sends the result.
final class FileDialogWidgetViewController : WidgetViewControllerBase {
  @disable this();

  this(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    super(ui);
    fEvents = ui.getEvents().set!FileDialogEvents();
    fDialogEvents = ui.getEvents().set!DialogLayerEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (const result = dirReadResultFromEvent(ev, fEvents.directoryRead)) {
      FileDialogEntry e = entryFromRead(result.number);
      // Otherwise it is late: replaced by another read, closed or released.
      if (e !is null) {
        finishRead(e, result.listing);
        refresh(e);
      }
      return HandleResult.consumedUpdate();
    }
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    FileDialogEntry e = entryAbove(ev.getView().widget);
    if (e is null || !isOwnEvent(ev.getView().id)) {
      return super.handleEvent(ev);
    }
    // An event may be queued behind the one that closed or covered the dialog.
    if (!isDialogOpen(getUiSystem(), e.card)) {
      return HandleResult.consumed();
    }
    Widget top = activeDialog(getUiSystem());
    if (top is e.card) {
      handleCardEvent(e, ev);
    } else if (top is e.folderCard) {
      handleFolderEvent(e, ev);
    }
    refresh(e);
    return HandleResult.consumedUpdate();
  }

package(yguilib):
  /// Shows the dialog `card`; see `showFileDialog`.
  void show(Widget card, string directory, string fileName) {
    import std.path : isAbsolute;

    FileDialogEntry e = entryFromCard(card);
    assert(e !is null, "card must be made by FileDialogBuilder");
    closeNested(e);
    e.model.showListing(null, null);
    e.model.setNotice(null);
    e.pending = PendingAction.none;
    e.typedPrefix = null;
    const string path = isAbsolute(directory)
      ? normalizedPath(directory) : homeDirectory();
    setText(e.pathText, labelFromName(path));
    startRead(e, path, fileName);
    if (e.nameField !is null) {
      setNameText(e, labelFromName(fileName));
    }
    refresh(e);
    fitCardSize(e);
    showDialog(getUiSystem(), card);
    getUiSystem().focusWidget(
      e.nameField !is null ? e.nameField : e.list
    );
    requestUpdate();
  }

  /// Milliseconds of a steady clock; tests replace it.
  long delegate() clockMs;

private:
  const FileDialogEvents fEvents;
  const DialogLayerEvents fDialogEvents;
  /// Number of the last read of any dialog.
  ulong fLastRead;

  /// Time without typing after which the letters start a new name.
  enum long typedTimeoutMs = 1000;

  FileDialogEntry findInViews(
    scope FileDialogEntry delegate(FileDialogWidgetView) find
  ) {
    foreach (v; views) {
      if (auto view = cast(FileDialogWidgetView) v) {
        if (FileDialogEntry e = find(view)) {
          return e;
        }
      }
    }
    return null;
  }

  FileDialogEntry entryFromCard(Widget card) {
    return findInViews(v => v.entryFromCard(card));
  }

  /// `w` is allowed to be null.
  FileDialogEntry entryAbove(Widget w) {
    return findInViews(v => v.entryAbove(w));
  }

  FileDialogEntry entryFromRead(ulong number) {
    return findInViews(v => v.entryFromRead(number));
  }

  /// True for the internal events and the Esc of a dialog.
  bool isOwnEvent(EventId id) const {
    if (id == fDialogEvents.cancel) {
      return true;
    }
    foreach (ref field; fEvents.tupleof) {
      static if (is(typeof(field) == const EventId)) {
        if (id == field) {
          return true;
        }
      }
    }
    return false;
  }

  void handleCardEvent(FileDialogEntry e, AppEvent ev) {
    const EventId id = ev.getView().id;
    if (id == fEvents.resized) {
      e.hasUserSize = true;
      const auto sz = ev.getView().payload.get!ResizeGripSize();
      updateVisibility(e.previewPane, sz.width >= look.previewMinCardWidth);
    } else if (id == fEvents.listMoved) {
      e.requestedOffset.nullify();
    } else if (id == fEvents.pathEdited) {
      openTypedPath(e, ev.getView().payload.get!TextEditPayload().text);
    } else if (id == fEvents.nameEdited) {
      setText(e.nameText, ev.getView().payload.get!TextEditPayload().text);
      e.model.setNotice(null);
    } else if (id == fEvents.replaceChosen) {
      finishReplace(e, ev.getView().payload.get!MessageBoxResult());
    } else if (id == fEvents.pressAccept) {
      // Enter in the path field only goes there.
      if (getUiSystem().getFocusedWidget() !is e.pathField) {
        accept(e);
      }
    } else if (id == fEvents.pressCancel || id == fDialogEvents.cancel) {
      close(e, FileDialogResult(false, null, e.model.getFilterIndex()));
    } else {
      e.model.setNotice(null);
      handleListEvent(e, ev);
    }
  }

  void handleListEvent(FileDialogEntry e, AppEvent ev) {
    const EventId id = ev.getView().id;
    if (id == fEvents.clickRow) {
      clickRow(e, ev);
    } else if (id == fEvents.keyTyped) {
      findTyped(e, ev.getView().payload.get!Keycode());
    } else if (id == fEvents.keyEnter) {
      if (!e.model.getSelectedRow().isNull) {
        openRow(e, e.model.getSelectedRow().get);
      }
    } else if (id == fEvents.pressUp) {
      goUp(e);
    } else if (id == fEvents.pressPlace) {
      openPlace(e, ev.getView().widget);
    } else if (id == fEvents.pressNewFolder) {
      askFolderName(e);
    } else if (id == fEvents.toggleHidden) {
      e.model.setShowHidden(!e.model.getShowHidden());
    } else if (id == fEvents.filterChanged) {
      e.model.setFilterIndex(
        ev.getView().payload.get!ComboBoxSelection().index
      );
    } else if (id == fEvents.sortByName) {
      e.model.toggleSort(FileSortColumn.name);
    } else if (id == fEvents.sortBySize) {
      e.model.toggleSort(FileSortColumn.size);
    } else if (id == fEvents.sortByModified) {
      e.model.toggleSort(FileSortColumn.modified);
    } else {
      moveSelection(e, id);
    }
  }

  ////// Reading directories

  /// Directory that the user is in or going to.
  static string targetDirectory(FileDialogEntry e) {
    if (e.readNumber != 0) {
      return e.readPath;
    }
    const string directory = e.model.getDirectory();
    return directory.length != 0 ? directory : homeDirectory();
  }

  /// Reads `path` instead of what is being read now, then selects
  /// `nameToSelect` (null for none).
  void startRead(FileDialogEntry e, string path, string nameToSelect) {
    fLastRead += 1;
    e.readNumber = fLastRead;
    e.readPath = path;
    e.isGoingUp = false;
    e.nameToSelect = nameToSelect;
    e.pending = PendingAction.none;
    e.model.startReading();
    startDirRead(
      getUiSystem(), DirReadRequest(fEvents.directoryRead, fLastRead, path)
    );
  }

  void finishRead(FileDialogEntry e, const DirListing listing) {
    e.readNumber = 0;
    if (listing.errorText.length != 0) {
      handleReadError(e, listing);
      return;
    }
    const PendingAction pending = e.pending;
    e.pending = PendingAction.none;
    e.model.showListing(listing.path, listing.items);
    e.model.selectName(e.nameToSelect);
    e.nameToSelect = null;
    setText(e.pathText, labelFromName(listing.path));
    // The actions start from the rows shown.
    refresh(e);
    // A nested dialog may have covered this one.
    if (activeDialog(getUiSystem()) !is e.card) {
      return;
    }
    if (pending == PendingAction.accept) {
      accept(e);
    } else if (pending == PendingAction.newFolder) {
      askFolderName(e);
    }
  }

  void handleReadError(FileDialogEntry e, const DirListing listing) {
    const string home = homeDirectory();
    if (e.isGoingUp && listing.path != "/") {
      // The parent may be gone, too.
      startRead(e, normalizedPath(listing.path ~ "/.."), null);
      e.isGoingUp = true;
    } else if (e.model.getDirectory().length == 0 && listing.path != "/") {
      // Nothing is shown yet.
      startRead(e, listing.path != home ? home : "/", null);
    } else {
      e.pending = PendingAction.none;
      e.nameToSelect = null;
      e.model.failReading(
        listing.errorText ~ ": " ~ labelFromName(listing.path)
      );
    }
  }

  void goUp(FileDialogEntry e) {
    const string from = targetDirectory(e);
    if (from != "/") {
      startRead(e, normalizedPath(from ~ "/.."), nameFromPath(from));
      e.isGoingUp = true;
    }
  }

  void openPlace(FileDialogEntry e, Widget button) {
    foreach (i, w; e.placeButtons) {
      if (w is button) {
        startRead(e, normalizedPath(e.places[i].path), null);
      }
    }
  }

  /// The path field was committed: by Enter, or because it lost the focus.
  void openTypedPath(FileDialogEntry e, string text) {
    const bool isChanged = text != e.pathText.text;
    const bool isEnter = getUiSystem().getFocusedWidget() is e.pathField;
    if (!isChanged && !isEnter) {
      return;
    }
    e.model.setNotice(null);
    const string directory = targetDirectory(e);
    startRead(
      e,
      isChanged
        ? pathFromTyped(text, directory, homeDirectory()) : directory,
      null
    );
  }

  ////// Selecting rows

  /// `row` was chosen by the user: in a save dialog a file gives its name.
  void selectRow(FileDialogEntry e, size_t row) {
    e.model.setSelectedRow(nullable(row));
    if (e.nameField !is null && !e.model.entryFromRow(row).isDir) {
      setNameText(e, e.model.entryFromRow(row).label);
    }
  }

  void clickRow(FileDialogEntry e, AppEvent ev) {
    const Nullable!size_t row = e.rows.indexFromWidget(ev.getView().widget);
    if (row.isNull || row.get >= e.model.getRows().length ||
        !e.model.isRowSelectable(row.get)) {
      return;
    }
    const val = ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
    if (getUiSystem().getSettings().getMouseOpenAction() ==
        MouseOpenAction.singleClick) {
      // Ignore a rapid second click so double-click habit does not open
      // an item in a directory the first click just entered.
      if (val.clicks <= 1) {
        openRow(e, row.get);
      }
      return;
    }
    // The first click of a double click has selected the row. Clicks 3 and 4
    // are a double click in the directory that 1 and 2 have opened.
    const bool isDouble = val.clicks != 0 && val.clicks % 2 == 0 &&
      e.model.getSelectedRow() == row;
    if (isDouble) {
      openRow(e, row.get);
    } else {
      // Not scrolled, so that the second click hits the same row.
      selectRow(e, row.get);
    }
  }

  /// Enters the directory or accepts the file in `row`.
  void openRow(FileDialogEntry e, size_t row) {
    if (e.model.entryFromRow(row).isDir) {
      startRead(e, e.model.pathFromRow(row), null);
    } else if (e.nameField !is null) {
      selectRow(e, row);
      acceptName(e);
    } else {
      closeAccepted(e, e.model.pathFromRow(row));
    }
  }

  /// Moves the selection for the key event `id` of the list.
  void moveSelection(FileDialogEntry e, EventId id) {
    import std.algorithm.comparison : max, min;

    const size_t count = e.model.getSelectableCount();
    if (count == 0) {
      return;
    }
    const Nullable!size_t selected = e.model.getSelectedRow();
    const size_t page = max(size_t(2), fullRowsCount(e)) - 1;
    const size_t row = selected.get(0);
    size_t target = row;
    if (id == fEvents.keyHome) {
      target = 0;
    } else if (id == fEvents.keyEnd) {
      target = count - 1;
    } else if (selected.isNull) {
      target = 0;
    } else if (id == fEvents.keyUp) {
      target = row - min(row, size_t(1));
    } else if (id == fEvents.keyDown) {
      target = min(row + 1, count - 1);
    } else if (id == fEvents.keyPageUp) {
      target = row - min(row, page);
    } else if (id == fEvents.keyPageDown) {
      target = min(row + page, count - 1);
    } else {
      return;
    }
    selectRow(e, target);
    scrollToRow(e, target);
  }

  void findTyped(FileDialogEntry e, Keycode key) {
    import std.conv : to;

    const long now = clockMs !is null ? clockMs() : steadyMs();
    if (now - e.typedMs >= typedTimeoutMs) {
      e.typedPrefix = null;
    }
    e.typedMs = now;
    e.typedPrefix ~= (cast(dchar) key).to!string;
    const Nullable!size_t row =
      e.model.selectableRowFromPrefix(e.typedPrefix);
    if (!row.isNull) {
      selectRow(e, row.get);
      scrollToRow(e, row.get);
    }
  }

  static long steadyMs() {
    import core.time : MonoTime;

    return (MonoTime.currTime - MonoTime.zero).total!"msecs";
  }

  ////// Scrolling

  static float viewportHeight(FileDialogEntry e) {
    return e.viewport.components.virtList.getViewportMainSize();
  }

  /// Number of rows that fit completely; 0 before the first layout.
  static size_t fullRowsCount(FileDialogEntry e) {
    return cast(size_t)(viewportHeight(e) / look.rowHeight);
  }

  /// Offset of the list, or the requested one if it has not moved since.
  static float listOffset(FileDialogEntry e) {
    const float offset = e.viewport.components.virtList.getMainOffset();
    return e.requestedOffset.isNull || offset != e.offsetAtRequest
      ? offset : e.requestedOffset.get;
  }

  /// Scrolls `row` to the nearer edge if it is not completely visible.
  static void scrollToRow(FileDialogEntry e, size_t row) {
    enum float tolerance = 0.5f;
    const float top = listOffset(e);
    const float rowTop = row * look.rowHeight;
    const size_t full = fullRowsCount(e);
    if (rowTop < top - tolerance || full == 0) {
      requestTopRow(e, row);
    } else if (rowTop + look.rowHeight > top + viewportHeight(e) + tolerance) {
      requestTopRow(e, row + 1 - full);
    }
  }

  static void requestTopRow(FileDialogEntry e, size_t row) {
    import std.algorithm.comparison : max, min;

    e.listModel.edit();
    e.listModel.requestScrollToIndex(row);
    e.listModel.commit();
    const float maxOffset = max(
      0.0f, e.listModel.itemsCount * look.rowHeight - viewportHeight(e)
    );
    e.requestedOffset = min(row * look.rowHeight, maxOffset);
    e.offsetAtRequest = e.viewport.components.virtList.getMainOffset();
  }

  /// Gives the list the rows of the model, if they are others, and shows the
  /// selected one.
  static void syncList(FileDialogEntry e) {
    const rows = e.model.getRows();
    if (rows is e.listedRows) {
      return;
    }
    e.listedRows = rows;
    e.listModel.edit();
    // A remove and an insert bind the rows again even if their number is the
    // same.
    e.listModel.removeItems(0, e.listModel.itemsCount);
    e.listModel.insertItems(0, rows.length);
    e.listModel.commit();
    const size_t selected = e.model.getSelectedRow().get(0);
    const size_t full = fullRowsCount(e);
    // Around the middle if the list has to scroll.
    requestTopRow(e, selected < full ? 0 : selected - full / 2);
  }

  /// Brings everything that depends on the model up to date.
  static void refresh(FileDialogEntry e) {
    syncList(e);
    e.hiddenModel.setChecked(e.model.getShowHidden());
    syncPreview(e);
  }

  static void syncPreview(FileDialogEntry e) {
    if (e.preview is null) {
      return;
    }
    const Nullable!size_t row = e.model.getSelectedRow();
    const bool isFile = isDialogOpen(e.ui, e.card) && !row.isNull &&
      !e.model.entryFromRow(row.get).isDir;
    const string path = isFile ? e.model.pathFromRow(row.get) : null;
    if (path == e.previewPath) {
      return;
    }
    e.previewPath = path;
    if (path.length != 0) {
      e.preview.show(path);
    } else {
      e.preview.clear();
    }
  }

  ////// Accepting

  void accept(FileDialogEntry e) {
    e.model.setNotice(null);
    if (e.model.getStatus() == FileDialogStatus.reading) {
      // E.g. a click on the button after typing a path: it is about the
      // directory being read. That has no selected file to open yet.
      if (e.model.getMode() != FileDialogMode.openFile) {
        e.pending = PendingAction.accept;
      }
      return;
    }
    if (e.model.getDirectory().length == 0) {
      return;
    }
    const Nullable!size_t row = e.model.getSelectedRow();
    final switch (e.model.getMode()) {
    case FileDialogMode.openFile:
      if (row.isNull) {
        e.model.setNotice("Select a file");
      } else {
        openRow(e, row.get);
      }
      break;
    case FileDialogMode.selectDirectory:
      closeAccepted(e, row.isNull
        ? e.model.getDirectory() : e.model.pathFromRow(row.get));
      break;
    case FileDialogMode.saveFile:
      if (e.nameText.text.length == 0 && !row.isNull) {
        openRow(e, row.get);
      } else {
        acceptName(e);
      }
      break;
    }
  }

  /// Accepts the name in the name field, asking before a file is replaced.
  void acceptName(FileDialogEntry e) {
    import std.file : exists;

    const string typed = e.nameText.text;
    const string error = errorFromNewName(typed);
    if (error.length != 0) {
      refuseName(e, error);
      return;
    }
    const string name = realNameFromTyped(e, typed);
    const string path = pathFromName(e.model.getDirectory(), name);
    if (isDirectory(path)) {
      refuseName(e, "This is a directory: " ~ labelFromName(name));
    } else if (exists(path) || isListed(e, name)) {
      askReplace(e, path);
    } else {
      closeAccepted(e, path);
    }
  }

  void refuseName(FileDialogEntry e, string error) {
    e.model.setNotice(error);
    getUiSystem().focusWidget(e.nameField);
  }

  /// Returns the real name of the selected file if `typed` is its label, else
  /// `typed` with the suffix of the filter.
  static string realNameFromTyped(FileDialogEntry e, string typed) {
    const Nullable!size_t row = e.model.getSelectedRow();
    if (!row.isNull && !e.model.entryFromRow(row.get).isDir &&
        e.model.entryFromRow(row.get).label == typed) {
      return e.model.entryFromRow(row.get).name;
    }
    return e.model.getFilters().length == 0 ? typed : nameWithFilterSuffix(
      typed, e.model.getFilters()[e.model.getFilterIndex()]
    );
  }

  /// Also finds broken symlinks, which `std.file.exists` does not.
  static bool isListed(FileDialogEntry e, string name) {
    import std.algorithm.searching : canFind;

    return e.model.getEntries().canFind!(item => item.name == name);
  }

  static bool isDirectory(string path) {
    import std.file : FileException, isDir;

    try {
      return isDir(path);
    } catch (FileException) {
      return false;
    }
  }

  void askReplace(FileDialogEntry e, string path) {
    const string name = labelFromName(nameFromPath(path));
    e.replacePath = path;
    MessageBoxBuilder b;
    e.replaceBox = b.namePrefix(e.prefix ~ "Replace")
      .title("Replace file")
      .message("Replace " ~ name ~ "?\n\nThis file already exists in\n" ~
        labelFromName(e.model.getDirectory()))
      .buttons(MessageBoxButtons.yesNo)
      .defaultButton(2)
      .icon(MessageBoxIcon.warning)
      .event(fEvents.replaceChosen)
      .build(getUiSystem(), e.card.getParent());
    showDialog(getUiSystem(), e.replaceBox);
  }

  /// The message box has closed itself.
  void finishReplace(FileDialogEntry e, MessageBoxResult answer) {
    const string path = e.replacePath;
    closeNested(e);
    if (answer == MessageBoxResult.yes) {
      closeAccepted(e, path);
    } else {
      getUiSystem().focusWidget(e.nameField);
    }
  }

  void closeAccepted(FileDialogEntry e, string path) {
    close(e, FileDialogResult(true, path, e.model.getFilterIndex()));
  }

  /// Closes the dialog, then sends `result`.
  void close(FileDialogEntry e, FileDialogResult result) {
    e.readNumber = 0;
    e.pending = PendingAction.none;
    closeNested(e);
    closeDialog(getUiSystem(), e.card);
    passViewEvent(
      getUiSystem(), e.card,
      ViewAppEventBuilder(fEvents.result.id)
        .widget(e.card)
        .viewWidget(e.card)
        .payload(result)
        .build()
    );
  }

  void closeNested(FileDialogEntry e) {
    if (e.folderCard !is null) {
      closeDialog(getUiSystem(), e.folderCard);
    }
    if (e.replaceBox !is null) {
      Widget box = e.replaceBox;
      e.replaceBox = null;
      e.replacePath = null;
      getUiSystem().releaseWidget(box);
    }
  }

  ////// New folder

  void askFolderName(FileDialogEntry e) {
    if (e.model.getStatus() == FileDialogStatus.reading) {
      e.pending = PendingAction.newFolder;
      return;
    }
    if (e.folderCard is null || e.model.getDirectory().length == 0) {
      return;
    }
    e.folderModel.setState(e.model.getDirectory(), null);
    setText(e.folderName, "");
    showDialog(getUiSystem(), e.folderCard);
    getUiSystem().focusWidget(e.folderField);
  }

  void handleFolderEvent(FileDialogEntry e, AppEvent ev) {
    const EventId id = ev.getView().id;
    if (id == fEvents.folderNameEdited) {
      setText(e.folderName, ev.getView().payload.get!TextEditPayload().text);
    } else if (id == fEvents.pressCreateFolder) {
      createFolder(e);
    } else if (id == fEvents.pressCancelFolder ||
        id == fDialogEvents.cancel) {
      closeFolderDialog(e);
    }
  }

  void closeFolderDialog(FileDialogEntry e) {
    closeDialog(getUiSystem(), e.folderCard);
    getUiSystem().focusWidget(e.list);
  }

  void createFolder(FileDialogEntry e) {
    import std.file : FileException, mkdir;

    const string directory = e.folderModel.getDirectory();
    const string name = e.folderName.text;
    string error = errorFromNewName(name);
    if (error.length == 0) {
      try {
        mkdir(pathFromName(directory, name));
      } catch (FileException ex) {
        error = folderErrorFromErrno(ex.errno);
      }
    }
    if (error.length != 0) {
      e.folderModel.setState(directory, error);
      getUiSystem().focusWidget(e.folderField);
      return;
    }
    closeFolderDialog(e);
    startRead(e, directory, name);
  }

  static string folderErrorFromErrno(uint code) {
    import core.stdc.errno : EACCES, EEXIST, ENAMETOOLONG, ENOENT, ENOSPC,
      EPERM, EROFS;

    switch (code) {
    case EEXIST:
      return "This name already exists";
    case EACCES:
    case EPERM:
      return "No permission to create a folder here";
    case ENAMETOOLONG:
      return "The name is too long";
    case ENOENT:
      return "The directory does not exist any more";
    case ENOSPC:
      return "The disk is full";
    case EROFS:
      return "The disk is read-only";
    default:
      return "The folder cannot be created";
    }
  }

  ////// Texts

  /// Shows `text` with the cursor at its end.
  static void setText(TextEditModel m, string text) {
    setTextWithSelection(m, text, text.length, text.length);
  }

  /// Shows `name` in the name field, selected up to its suffix.
  static void setNameText(FileDialogEntry e, string name) {
    size_t end = name.length;
    foreach_reverse (i, char c; name) {
      if (c == '.' && i > 0) {
        end = i;
        break;
      }
    }
    setTextWithSelection(e.nameText, name, 0, end);
  }

  static void setTextWithSelection(
    TextEditModel m, string text, size_t start, size_t end
  ) {
    if (m.text == text && m.cursor == end && m.selStart == start &&
        m.selEnd == end) {
      return;
    }
    m.edit();
    m.text = text;
    m.cursor = end;
    m.selStart = start;
    m.selEnd = end;
    m.commit();
  }
}
