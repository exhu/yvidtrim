/**
 * file_dialog_model.d - State of a file dialog (`FileDialogModel`) and the pure
 * functions behind it: filtering, sorting, search, texts and typed names.
 */
module yguilib.controls.internal.file_dialog_model;

import std.datetime.timezone : TimeZone;
import std.typecons : Nullable, nullable;
import yguilib.controls.file_dialog : FileDialogMode, FileFilter;
import yguilib.internal.dir_reader : DirItem;
import yguilib.model : VersionedModel;

package(yguilib):

/// Column the rows are sorted by.
enum FileSortColumn {
  name,
  size,
  modified,
}

/// What the dialog knows about its directory.
enum FileDialogStatus {
  /// The entries are those of the directory.
  ready,
  /// A directory is being read; the entries are still the old ones.
  reading,
  /// Reading failed (`getErrorText`); the entries are still the old ones.
  failed,
}

/// Which entries are shown, and in what order.
struct FileRowOptions {
  FileDialogMode mode;
  /// Globs for files; ignored when selecting a directory.
  const(string)[] patterns;
  bool showHidden;
  FileSortColumn sortColumn;
  bool sortDescending;
}

/**
 * State of one file dialog. Only its controller writes it. Rows are the entries
 * shown, in order. The selection follows its entry by name when the rows change
 * and is cleared if the entry is no longer shown. Main-thread only.
 */
final class FileDialogModel : VersionedModel {
  FileDialogMode getMode() const {
    return fMode;
  }

  /// Absolute path of the shown directory; empty before the first
  /// `showListing`.
  string getDirectory() const {
    return fDirectory;
  }

  /// All entries of the directory, in no particular order.
  const(DirItem)[] getEntries() const {
    return fEntries;
  }

  /// Indices into `getEntries()` of the shown entries, from top to bottom.
  const(size_t)[] getRows() const {
    return fRows;
  }

  /// Returns the entry shown in `row`, which must exist.
  ref const(DirItem) entryFromRow(size_t row) const {
    return fEntries[fRows[row]];
  }

  /// Returns the absolute path of the entry shown in `row`.
  string pathFromRow(size_t row) const {
    import std.path : buildPath;

    return buildPath(fDirectory, entryFromRow(row).name);
  }

  /// False for files when selecting a directory.
  bool isRowSelectable(size_t row) const {
    return fMode != FileDialogMode.selectDirectory || entryFromRow(row).isDir;
  }

  /// Number of rows that can be selected; they come first.
  size_t getSelectableCount() const {
    size_t count = fRows.length;
    while (count > 0 && !isRowSelectable(count - 1)) {
      count -= 1;
    }
    return count;
  }

  /// Returns the selected row, or null if there is none.
  Nullable!size_t getSelectedRow() const {
    return fSelectedRow;
  }

  FileSortColumn getSortColumn() const {
    return fSortColumn;
  }

  bool getSortDescending() const {
    return fSortDescending;
  }

  const(FileFilter)[] getFilters() const {
    return fFilters;
  }

  /// Index into `getFilters()`; 0 if there are no filters.
  size_t getFilterIndex() const {
    return fFilterIndex;
  }

  bool getShowHidden() const {
    return fShowHidden;
  }

  FileDialogStatus getStatus() const {
    return fStatus;
  }

  /// Why reading failed; null unless the status is `failed`.
  string getErrorText() const {
    return fErrorText;
  }

  /// What the user has to correct before accepting; null for nothing.
  string getNotice() const {
    return fNotice;
  }

  /// `text` is allowed to be null (no notice).
  void setNotice(string text) {
    if (fNotice == text) {
      return;
    }
    edit();
    fNotice = text;
    commit();
  }

  void setMode(FileDialogMode mode) {
    if (fMode == mode) {
      return;
    }
    edit();
    fMode = mode;
    refreshRows(selectedName());
    commit();
  }

