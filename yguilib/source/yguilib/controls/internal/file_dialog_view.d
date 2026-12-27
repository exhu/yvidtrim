/**
 * file_dialog_view.d - View of the file dialogs: `buildFileDialogTree`, the
 * rows of the list (`FileRowProvider`) and `FileDialogWidgetView`, which shows
 * the models.
 */
module yguilib.controls.internal.file_dialog_view;

import std.typecons : Nullable, nullable;
import yguilib.common : formatByteSize;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.checkbox : CheckboxBuilder;
import yguilib.controls.checkbox_model : CheckboxStateModel;
import yguilib.controls.combobox : ComboBoxBuilder, ComboBoxModel;
import yguilib.controls.dialog : DialogCardBuilder, DialogHeaderBuilder;
import yguilib.controls.file_dialog : FileDialogEvents, FileDialogMode,
  fileDialogWidgetViewName, FileFilter, fileIcon, FilePlace, FilePreview,
  FileTypeIcon, folderIcon;
import yguilib.controls.internal.common : decArrowIcon, incArrowIcon,
  orDefault;
import yguilib.controls.internal.composite_view :
  ensureViewWidgetRegistered, findEntry;
import yguilib.controls.internal.file_dialog_model : dateTextFromTime,
  FileDialogModel, FileDialogStatus, FileSortColumn, NewFolderModel;
import yguilib.controls.options : ActivationOptions, ControlOptions,
  SizeOptions;
import yguilib.controls.resize_grip : ResizeGripBuilder,
  resizeGripWidgetViewName;
import yguilib.controls.text_input : TextInputBuilder;
import yguilib.controls.virtlist : VirtListBuilder, VirtListModel,
  VirtListWidgetView, virtListWidgetViewName;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.internal.dir_reader : DirItem, labelFromName;
import yguilib.model : ModelTracker;
import yguilib.model_store : ModelReader;
import yguilib.render.render_types : RectF;
import yguilib.style : FileDialogStyle, IconStyle, VirtListStyle;
import yguilib.theme : ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
import yguilib.widgets.input_comp : AccessKey, Focus, HoverState, KeyEvents;
import yguilib.widgets.internal.layout_axis : Axis;
import yguilib.widgets.layout_comp : AlignItems, Dimension, FlexDirection,
  Insets, JustifyContent, Size, SizingMode;
import yguilib.widgets.state_look_comp : StateLook;
import yguilib.widgets.text_edit_comp : TextEditModel;
import yguilib.widgets.virtlist_comp : VirtListProvider;
import yguilib.widgets.widget : ViewArguments, ViewComponent, Widget,
  WidgetUpdateScope;
import yguilib.widgets.widget_sync : assignIfChanged, updateCaption,
  updateInputEnabled, updateVisibility;
import yguilib.widgets.widget_view : findWidgetView, WidgetViewBase;

package(yguilib):

/// Look of the file dialogs.
enum look = FileDialogStyle.init;

/// What `buildFileDialogTree` builds; see `FileDialogBuilder`.
struct FileDialogSpec {
  string prefix;
  FileDialogMode mode;
  /// Empty: the default of the mode.
  string title;
  /// Empty: the default of the mode.
  string acceptText;
  const(FileFilter)[] filters;
  const(FileTypeIcon)[] typeIcons;
  const(FilePlace)[] places;
  bool hasNewFolder;
  bool resizable = true;
  /// Null for none.
  FilePreview preview;
  /// User event of `FileDialogEvents.result`; null suppresses it.
  EventId resultEvent;
}

/// Sizes the card to its preferred (or user-resized) dimensions clamped to the
/// window, and hides the preview pane if there is too little space.
void fitCardSize(FileDialogEntry e) {
  import std.algorithm.comparison : clamp, max, min;

  assert(e !is null, "e must not be null");
  const float fullW = cardWidthFromPreview(e.preview !is null);
  const float fullH = look.cardHeight;
  // The root: the layer has no layout before its first dialog.
  Widget root = e.card;
  while (root.getParent() !is null) {
    root = root.getParent();
  }
  Size sz = e.card.components.size;
  const float wantW = e.hasUserSize ? sz.width.value : fullW;
  const float wantH = e.hasUserSize ? sz.height.value : fullH;
  const float availW = max(1.0f, root.rect.width - 2.0f * look.cardMargin);
  const float availH = max(1.0f, root.rect.height - 2.0f * look.cardMargin);
  const float width = root.rect.width <= 1.0f ? wantW
    : clamp(wantW, min(look.cardMinWidth, availW), availW);
  const float height = root.rect.height <= 1.0f ? wantH
    : clamp(wantH, min(look.cardMinHeight, availH), availH);

  bool changed = assignIfChanged(sz.width, Dimension(width, SizingMode.fixed));
  if (e.hasUserSize || root.rect.height > 1.0f) {
    if (assignIfChanged(sz.height, Dimension(height, SizingMode.fixed))) {
      changed = true;
    }
  }
  if (changed) {
    e.card.update(WidgetUpdateScope.layout);
  }
  updateVisibility(e.previewPane, width >= look.previewMinCardWidth);
}

