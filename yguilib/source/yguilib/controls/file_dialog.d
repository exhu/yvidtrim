/**
 * file_dialog.d - Types of the dialogs that open a file, save a file or select
 * a directory.
 */
module yguilib.controls.file_dialog;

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

unittest {
  const video = FileFilter("Video containers", ["*.mov", "*.webm", "*.mkv"]);
  assert(video.getCaption() == "Video containers (*.mov;*.webm;*.mkv)");
  assert(FileFilter("All files", ["*"]).getCaption() == "All files (*)");
  assert(FileFilter("All files").getCaption() == "All files");
}