  /// Sets the filters and chooses the first one.
  void setFilters(const(FileFilter)[] filters) {
    if (fFilters == filters && fFilterIndex == 0) {
      return;
    }
    edit();
    fFilters = filters;
    fFilterIndex = 0;
    refreshRows(selectedName());
    commit();
  }

  /// `index` must be an index into `getFilters()`.
  void setFilterIndex(size_t index) {
    assert(index < fFilters.length, "no such filter");
    if (fFilterIndex == index) {
      return;
    }
    edit();
    fFilterIndex = index;
    refreshRows(selectedName());
    commit();
  }

  void setShowHidden(bool value) {
    if (fShowHidden == value) {
      return;
    }
    edit();
    fShowHidden = value;
    refreshRows(selectedName());
    commit();
  }

  /// Sorts by `column`: ascending, or reversed if it already is the sort
  /// column.
  void toggleSort(FileSortColumn column) {
    edit();
    fSortDescending = fSortColumn == column && !fSortDescending;
    fSortColumn = column;
    refreshRows(selectedName());
    commit();
  }

  /// Selects `row`, or nothing if it is null. Ignored if the row is not
  /// selectable.
  void setSelectedRow(Nullable!size_t row) {
    assert(row.isNull || row.get() < fRows.length, "no such row");
    if (fSelectedRow == row || !row.isNull && !isRowSelectable(row.get())) {
      return;
    }
    edit();
    fSelectedRow = row;
    commit();
  }

  /// Selects the entry called `name` (its real name). Returns false, keeping
  /// the selection, if it is not shown or not selectable.
  bool selectName(string name) {
    const Nullable!size_t row = selectableRowFromName(name);
    if (row.isNull) {
      return false;
    }
    setSelectedRow(row);
    return true;
  }

  /// Returns the first selectable row whose name starts with `prefix`,
  /// ignoring case, or null.
  Nullable!size_t selectableRowFromPrefix(string prefix) const {
    Nullable!size_t row = rowFromPrefix(fEntries, fRows, prefix);
    // Directories come first: after a file there is none left to find.
    return !row.isNull && isRowSelectable(row.get())
      ? row
      : Nullable!size_t.init;
  }

  /// A read has started.
  void startReading() {
    setStatus(FileDialogStatus.reading, null);
  }

  /// Reading failed; `errorText` tells the user why.
  void failReading(string errorText) {
    assert(errorText.length != 0, "errorText must not be empty");
    setStatus(FileDialogStatus.failed, errorText);
  }

  /// Reading succeeded. The selection is kept only if `directory` is the one
  /// already shown.
  void showListing(string directory, const(DirItem)[] entries) {
    const string name = directory == fDirectory ? selectedName() : null;
    edit();
    fDirectory = directory;
    fEntries = entries;
    fStatus = FileDialogStatus.ready;
    fErrorText = null;
    refreshRows(name);
    commit();
  }

private:
  void setStatus(FileDialogStatus status, string errorText) {
    if (fStatus == status && fErrorText == errorText) {
      return;
    }
    edit();
    fStatus = status;
    fErrorText = errorText;
    commit();
  }

  /// Returns the real name of the selected entry, or null.
  string selectedName() const {
    return fSelectedRow.isNull ? null : entryFromRow(fSelectedRow.get()).name;
  }

  /// Computes the rows again and selects `name` (null for none) if possible.
  void refreshRows(string name) {
    FileRowOptions options;
    options.mode = fMode;
    options.patterns = fFilters.length != 0
      ? fFilters[fFilterIndex].patterns
      : null;
    options.showHidden = fShowHidden;
    options.sortColumn = fSortColumn;
    options.sortDescending = fSortDescending;
    fRows = rowsFromEntries(fEntries, options);
    fSelectedRow = selectableRowFromName(name);
  }