/// Something to do after the directory was read.
enum PendingAction { none, accept, newFolder }

/// One bound file dialog: its models and widgets, and the state of its
/// controller.
final class FileDialogEntry {
  @disable this();

  this(UiSystem ui, Widget card) {
    assert(ui !is null, "ui must not be null");
    assert(card !is null, "card must not be null");
    this.ui = ui;
    this.card = card;
    model = new FileDialogModel();
    folderModel = new NewFolderModel();
    pathText = new TextEditModel();
    nameText = new TextEditModel();
    folderName = new TextEditModel();
    filterModel = new ComboBoxModel();
    hiddenModel = new CheckboxStateModel();
    listModel = new VirtListModel();
    auto store = ui.getModelStore();
    store.registerForWidget(card, model);
    store.registerForWidget(card, folderModel);
    store.registerForWidget(card, pathText);
    store.registerForWidget(card, nameText);
    store.registerForWidget(card, folderName);
    store.registerForWidget(card, filterModel);
    store.registerForWidget(card, hiddenModel);
    store.registerForWidget(card, listModel);
    modelReader = ModelReader!FileDialogModel(model);
    folderReader = ModelReader!NewFolderModel(folderModel);
  }

  void syncDialogView() {
    if (modelReader.changed()) {
      FileDialogWidgetView.syncDialog(this);
    }
  }

  void syncFolderView() {
    if (folderReader.changed()) {
      FileDialogWidgetView.syncFolderDialog(this);
    }
  }

  UiSystem ui;
  string prefix;

  FileDialogModel model;
  NewFolderModel folderModel;
  TextEditModel pathText;
  TextEditModel nameText;
  /// Name of the new folder.
  TextEditModel folderName;
  ComboBoxModel filterModel;
  CheckboxStateModel hiddenModel;
  VirtListModel listModel;

  Widget card;
  Widget pathField;
  Widget list;
  /// Holds the `VirtListComponent` of `list`.
  Widget viewport;
  Widget status;
  /// By `FileSortColumn`.
  Widget[3] sortArrows;
  Widget[] placeButtons;
  /// Null without a preview.
  Widget previewPane;
  /// Null unless saving a file.
  Widget nameField;
  /// Nested dialog and its parts; null without a New folder button.
  Widget folderCard;
  Widget folderPlace; /// ditto
  Widget folderField; /// ditto
  Widget folderError; /// ditto
  /// The "Replace?" message box; null while there is none.
  Widget replaceBox;

  FileRowProvider rows;
  /// Same length as `placeButtons`.
  const(FilePlace)[] places;
  /// Null for none.
  FilePreview preview;

  /// State of the controller.
  /// Number of the running read; 0 for none.
  ulong readNumber;
  /// Directory being read.
  string readPath;
  /// The running read goes up: after an error it goes on with the parent.
  bool isGoingUp;
  /// Real name to select after the running read; null for none.
  string nameToSelect;
  PendingAction pending;
  /// Rows that `listModel` stands for.
  const(size_t)[] listedRows;
  /// Scroll offset requested last while the list was at `offsetAtRequest`; null
  /// once the list has moved.
  Nullable!float requestedOffset;
  float offsetAtRequest = 0.0f;
  /// Letters typed to find a name, and when the last one came (ms).
  string typedPrefix;
  long typedMs;
  /// File shown by `preview`; null for none.
  string previewPath;
  /// File to write if the user agrees to replace it.
  string replacePath;
  /// True once the user has resized the card via the resize grip.
  bool hasUserSize;

private:
  ModelReader!FileDialogModel modelReader;
  ModelReader!NewFolderModel folderReader;
}

/// WidgetView holding the bound file dialogs.
final class FileDialogWidgetView : WidgetViewBase {
  void bindDialog(FileDialogEntry entry) {
    assert(entry !is null, "entry must not be null");
    ensureViewWidgetRegistered(this, entry.card);
    entries[entry.card] = entry;
    auto store = entry.ui.getModelStore();
    store.watchWidgetView(
      entry.model.getSlotId(), entry.card, &entry.syncDialogView
    );
    store.watchWidgetView(
      entry.folderModel.getSlotId(), entry.card, &entry.syncFolderView
    );
  }

  /// Releases the nested dialogs along with a card.
  override void unregisterViewWidget(Widget viewWidget) {
    if (FileDialogEntry e = findEntry(entries, viewWidget)) {
      entries.remove(viewWidget);
      foreach (nested; [e.folderCard, e.replaceBox]) {
        if (nested !is null) {
          e.ui.releaseWidget(nested);
        }
      }
    }
    super.unregisterViewWidget(viewWidget);
  }

  /// Returns the dialog with `card`, or null.
  FileDialogEntry entryFromCard(Widget card) {
    return findEntry(entries, card);
  }

  /// Returns the dialog that `w` (allowed to be null) or an ancestor belongs
  /// to, also as a part of a nested dialog, or null.
  FileDialogEntry entryAbove(Widget w) {
    for (; w !is null; w = w.getParent()) {
      foreach (e; entries) {
        if (w is e.card || w is e.folderCard || w is e.replaceBox) {
          return e;
        }
      }
    }
    return null;
  }