  Nullable!size_t selectableRowFromName(string name) const {
    // No entry has an empty name.
    foreach (row; 0 .. fRows.length) {
      if (entryFromRow(row).name == name) {
        return isRowSelectable(row) ? nullable(row) : Nullable!size_t.init;
      }
    }
    return Nullable!size_t.init;
  }

  FileDialogMode fMode;
  string fDirectory;
  const(DirItem)[] fEntries;
  size_t[] fRows;
  Nullable!size_t fSelectedRow;
  FileSortColumn fSortColumn;
  bool fSortDescending;
  const(FileFilter)[] fFilters;
  size_t fFilterIndex;
  bool fShowHidden;
  FileDialogStatus fStatus;
  string fErrorText;
  string fNotice;
}

/// State of the dialog that asks for the name of a new folder, without the
/// name. Only the controller writes it. Main-thread only.
final class NewFolderModel : VersionedModel {
  /// Absolute path of the directory that gets the folder.
  string getDirectory() const {
    return fDirectory;
  }

  /// Why the folder was not created; null if there is no error.
  string getErrorText() const {
    return fErrorText;
  }

  /// `errorText` is allowed to be null.
  void setState(string directory, string errorText) {
    if (fDirectory == directory && fErrorText == errorText) {
      return;
    }
    edit();
    fDirectory = directory;
    fErrorText = errorText;
    commit();
  }

private:
  string fDirectory;
  string fErrorText;
}

/// Returns the indices of the entries to show, in order.
size_t[] rowsFromEntries(
  const(DirItem)[] entries, in FileRowOptions options
) {
  import std.algorithm.sorting : sort;

  const bool allFiles = options.mode == FileDialogMode.selectDirectory;
  const dstring[] patterns = allFiles
    ? null
    : foldedPatterns(options.patterns);
  size_t[] rows;
  foreach (i, ref entry; entries) {
    if (!options.showHidden && isHiddenName(entry.name)) {
      continue;
    }
    if (entry.isDir || matchesPatterns(entry.key, patterns)) {
      rows ~= i;
    }
  }
  rows.sort!((a, b) => comesBefore(entries, a, b, options));
  return rows;
}

bool isHiddenName(string name) {
  return name.length != 0 && name[0] == '.';
}

/// Returns the first row whose name starts with `prefix`, ignoring case, or
/// null. An empty prefix finds nothing.
Nullable!size_t rowFromPrefix(
  const(DirItem)[] entries, const(size_t)[] rows, string prefix
) {
  import std.algorithm.searching : startsWith;
  import std.uni : toLower;

  if (prefix.length != 0) {
    const string key = prefix.toLower;
    foreach (row, index; rows) {
      if (entries[index].key.startsWith(key)) {
        return nullable(row);
      }
    }
  }
  return Nullable!size_t.init;
}

/// Returns a size like `17 B`, `3 KB` or `1.2 GB` (units of 1024).
string sizeTextFromBytes(ulong bytes) {
  import std.algorithm.searching : endsWith;
  import std.format : format;

  static immutable string[] units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"];
  double value = bytes;
  size_t unit = 0;
  // Not 1024: `1023.7 KB` would be rounded to `1024 KB`.
  while (value >= 1023.5 && unit + 1 < units.length) {
    value /= 1024;
    unit += 1;
  }
  string text = format("%.*f", value < 9.95 ? 1 : 0, value);
  if (text.endsWith(".0")) {
    text = text[0 .. $ - 2];
  }
  return text ~ " " ~ units[unit];
}

/// Returns the date of `unixTime` in `zone`: `12-24` in `currentYear`, else
/// `2025-12-24`.
string dateTextFromTime(
  long unixTime, int currentYear, immutable TimeZone zone
) {
  import std.datetime.systime : SysTime;
  import std.format : format;

  assert(zone !is null, "zone must not be null");
  const time = SysTime.fromUnixTime(unixTime, zone);
  const string day = format("%02d-%02d", cast(int) time.month, time.day);
  return time.year == currentYear ? day : format("%04d-%s", time.year, day);
}

/// Returns why `name` cannot name a new file or directory, or null if it can.
string errorFromNewName(string name) {
  import std.algorithm.searching : canFind;
  import std.string : representation, strip;

  if (name.strip.length == 0) {
    return "Enter a name";
  }
  if (name == "." || name == "..") {
    return "This name is reserved";
  }
  if (name.representation.canFind('/')) {
    return "A name cannot contain /";
  }
  if (name.representation.canFind('\0')) {
    return "A name cannot contain a null character";
  }
  return null;
}

/**
 * Returns `name` with the first suffix of `filter` if no pattern of it matches,
 * else `name`. The suffix comes from the first pattern like `*.mkv`; without
 * one the name is not changed.
 */
string nameWithFilterSuffix(string name, in FileFilter filter) {
  import std.algorithm.searching : startsWith;
  import std.string : indexOfAny;
  import std.uni : toLower;

  if (matchesPatterns(name.toLower, foldedPatterns(filter.patterns))) {
    return name;
  }
  foreach (pattern; filter.patterns) {
    if (pattern.startsWith("*.") && pattern.length > 2 &&
        pattern[1 .. $].indexOfAny("*?[]{}") < 0) {
      return name ~ pattern[1 .. $];
    }
  }
  return name;
}

/**
 * Returns the absolute, normalized path for text typed by the user: relative to
 * `directory`, or to `home` if it starts with `~/` (or is `~`). `..` is resolved
 * without looking at symlinks. Empty text is `directory`; both directories must
 * be absolute.
 */
string pathFromTyped(string typed, string directory, string home) {
  import std.algorithm.searching : startsWith;
  import std.path : buildPath, isAbsolute;
  import yguilib.internal.dir_reader : normalizedPath;

  assert(isAbsolute(directory), "directory must be absolute");
  assert(isAbsolute(home), "home must be absolute");
  if (typed == "~" || typed.startsWith("~/")) {
    return normalizedPath(home ~ "/" ~ typed[1 .. $]);
  }
  return normalizedPath(buildPath(directory, typed));
}

private:

/// `globMatch` ignores only the case of ASCII letters, and `?` is one code unit:
/// so match lower case code points.
dstring[] foldedPatterns(const(string)[] patterns) {
  import std.algorithm.iteration : map;
  import std.array : array;
  import std.uni : toLower;
  import std.utf : toUTF32;

  return patterns.map!(p => p.toLower.toUTF32).array;
}

/// True if there are no patterns, or if `key` (in lower case) matches one.
bool matchesPatterns(string key, const(dstring)[] patterns) {
  import std.algorithm.searching : any;
  import std.path : CaseSensitive, globMatch;
  import std.utf : byDchar;

  return patterns.length == 0 ||
    patterns.any!(p => globMatch!(CaseSensitive.yes)(key.byDchar, p));
}

/// Order of the entries `a` and `b`: directories first, then the sort column.
/// Equal ones are in ascending order of their names.
bool comesBefore(
  const(DirItem)[] entries, size_t a, size_t b, in FileRowOptions options
) {
  const x = &entries[a];
  const y = &entries[b];
  if (x.isDir != y.isDir) {
    return x.isDir;
  }
  int order;
  final switch (options.sortColumn) {
  case FileSortColumn.name:
    order = orderOf(x.key, y.key);
    break;
  case FileSortColumn.size:
    order = orderOfNullables(x.size, y.size);
    break;
  case FileSortColumn.modified:
    order = orderOfNullables(x.modTime, y.modTime);
    break;
  }
  if (order != 0) {
    return options.sortDescending ? order > 0 : order < 0;
  }
  if (x.key != y.key) {
    return x.key < y.key;
  }
  return x.name != y.name ? x.name < y.name : a < b;
}

int orderOf(T)(in T a, in T b) {
  return a < b ? -1 : a > b ? 1 : 0;
}