  /// Returns the dialog waiting for the read `number`, or null.
  FileDialogEntry entryFromRead(ulong number) {
    foreach (e; entries) {
      if (e.readNumber == number) {
        return e;
      }
    }
    return null;
  }

  override void update() {
    foreach (e; entries) {
      e.syncDialogView();
      e.syncFolderView();
    }
  }

private:
  FileDialogEntry[Widget] entries;

  static void syncDialog(FileDialogEntry e) {
    const StatusText status = statusFromModel(e.model);
    updateCaption(e.status, status.text);
    const ThemeColor color = status.isError ? look.errorText : look.textMuted;
    if (assignIfChanged(e.status.components.textLabel.color, color)) {
      e.status.update(WidgetUpdateScope.visuals);
    }
    foreach (column, arrow; e.sortArrows) {
      const bool shown = e.model.getSortColumn() == column;
      updateVisibility(arrow, shown);
      if (shown && arrow.components.icon.setIcon(
          arrowFromSort(e.model.getSortDescending()))) {
        arrow.update(WidgetUpdateScope.visuals);
      }
    }
    foreach (i, button; e.placeButtons) {
      showChecked(button, e.places[i].path == e.model.getDirectory());
    }
    e.rows.showSelection();
  }

  static void syncFolderDialog(FileDialogEntry e) {
    if (e.folderCard is null) {
      return;
    }
    updateCaption(
      e.folderPlace, "In " ~ labelFromName(e.folderModel.getDirectory())
    );
    const string error = e.folderModel.getErrorText();
    updateCaption(e.folderError, error);
    updateVisibility(e.folderError, error.length != 0);
  }
}

/// Text next to the buttons of the dialog.
struct StatusText {
  string text;
  bool isError;
}

StatusText statusFromModel(const FileDialogModel m) {
  if (m.getNotice().length != 0) {
    return StatusText(m.getNotice(), true);
  }
  final switch (m.getStatus()) {
  case FileDialogStatus.reading:
    return StatusText("Reading...", false);
  case FileDialogStatus.failed:
    return StatusText(m.getErrorText(), true);
  case FileDialogStatus.ready:
    const bool isEmpty = m.getDirectory().length != 0 &&
      m.getRows().length == 0;
    return StatusText(isEmpty ? "No matching files" : "", false);
  }
}

/// Binds the rows of the list to the entries of the model.
final class FileRowProvider : VirtListProvider {
  @disable this();

  this(UiSystem ui, const FileDialogModel model, string rowName) {
    assert(ui !is null, "ui must not be null");
    assert(model !is null, "model must not be null");
    fUi = ui;
    fModel = model;
    fRowName = rowName;
  }

  const(FileTypeIcon)[] typeIcons;

  override Widget createWidget(Widget parent) {
    auto hover = new HoverState();
    Widget row = WidgetBuilder.make(fUi)
      .parent(parent)
      .name(fRowName)
      .fractionWidth(1.0f)
      .fixedHeight(look.rowHeight)
      .paddingHorizontal(look.rowPadding)
      .flexRow()
      .gap(look.gap)
      .alignItems(AlignItems.center)
      .roundBg(look.rowStyle().normal.bg)
      .bgRadius(look.rowRadius)
      .component(hover)
      .onClick(fUi.getEvents().set!FileDialogEvents().clickRow)
      .build();
    buildIcon(fUi, row, fRowName ~ "Icon", look.rowIcon);
    makeLabel(fUi, row, fRowName ~ "Name", look.text)
      .fractionWidth(1.0f)
      .minWidth(1.0f)
      .build();
    makeLabel(fUi, row, fRowName ~ "Size", look.textMuted)
      .fixedWidth(look.sizeColumnWidth)
      .textAlign(TextLabel.Alignment.right)
      .build();
    makeLabel(fUi, row, fRowName ~ "Date", look.textMuted)
      .fixedWidth(look.dateColumnWidth)
      .textAlign(TextLabel.Alignment.right)
      .build();
    auto state = new StateLook();
    state.style = look.rowStyle();
    row.components.stateLook = state;
    state.reset(row);
    return row;
  }

  override void updateWidgetAt(Widget w, size_t index) {
    assert(w !is null, "w must not be null");
    if (index >= fModel.getRows().length) {
      return;
    }
    fRowIndices[w] = index;
    const item = &fModel.entryFromRow(index);
    const bool isEnabled = fModel.isRowSelectable(index);
    Widget[] parts = w.getChildren().dup;
    updateInputEnabled(w, isEnabled);
    showIcon(parts[0], *item, isEnabled);
    updateCaption(parts[1], item.label);
    updateCaption(
      parts[2], item.size.isNull ? "" : formatByteSize(item.size.get)
    );
    updateCaption(parts[3], item.modTime.isNull
      ? "" : localDateText(item.modTime.get));
    setTextColor(parts[1], isEnabled ? look.text : look.textDimmed);
    foreach (part; parts[2 .. $]) {
      setTextColor(part, isEnabled ? look.textMuted : look.textDimmed);
    }
    // The hover of the entry shown before must not fade out here.
    w.components.stateLook.isChecked = isSelected(index);
    w.components.stateLook.reset(w);
    w.update(WidgetUpdateScope.layout);
  }