/// Null is less than any value.
int orderOfNullables(T)(in Nullable!T a, in Nullable!T b) {
  if (a.isNull || b.isNull) {
    return orderOf(!a.isNull, !b.isNull);
  }
  return orderOf(a.get(), b.get());
}

version (unittest) {
  DirItem fileForTest(string name, ulong size, long modTime) {
    auto item = DirItem.withName(name, false);
    item.size = nullable(size);
    item.modTime = nullable(modTime);
    return item;
  }

  DirItem dirForTest(string name, long modTime) {
    auto item = DirItem.withName(name, true);
    item.modTime = nullable(modTime);
    return item;
  }

  /// Labels of the shown rows.
  string[] labelsFromRows(const(DirItem)[] entries, const(size_t)[] rows) {
    string[] labels;
    foreach (index; rows) {
      labels ~= entries[index].label;
    }
    return labels;
  }

  const(DirItem)[] entriesForTest() {
    return [
      fileForTest("beta.mkv", 10, 300),
      fileForTest(".hidden.mkv", 1, 1),
      dirForTest("Zoo", 5),
      fileForTest("Alpha.MOV", 30, 100),
      dirForTest("art", 9),
      dirForTest(".git", 7),
      fileForTest("alpha.txt", 10, 200),
      DirItem.withName("broken", false),
    ];
  }
}

// Filtering by hidden, patterns and mode.
unittest {
  const entries = entriesForTest();
  FileRowOptions options;
  string[] shown() {
    return labelsFromRows(entries, rowsFromEntries(entries, options));
  }

  assert(shown() == [
    "art", "Zoo", "Alpha.MOV", "alpha.txt", "beta.mkv", "broken"
  ]);
  options.patterns = ["*.mov", "*.MKV"];
  assert(shown() == ["art", "Zoo", "Alpha.MOV", "beta.mkv"]);
  options.showHidden = true;
  assert(shown() == [
    ".git", "art", "Zoo", ".hidden.mkv", "Alpha.MOV", "beta.mkv"
  ]);
  options.showHidden = false;
  options.mode = FileDialogMode.selectDirectory;
  assert(shown().length == 6);
  options.mode = FileDialogMode.saveFile;
  assert(shown().length == 4);

  // Letters outside ASCII ignore case too, and `?` is one character.
  const other = [DirItem.withName("ÉTÉ.mkv", false)];
  options.patterns = ["été.*"];
  assert(rowsFromEntries(other, options).length == 1);
  options.patterns = ["?t?.mkv"];
  assert(rowsFromEntries(other, options).length == 1);
}

// Sorting: directories first in both directions, ties by name.
unittest {
  const entries = entriesForTest();
  FileRowOptions options;
  string[] sorted(FileSortColumn column, bool descending) {
    options.sortColumn = column;
    options.sortDescending = descending;
    return labelsFromRows(entries, rowsFromEntries(entries, options));
  }

  assert(sorted(FileSortColumn.name, true) == [
    "Zoo", "art", "broken", "beta.mkv", "alpha.txt", "Alpha.MOV"
  ]);
  assert(sorted(FileSortColumn.size, false) == [
    "art", "Zoo", "broken", "alpha.txt", "beta.mkv", "Alpha.MOV"
  ]);
  assert(sorted(FileSortColumn.size, true) == [
    "art", "Zoo", "Alpha.MOV", "alpha.txt", "beta.mkv", "broken"
  ]);
  assert(sorted(FileSortColumn.modified, false) == [
    "Zoo", "art", "broken", "Alpha.MOV", "alpha.txt", "beta.mkv"
  ]);

  // Names that differ only in case have a fixed order.
  const same = [fileForTest("b", 1, 1), fileForTest("B", 1, 1)];
  assert(rowsFromEntries(same, FileRowOptions.init) == [1, 0]);
}