  override void onWidgetRecycled(Widget w) {
    fRowIndices.remove(w);
  }

  /// Returns the index of the row that `w` (allowed to be null) shows, or
  /// null.
  Nullable!size_t indexFromWidget(Widget w) {
    if (w !is null) {
      if (size_t* index = w in fRowIndices) {
        return nullable(*index);
      }
    }
    return Nullable!size_t.init;
  }

  /// Marks the selected row among the bound ones.
  void showSelection() {
    foreach (w, index; fRowIndices) {
      showChecked(w, isSelected(index));
    }
  }

private:
  UiSystem fUi;
  const FileDialogModel fModel;
  string fRowName;
  size_t[Widget] fRowIndices;

  bool isSelected(size_t index) const {
    const selected = fModel.getSelectedRow();
    return !selected.isNull && selected.get == index;
  }

  void showIcon(Widget w, in DirItem item, bool isEnabled) {
    if (w.components.icon.setIcon(iconFromItem(item, typeIcons))) {
      w.update(WidgetUpdateScope.visuals);
    }
    setTextColor(w, !isEnabled ? look.textDimmed
      : item.isDir ? look.folderIcon : look.fileIcon);
  }

  static void setTextColor(Widget w, in ThemeColor color) {
    if (assignIfChanged(w.components.textLabel.color, color)) {
      w.update(WidgetUpdateScope.visuals);
    }
  }

  static string localDateText(long unixTime) {
    import std.datetime.systime : Clock;
    import std.datetime.timezone : LocalTime;

    return dateTextFromTime(unixTime, Clock.currTime().year, LocalTime());
  }
}

/// Returns the icon of the first of `typeIcons` that matches the file `item`,
/// or the default one.
VectorIcon iconFromItem(in DirItem item, const(FileTypeIcon)[] typeIcons) {
  import std.algorithm.searching : endsWith;
  import std.uni : toLower;

  if (item.isDir) {
    return folderIcon;
  }
  foreach (ref type; typeIcons) {
    foreach (suffix; type.suffixes) {
      if (item.key.endsWith(suffix.toLower)) {
        return type.icon;
      }
    }
  }
  return fileIcon;
}

/// Builds the hidden card of a file dialog and its nested dialog under
/// `parent`.
FileDialogEntry buildFileDialogTree(
  UiSystem ui, Widget parent, FileDialogSpec spec
) {
  assert(ui !is null, "ui must not be null");
  assert(parent !is null, "parent must not be null");
  auto tree = FileDialogTree(ui, spec);
  return tree.build(parent);
}

private:

float cardWidthFromPreview(bool hasPreview) {
  return look.cardWidth +
    (hasPreview ? look.previewWidth + look.gap : 0.0f);
}

/// Access keys of the fixed captions. The path field and the file types have no
/// caption that could show theirs.
enum char upKey = 'u';
enum char pathKey = 'l'; /// ditto
enum char newFolderKey = 'f'; /// ditto
enum char nameKey = 'n'; /// ditto
enum char filterKey = 't'; /// ditto
enum char hiddenKey = 'h'; /// ditto
enum char cancelKey = 'c'; /// ditto
enum char createKey = 'r'; /// ditto

/// Builds the widgets of one dialog.
struct FileDialogTree {
  this(UiSystem ui, FileDialogSpec spec) {
    assert(ui !is null, "ui must not be null");
    this.ui = ui;
    this.spec = spec;
    events = ui.getEvents().set!FileDialogEvents();
    prefix = spec.prefix;
  }

  FileDialogEntry build(Widget parent) {
    Widget card = buildCard(parent);
    e = new FileDialogEntry(ui, card);
    e.prefix = prefix;
    e.preview = spec.preview;
    e.model.setMode(spec.mode);
    if (spec.mode != FileDialogMode.selectDirectory) {
      e.model.setFilters(spec.filters);
    }
    buildHeader();
    buildPathRow();
    buildBody();
    if (spec.mode == FileDialogMode.saveFile || hasFilters()) {
      buildNameRow();
    }
    buildFooter();
    if (spec.resizable &&
        ui.getWidgetViews().findByName(resizeGripWidgetViewName) !is null) {
      ResizeGripBuilder grip;
      grip.name(prefix ~ "ResizeGrip")
        .minSize(look.cardMinWidth, look.cardMinHeight)
        .event(events.resized)
        .build(ui, e.card);
    }
    addView();
    if (spec.hasNewFolder) {
      buildFolderDialog(parent);
    }
    return e;
  }

private:
  UiSystem ui;
  FileDialogSpec spec;
  FileDialogEvents events;
  string prefix;
  FileDialogEntry e;

  bool hasFilters() const {
    return spec.mode != FileDialogMode.selectDirectory &&
      spec.filters.length != 0;
  }

  /// Initial size is fitted to the window in `fitCardSize`.
  Widget buildCard(Widget parent) {
    const float width = cardWidthFromPreview(spec.preview !is null);
    DialogCardBuilder cb;
    Widget card = cb.name(prefix ~ "Card")
      .size(width, look.cardHeight)
      .minSize(look.cardMinWidth, look.cardMinHeight)
      .build(ui, parent);
    Size size = card.components.size;
    size.margin = Insets.all(look.cardMargin);
    card.update(WidgetUpdateScope.layout);
    return card;
  }

  void buildHeader() {
    DialogHeaderBuilder hb;
    hb.name(prefix ~ "Header")
      .title(orDefault(spec.title, titleFromMode(spec.mode)))
      .closeButtonName(prefix ~ "CloseBtn")
      .closeEvent(events.pressCancel)
      .build(ui, e.card);
  }

  void buildPathRow() {
    Widget row = makeRow(e.card, "PathRow").build();
    makeButton("UpBtn", "Up", events.pressUp)
      .accessKey(upKey)
      .build(ui, row, buttonRect);
    e.pathField = buildField(
      row, "PathField", e.pathText, events.pathEdited
    );
    e.pathField.components.accessKey = AccessKey.focusing(pathKey, null);
    if (spec.hasNewFolder) {
      makeButton("NewFolderBtn", "New folder", events.pressNewFolder)
        .accessKey(newFolderKey)
        .build(ui, row, buttonRect);
    }
  }

  void buildBody() {
    Widget row = WidgetBuilder.make(ui)
      .parent(e.card)
      .name(prefix ~ "Body")
      .fractionWidth(1.0f)
      .fractionHeight(1.0f)
      .minHeight(1.0f)
      .flexRow()
      .gap(look.gap)
      .alignItems(AlignItems.stretch)
      .build();
    buildSidebar(row);
    Widget column = WidgetBuilder.make(ui)
      .parent(row)
      .name(prefix ~ "Files")
      .fractionWidth(1.0f)
      .fractionHeight(1.0f)
      .minWidth(1.0f)
      .flexColumn()
      .gap(look.columnGap)
      .alignItems(AlignItems.stretch)
      .build();
    buildColumnHeaders(column);
    buildList(column);
    if (spec.preview !is null) {
      buildPreview(row);
    }
  }

  void buildSidebar(Widget row) {
    import std.algorithm.searching : canFind;
    import yguilib.internal.user_dirs : defaultPlaces;

    FilePlace[] places = defaultPlaces();
    foreach (ref place; spec.places) {
      if (!places.canFind!(p => p.path == place.path)) {
        places ~= place;
      }
    }
    e.places = places;
    // Scrolls with the wheel if there are many.
    Widget area = WidgetBuilder.make(ui)
      .parent(row)
      .name(prefix ~ "Sidebar")
      .fixedWidth(look.sidebarWidth)
      .scrollableArea()
      .build();
    Widget column = WidgetBuilder.make(ui)
      .parent(area)
      .name(prefix ~ "Places")
      .fixedWidth(look.sidebarWidth)
      .autoHeight()
      .flexColumn()
      .gap(look.placeGap)
      .build();
    foreach (i, ref place; places) {
      e.placeButtons ~= buildPlace(column, i, place);
    }
  }

  Widget buildPlace(Widget column, size_t index, in FilePlace place) {
    import std.conv : to;

    ButtonBuilder b;
    Widget button = b.name(prefix ~ "Place" ~ index.to!string ~ "Btn")
      .style(look.placeStyle())
      .text(place.name)
      .radius(look.placeRadius)
      .padding(look.placePadding.top, look.placePadding.left)
      .fontSize(look.fontSize)
      .sizing(SizeOptions.fixed(look.sidebarWidth, look.placeHeight))
      .options(ControlOptions().withTooltipText(labelFromName(place.path)))
      .hoverColors(
        look.placeStyle().hovered.bg, look.placeStyle().hovered.border
      )
      .activation(ActivationOptions.fromAction(events.pressPlace))
      .build(
        ui, column, RectF(0, 0, look.sidebarWidth, look.placeHeight)
      );
    button.components.textLabel.alignment = TextLabel.Alignment.left;
    return button;
  }

  /// The headers stand above the columns of `FileRowProvider`.
  void buildColumnHeaders(Widget column) {
    const list = VirtListStyle.init;
    const float barWidth = list.scrollbarThickness + list.scrollbarGap;
    Widget row = WidgetBuilder.make(ui)
      .parent(column)
      .name(prefix ~ "Columns")
      .fractionWidth(1.0f)
      .fixedHeight(look.columnHeaderHeight)
      .paddingRight(barWidth)
      .flexRow()
      .gap(look.columnGap)
      .build();
    // The columns are `gap` apart; the headers are nearer to each other.
    const float extra = look.gap - look.columnGap;
    const float edge = list.viewportPadding.right + list.viewportBorderWidth +
      look.rowPadding;
    buildColumnHeader(row, FileSortColumn.name, "Name", SizeOptions()
      .withFractionWidth(1.0f).withMinWidth(1.0f));
    buildColumnHeader(row, FileSortColumn.size, "Size", SizeOptions()
      .withFixedWidth(look.sizeColumnWidth + extra));
    buildColumnHeader(row, FileSortColumn.modified, "Modified", SizeOptions()
      .withFixedWidth(look.dateColumnWidth + extra + edge));
  }