// Prefix search ignores case and returns rows, not entries.
unittest {
  const entries = entriesForTest();
  const rows = rowsFromEntries(entries, FileRowOptions.init);
  assert(rowFromPrefix(entries, rows, "z").get() == 1);
  assert(rowFromPrefix(entries, rows, "ALPHA.t").get() == 3);
  assert(rowFromPrefix(entries, rows, "a").get() == 0);
  assert(rowFromPrefix(entries, rows, ".g").isNull);
  assert(rowFromPrefix(entries, rows, "").isNull);
}

unittest {
  assert(sizeTextFromBytes(0) == "0 B");
  assert(sizeTextFromBytes(1023) == "1023 B");
  assert(sizeTextFromBytes(1024) == "1 KB");
  assert(sizeTextFromBytes(3 * 1024 + 10) == "3 KB");
  assert(sizeTextFromBytes(1536) == "1.5 KB");
  assert(sizeTextFromBytes(10_200) == "10 KB");
  assert(sizeTextFromBytes(1024 * 1024 - 1) == "1 MB");
  assert(sizeTextFromBytes(1_288_490_189) == "1.2 GB");
  assert(sizeTextFromBytes(ulong.max) == "16 EB");
}

unittest {
  import core.time : hours;
  import std.datetime.timezone : SimpleTimeZone, UTC;

  // 2023-12-31 23:30 UTC.
  enum long time = 1_704_065_400;
  assert(dateTextFromTime(time, 2023, UTC()) == "12-31");
  assert(dateTextFromTime(time, 2024, UTC()) == "2023-12-31");
  immutable zone = new immutable SimpleTimeZone(1.hours);
  assert(dateTextFromTime(time, 2024, zone) == "01-01");
}

unittest {
  assert(errorFromNewName("clip.mkv") is null);
  assert(errorFromNewName(".hidden") is null);
  assert(errorFromNewName("...") is null);
  foreach (name; ["", "  ", ".", "..", "a/b", "/", "a\0b"]) {
    assert(errorFromNewName(name).length != 0);
  }
}

unittest {
  const video = FileFilter("Video", ["*.mov", "*.mkv"]);
  assert(nameWithFilterSuffix("clip", video) == "clip.mov");
  assert(nameWithFilterSuffix("clip.MKV", video) == "clip.MKV");
  assert(nameWithFilterSuffix("clip.txt", video) == "clip.txt.mov");
  assert(nameWithFilterSuffix("clip", FileFilter("All", ["*"])) == "clip");
  assert(nameWithFilterSuffix("clip", FileFilter("All")) == "clip");
  const odd = FileFilter("Odd", ["img*", "*.m?v", "*.tar.gz"]);
  assert(nameWithFilterSuffix("clip", odd) == "clip.tar.gz");
  assert(nameWithFilterSuffix("a", FileFilter("Odd", ["img*"])) == "a");
}

unittest {
  string path(string typed) {
    return pathFromTyped(typed, "/data/clips", "/home/me");
  }

  assert(path("") == "/data/clips");
  assert(path("raw/") == "/data/clips/raw");
  assert(path("..") == "/data");
  assert(path("../../../..") == "/");
  assert(path("./a/../b") == "/data/clips/b");
  assert(path("/etc//x/") == "/etc/x");
  assert(path("~") == "/home/me");
  assert(path("~/Videos/..//a") == "/home/me/a");
  assert(path("~user") == "/data/clips/~user");
  assert(path("a\xff") == "/data/clips/a\xff");
  assert(pathFromTyped("~//x", "/", "/") == "/x");
}