  void buildColumnHeader(
    Widget row, FileSortColumn column, string caption, SizeOptions sizing
  ) {
    ButtonBuilder b;
    const string name = prefix ~ "Sort" ~ caption ~ "Btn";
    Widget button = b.name(name)
      .text(caption)
      .radius(look.columnHeaderRadius)
      .padding(look.columnHeaderPadding.top, look.columnHeaderPadding.left)
      .fontSize(look.fontSize)
      .sizing(sizing.withFixedHeight(look.columnHeaderHeight))
      .activation(ActivationOptions.fromAction(eventFromColumn(column)))
      .build(ui, row, RectF(0, 0, 1, look.columnHeaderHeight));
    // The caption is aligned like the values below it, the arrow is opposite.
    const bool isLeft = column == FileSortColumn.name;
    button.components.textLabel.alignment =
      isLeft ? TextLabel.Alignment.left : TextLabel.Alignment.right;
    auto arrowBuilder = WidgetBuilder.make(ui)
      .parent(button)
      .name(name ~ "Arrow")
      .fixedSize(look.sortIcon.size, look.sortIcon.size);
    arrowBuilder = isLeft
      ? arrowBuilder.anchorRight(0.0f) : arrowBuilder.anchorLeft(0.0f);
    Widget arrow = arrowBuilder
      .anchorTop(
        (look.columnHeaderHeight - look.sortIcon.size) * 0.5f -
          look.columnHeaderPadding.top
      )
      .visible(false)
      .text("")
      .textColor(look.textMuted)
      .build();
    arrow.components.icon = new IconComponent();
    arrow.components.icon.style = look.sortIcon;
    e.sortArrows[column] = arrow;
  }

  EventId eventFromColumn(FileSortColumn column) const {
    final switch (column) {
    case FileSortColumn.name:
      return events.sortByName;
    case FileSortColumn.size:
      return events.sortBySize;
    case FileSortColumn.modified:
      return events.sortByModified;
    }
  }

  void buildList(Widget column) {
    e.rows = new FileRowProvider(ui, e.model, prefix ~ "Row");
    e.rows.typeIcons = spec.typeIcons;
    VirtListBuilder b;
    e.list = b.name(prefix ~ "List")
      .model(e.listModel)
      .provider(e.rows)
      .event(events.listMoved)
      .gap(0.0f)
      .defaultItemSize(look.rowHeight)
      .stretchCrossAxis(true)
      .crossScrollbar(false)
      .sizing(SizeOptions()
        .withFractionWidth(1.0f)
        .withFractionHeight(1.0f)
        .withMinWidth(1.0f)
        .withMinHeight(1.0f))
      .build(ui, column, RectF(0, 0, look.cardWidth, look.cardHeight));
    e.list.components.focus = new Focus();
    e.list.components.keyEvents = listKeys();
    auto view = findWidgetView!VirtListWidgetView(ui, virtListWidgetViewName);
    assert(view !is null, "call registerVirtList first");
    e.viewport = view.viewport(e.list);
  }

  KeyEvents listKeys() {
    auto keys = new KeyEvents();
    // Before `KeyActivationSystem` gives Enter to the default button.
    keys.capturesFocused = true;
    void bind(Keycode key, Scancode code, EventId id, bool repeats) {
      keys.bindings ~= KeyEvents.Binding(
        KeyChord(key, code, Keymod.none), id, repeats
      );
    }

    bind(Keycode.up, Scancode.up, events.keyUp, true);
    bind(Keycode.down, Scancode.down, events.keyDown, true);
    bind(Keycode.pageup, Scancode.pageup, events.keyPageUp, true);
    bind(Keycode.pagedown, Scancode.pagedown, events.keyPageDown, true);
    bind(Keycode.home, Scancode.home, events.keyHome, false);
    bind(Keycode.end, Scancode.end, events.keyEnd, false);
    bind(Keycode.return_, Scancode.return_, events.keyEnter, false);
    bind(Keycode.kpEnter, Scancode.kpEnter, events.keyEnter, false);
    bind(Keycode.backspace, Scancode.backspace, events.pressUp, false);
    keys.typed = events.keyTyped;
    return keys;
  }

  void buildPreview(Widget row) {
    e.previewPane = WidgetBuilder.make(ui)
      .parent(row)
      .name(prefix ~ "Preview")
      .fixedWidth(look.previewWidth)
      .fractionHeight(1.0f)
      .paddingAll(look.gap)
      .flexColumn()
      .gap(look.gap)
      .alignItems(AlignItems.stretch)
      .clipChildren(true)
      .bg(look.previewBg)
      .border(look.previewBorder)
      .borderWidth(1.0f)
      .build();
    spec.preview.build(ui, e.previewPane);
  }