// The selection follows its entry and is cleared when it is not shown.
unittest {
  auto m = new FileDialogModel();
  m.setFilters([FileFilter("All", ["*"]), FileFilter("Mkv", ["*.mkv"])]);
  m.showListing("/data", entriesForTest());
  assert(m.getSelectedRow().isNull);
  assert(m.selectName("beta.mkv"));
  assert(m.getSelectedRow().get() == 4);
  assert(m.pathFromRow(4) == "/data/beta.mkv");
  m.toggleSort(FileSortColumn.name);
  assert(m.getSortDescending() && m.getSelectedRow().get() == 3);
  m.toggleSort(FileSortColumn.size);
  assert(!m.getSortDescending() && m.getSelectedRow().get() == 4);
  m.setFilterIndex(1);
  assert(m.getRows().length == 3 && m.getSelectedRow().get() == 2);
  m.setShowHidden(true);
  assert(m.entryFromRow(m.getSelectedRow().get()).name == "beta.mkv");

  assert(m.selectName(".hidden.mkv"));
  m.setShowHidden(false);
  assert(m.getSelectedRow().isNull);
  assert(!m.selectName(".hidden.mkv") && !m.selectName(""));
  m.setFilterIndex(0);
  assert(m.selectName("alpha.txt"));
  m.setFilterIndex(1);
  assert(m.getSelectedRow().isNull);
}

// The same directory keeps the selection when read again, another does not.
unittest {
  auto m = new FileDialogModel();
  m.showListing("/data", entriesForTest());
  assert(m.selectName("art"));
  m.startReading();
  assert(m.getStatus() == FileDialogStatus.reading);
  m.showListing("/data", dirForTest("aaa", 1) ~ entriesForTest());
  assert(m.getStatus() == FileDialogStatus.ready);
  assert(m.getSelectedRow().get() == 1);
  m.showListing("/other", entriesForTest());
  assert(m.getSelectedRow().isNull);

  // An error keeps the directory and its entries.
  m.startReading();
  m.failReading("No permission");
  assert(m.getStatus() == FileDialogStatus.failed);
  assert(m.getErrorText() == "No permission");
  assert(m.getDirectory() == "/other" && m.getRows().length == 6);
  m.startReading();
  assert(m.getErrorText() is null);
}

// Files cannot be selected when selecting a directory.
unittest {
  auto m = new FileDialogModel();
  m.showListing("/data", entriesForTest());
  assert(m.selectName("beta.mkv"));
  m.setMode(FileDialogMode.selectDirectory);
  assert(m.getSelectedRow().isNull && m.getRows().length == 6);
  assert(m.isRowSelectable(0) && !m.isRowSelectable(2));
  assert(m.getSelectableCount() == 2);
  m.setSelectedRow(nullable(size_t(2)));
  assert(m.getSelectedRow().isNull && !m.selectName("beta.mkv"));
  assert(m.selectableRowFromPrefix("b").isNull);
  assert(m.selectableRowFromPrefix("Z").get() == 1);
  m.setSelectedRow(nullable(size_t(1)));
  assert(m.getSelectedRow().get() == 1);
  m.setSelectedRow(Nullable!size_t.init);
  assert(m.getSelectedRow().isNull);
}

// Setters change the version only with a value.
unittest {
  auto m = new FileDialogModel();
  m.setFilters([FileFilter("All", ["*"])]);
  m.showListing("/data", entriesForTest());
  const start = m.getModelVersion();
  m.setMode(FileDialogMode.openFile);
  m.setFilters([FileFilter("All", ["*"])]);
  m.setFilterIndex(0);
  m.setShowHidden(false);
  m.setSelectedRow(Nullable!size_t.init);
  m.setNotice(null);
  assert(m.getModelVersion() == start);
  m.startReading();
  m.startReading();
  assert(m.getModelVersion() == start + 1);
  m.setNotice("Enter a name");
  m.setNotice("Enter a name");
  assert(m.getNotice() == "Enter a name");
  assert(m.getModelVersion() == start + 2);
}

unittest {
  auto m = new NewFolderModel();
  const start = m.getModelVersion();
  m.setState(null, null);
  assert(m.getModelVersion() == start);
  m.setState("/data", "Enter a name");
  m.setState("/data", "Enter a name");
  assert(m.getModelVersion() == start + 1);
  assert(m.getDirectory() == "/data" && m.getErrorText() == "Enter a name");
}