  void buildNameRow() {
    Widget row = makeRow(e.card, "NameRow")
      .justify(JustifyContent.end)
      .build();
    if (spec.mode == FileDialogMode.saveFile) {
      Widget label = makeLabel(ui, row, prefix ~ "NameLabel", look.text)
        .text("Name:")
        .build();
      e.nameField = buildField(
        row, "NameField", e.nameText, events.nameEdited
      );
      label.components.accessKey = AccessKey.focusing(nameKey, e.nameField);
    }
    if (hasFilters()) {
      buildFilterBox(row);
    }
  }

  void buildFilterBox(Widget row) {
    e.filterModel.edit();
    foreach (ref filter; spec.filters) {
      e.filterModel.items ~= filter.getCaption();
    }
    e.filterModel.commit();
    auto tracker = ModelTracker!ComboBoxModel(e.filterModel);
    ComboBoxBuilder b;
    Widget box = b.name(prefix ~ "FilterBox")
      .tracker(tracker)
      .changedEvent(events.filterChanged)
      .sizing(SizeOptions.fixed(look.filterWidth, look.buttonHeight))
      .build(ui, row, RectF(0, 0, look.filterWidth, look.buttonHeight));
    box.components.accessKey = AccessKey.activating(filterKey, null);
  }

  void buildFooter() {
    Widget row = makeRow(e.card, "Footer").build();
    CheckboxBuilder cb;
    cb.name(prefix ~ "HiddenBox")
      .text("Show hidden")
      .fontSize(look.fontSize)
      .model(e.hiddenModel)
      .activation(ActivationOptions.fromAction(events.toggleHidden))
      .accessKey(hiddenKey)
      .build(ui, row, RectF(0, 0, 0, 0));
    e.status = makeLabel(ui, row, prefix ~ "Status", look.textMuted)
      .fractionWidth(1.0f)
      .minWidth(1.0f)
      .build();
    makeButton("CancelBtn", "Cancel", events.pressCancel)
      .accessKey(cancelKey)
      .build(ui, row, buttonRect);
    const string caption =
      orDefault(spec.acceptText, acceptTextFromMode(spec.mode));
    ButtonBuilder accept =
      makeButton("AcceptBtn", caption, events.pressAccept);
    const char key = acceptKeyFromCaption(caption);
    if (key != '\0') {
      accept.accessKey(key);
    }
    accept.defaultButton(true).build(ui, row, buttonRect);
  }

  /// Makes the card the root of the view and adds its keys.
  void addView() {
    Widget card = e.card;
    card.components.view = new ViewComponent();
    card.components.view.widgetViewName = fileDialogWidgetViewName;
    card.components.view.declaredEvents ~= events.result.id;
    card.components.viewArgs = new ViewArguments();
    card.components.viewArgs.events.set(events.result.id, spec.resultEvent);
    auto keys = new KeyEvents();
    keys.worksUnfocused = true;
    keys.bindings = [KeyEvents.Binding(
      KeyChord(Keycode.h, Scancode.h, Keymod.ctrl), events.toggleHidden, false
    )];
    card.components.keyEvents = keys;
    card.update(WidgetUpdateScope.parentView);
  }

  void buildFolderDialog(Widget parent) {
    DialogCardBuilder cb;
    Widget card = cb.name(prefix ~ "FolderCard")
      .autoSize(look.newFolderWidth)
      .build(ui, parent);
    card.components.size.maxWidth = look.newFolderWidth;
    e.folderCard = card;
    DialogHeaderBuilder hb;
    hb.name(prefix ~ "FolderHeader")
      .title("New folder")
      .closeButtonName(prefix ~ "FolderCloseBtn")
      .closeEvent(events.pressCancelFolder)
      .build(ui, card);
    e.folderPlace = makeLabel(
      ui, card, prefix ~ "FolderPlace", look.textMuted
    ).build();

    Widget row = makeRow(card, "FolderNameRow").build();
    Widget label = makeLabel(ui, row, prefix ~ "FolderNameLabel", look.text)
      .text("Name:")
      .build();
    e.folderField = buildField(
      row, "FolderNameField", e.folderName, events.folderNameEdited
    );
    label.components.accessKey = AccessKey.focusing(nameKey, e.folderField);
    e.folderError = makeLabel(
      ui, card, prefix ~ "FolderError", look.errorText
    ).visible(false).build();

    Widget buttons = makeRow(card, "FolderButtons")
      .justify(JustifyContent.end)
      .build();
    makeButton("FolderCancelBtn", "Cancel", events.pressCancelFolder)
      .accessKey(cancelKey)
      .build(ui, buttons, buttonRect);
    makeButton("FolderCreateBtn", "Create", events.pressCreateFolder)
      .accessKey(createKey)
      .defaultButton(true)
      .build(ui, buttons, buttonRect);
  }

  /// A row over the whole width of a card.
  WidgetBuilder makeRow(Widget card, string suffix) {
    return WidgetBuilder.make(ui)
      .parent(card)
      .name(prefix ~ suffix)
      .fractionWidth(1.0f)
      .autoHeight()
      .flexRow()
      .gap(look.gap)
      .alignItems(AlignItems.center);
  }

  enum buttonRect = RectF(0, 0, look.buttonMinWidth, look.buttonHeight);

  ButtonBuilder makeButton(string suffix, string caption, EventId event) {
    ButtonBuilder b;
    b.name(prefix ~ suffix)
      .text(caption)
      .sizing(SizeOptions()
        .withAutoWidth()
        .withMinWidth(look.buttonMinWidth)
        .withFixedHeight(look.buttonHeight))
      .activation(ActivationOptions.fromAction(event));
    return b;
  }

  Widget buildField(
    Widget row, string suffix, TextEditModel model, EventId edited
  ) {
    auto tracker = ModelTracker!TextEditModel(model);
    TextInputBuilder b;
    return b.name(prefix ~ suffix)
      .tracker(tracker)
      .editedEvent(edited)
      .sizing(SizeOptions()
        .withFractionWidth(1.0f)
        .withMinWidth(1.0f)
        .withFixedHeight(look.fieldHeight))
      .build(ui, row, RectF(0, 0, look.buttonMinWidth, look.fieldHeight));
  }
}

string titleFromMode(FileDialogMode mode) {
  final switch (mode) {
  case FileDialogMode.openFile:
    return "Open file";
  case FileDialogMode.saveFile:
    return "Save file";
  case FileDialogMode.selectDirectory:
    return "Select directory";
  }
}

string acceptTextFromMode(FileDialogMode mode) {
  final switch (mode) {
  case FileDialogMode.openFile:
    return "Open";
  case FileDialogMode.saveFile:
    return "Save";
  case FileDialogMode.selectDirectory:
    return "Select";
  }
}

/// Returns the first letter or digit of `caption` that is no other access key
/// of the dialog, or '\0'.
char acceptKeyFromCaption(string caption) {
  import std.algorithm.searching : canFind;
  import std.ascii : isAlphaNum, toLower;
  import std.string : representation;

  static immutable char[] taken = [
    upKey, pathKey, newFolderKey, nameKey, filterKey, hiddenKey, cancelKey
  ];
  foreach (c; caption.representation) {
    const char key = cast(char) toLower(c);
    if (isAlphaNum(key) && !taken.canFind(key)) {
      return key;
    }
  }
  return '\0';
}

VectorIcon arrowFromSort(bool descending) {
  return descending
    ? incArrowIcon(Axis.of(FlexDirection.column))
    : decArrowIcon(Axis.of(FlexDirection.column));
}

/// Shows `w`, which has a `StateLook`, as checked or not.
void showChecked(Widget w, bool checked) {
  if (assignIfChanged(w.components.stateLook.isChecked, checked)) {
    w.update(WidgetUpdateScope.visuals);
  }
}

/// A one-line label sized to its text.
WidgetBuilder makeLabel(
  UiSystem ui, Widget parent, string name, in ThemeColor color
) {
  return WidgetBuilder.make(ui)
    .parent(parent)
    .name(name)
    .autoSize()
    .text("")
    .textColor(color)
    .fontSize(look.fontSize);
}

/// An icon without a glyph.
Widget buildIcon(
  UiSystem ui, Widget parent, string name, in IconStyle style
) {
  Widget icon = WidgetBuilder.make(ui)
    .parent(parent)
    .name(name)
    .fixedSize(style.size, style.size)
    .text("")
    .build();
  icon.components.icon = new IconComponent();
  icon.components.icon.style = style;
  return icon;
}

unittest {
  import yguilib.controls.file_dialog : videoFileIcon;

  const types = [
    FileTypeIcon([".MKV", ".mov"], videoFileIcon),
    FileTypeIcon([".mkv"], folderIcon),
  ];
  assert(iconFromItem(DirItem.withName("a.mkv", false), types) ==
    videoFileIcon);
  assert(iconFromItem(DirItem.withName("A.MOV", false), types) ==
    videoFileIcon);
  assert(iconFromItem(DirItem.withName("a.txt", false), types) == fileIcon);
  assert(iconFromItem(DirItem.withName("a.mkv", true), types) == folderIcon);
}

unittest {
  assert(acceptKeyFromCaption("Open") == 'o');
  assert(acceptKeyFromCaption("Choose") == 'o');
  assert(acceptKeyFromCaption("Hut") == '\0');
  assert(acceptKeyFromCaption("") == '\0');
}

unittest {
  auto m = new FileDialogModel();
  assert(statusFromModel(m) == StatusText("", false));
  m.startReading();
  assert(statusFromModel(m) == StatusText("Reading...", false));
  m.showListing("/data", null);
  assert(statusFromModel(m) == StatusText("No matching files", false));
  m.failReading("No permission");
  assert(statusFromModel(m) == StatusText("No permission", true));
  m.setNotice("Enter a name");
  assert(statusFromModel(m) == StatusText("Enter a name", true));
}
