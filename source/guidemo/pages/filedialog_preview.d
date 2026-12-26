/**
 * filedialog_preview.d - Preview pane of the Page 18 file dialogs: name, size
 * and date of the selected file, and the first lines of a text file.
 */
module guidemo.pages.filedialog_preview;

import guidemo.common : bodyTextColor, hintTextColor;
import yguilib.controls.file_dialog : FilePreview;
import yguilib.theme : ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_sync : updateCaption;

/// Shows a `FileSummary`. The small read is done on the main thread, so a file
/// on a dead network mount would still block the window.
final class DemoFilePreview : FilePreview {
  override void build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    assert(parent !is null, "parent must not be null");
    nameLabel = makeLabel(ui, parent, "filePreviewName", bodyTextColor)
      .autoHeight()
      .build();
    detailsLabel = makeLabel(ui, parent, "filePreviewDetails", hintTextColor)
      .autoHeight()
      .build();
    textLabel = makeLabel(ui, parent, "filePreviewText", bodyTextColor)
      .fractionHeight(1.0f)
      .minHeight(1.0f)
      .build();
    clear();
  }

  override void show(string path) {
    showSummary(summaryFromFile(path));
  }

  override void clear() {
    showSummary(FileSummary("No file selected"));
  }

private:
  static WidgetBuilder makeLabel(
    UiSystem ui, Widget parent, string name, ThemeColor color
  ) {
    return WidgetBuilder.make(ui)
      .parent(parent)
      .name(name)
      .fractionWidth(1.0f)
      .text("")
      .textColor(color)
      .fontSize(12.0f)
      .multiline(true);
  }

  void showSummary(in FileSummary summary) {
    updateCaption(nameLabel, summary.name);
    updateCaption(detailsLabel, summary.details);
    updateCaption(textLabel, summary.text);
  }

  Widget nameLabel;
  Widget detailsLabel;
  Widget textLabel;
}

/// What the preview shows of a file, safe to display.
struct FileSummary {
  string name;
  /// Size and date, or why there are none.
  string details;
  /// First lines of a text file; empty for other files.
  string text;
}

/// Returns `text` with invalid UTF-8 and control characters, which file names
/// may have, replaced by U+FFFD.
string safeTextFromPath(string text) {
  import std.array : appender;
  import std.uni : isControl;
  import std.utf : decode, replacementDchar, UTFException;

  auto safe = appender!string();
  size_t pos = 0;
  while (pos < text.length) {
    size_t next = pos;
    dchar c;
    try {
      c = decode(text, next);
    } catch (UTFException) {
      c = replacementDchar;
      next = pos + 1;
    }
    safe.put(isControl(c) ? replacementDchar : c);
    pos = next;
  }
  return safe[];
}

/**
 * Describes the file `path`. Only regular files are opened: opening a FIFO
 * could block, and opening a device could have side effects.
 */
FileSummary summaryFromFile(string path) {
  import core.stdc.errno : errno;
  import core.sys.posix.sys.stat : S_ISREG, stat, stat_t;
  import std.path : baseName;
  import std.string : toStringz;

  auto summary = FileSummary(safeTextFromPath(baseName(path)));
  stat_t info;
  if (stat(path.toStringz, &info) != 0) {
    summary.details = errorTextFromErrno(errno);
    return summary;
  }
  if (!S_ISREG(info.st_mode)) {
    summary.details = "Not a regular file";
    return summary;
  }
  summary.details = detailsFromSizeAndTime(info.st_size, info.st_mtime);
  const FileHead head = headFromRegularFile(path);
  if (head.errorCode != 0) {
    summary.details ~= "\n" ~ errorTextFromErrno(head.errorCode);
  } else {
    summary.text = previewTextFromBytes(head.bytes, head.isCut);
  }
  return summary;
}

private:

/// Most bytes read from a file.
enum size_t maxHeadBytes = 4096;
/// Most lines of text shown.
enum size_t maxTextLines = 24;

/// The first bytes of a file.
struct FileHead {
  const(char)[] bytes;
  /// The file may have more bytes.
  bool isCut;
  /// `errno` of a failure; 0 for none.
  int errorCode;
}

/// Call on the main thread only (`strerror`).
string errorTextFromErrno(int code) {
  import core.stdc.string : strerror;
  import std.string : fromStringz;

  return "Cannot be read: " ~ strerror(code).fromStringz.idup;
}

string detailsFromSizeAndTime(long size, long unixTime) {
  import std.datetime.systime : SysTime;
  import std.format : format;

  const time = SysTime.fromUnixTime(unixTime);
  return format("%,d %s\n%04d-%02d-%02d %02d:%02d",
    size, size == 1 ? "byte" : "bytes",
    time.year, cast(int) time.month, time.day, time.hour, time.minute);
}

FileHead headFromRegularFile(string path) {
  import core.stdc.errno : EINTR, EINVAL, errno;
  import core.sys.posix.fcntl : O_CLOEXEC, O_NONBLOCK, O_RDONLY, open;
  import core.sys.posix.sys.stat : fstat, S_ISREG, stat_t;
  import core.sys.posix.unistd : close, posixRead = read;
  import std.string : toStringz;

  // Non-blocking and checked again: the file may have been replaced by a FIFO.
  const int fd = open(path.toStringz, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  if (fd < 0) {
    return FileHead(null, false, errno);
  }
  scope(exit) close(fd);
  stat_t info;
  if (fstat(fd, &info) != 0) {
    return FileHead(null, false, errno);
  }
  if (!S_ISREG(info.st_mode)) {
    return FileHead(null, false, EINVAL);
  }
  auto buffer = new char[maxHeadBytes];
  size_t length = 0;
  while (length < buffer.length) {
    const count = posixRead(fd, &buffer[length], buffer.length - length);
    if (count < 0) {
      if (errno == EINTR) {
        continue;
      }
      return FileHead(null, false, errno);
    }
    if (count == 0) {
      break;
    }
    length += count;
  }
  return FileHead(buffer[0 .. length], length == buffer.length, 0);
}

/// Returns the first lines of `bytes`, or null if they are not UTF-8 text.
/// `isCut` tells that the last character may be incomplete.
string previewTextFromBytes(const(char)[] bytes, bool isCut) {
  import std.algorithm.searching : any;
  import std.array : join, replace;
  import std.range : take;
  import std.string : lineSplitter;
  import std.uni : isControl;

  const(char)[] text = isCut ? withoutCutCharacter(bytes) : bytes;
  if (!isValidUtf8(text) ||
      text.any!(c => isControl(c) && c != '\n' && c != '\r' && c != '\t')) {
    return null;
  }
  return text.lineSplitter.take(maxTextLines).join("\n")
    .replace("\t", "  ").idup;
}

bool isValidUtf8(const(char)[] text) {
  import std.utf : UTFException, validate;

  try {
    validate(text);
    return true;
  } catch (UTFException) {
    return false;
  }
}

/// Returns `bytes` without an incomplete UTF-8 sequence at the end.
const(char)[] withoutCutCharacter(const(char)[] bytes) {
  import std.algorithm.comparison : min;

  foreach (back; 1 .. min(bytes.length, size_t(3)) + 1) {
    const char c = bytes[$ - back];
    if (c >= 0xC0) {
      const size_t needed = c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : 2;
      return needed > back ? bytes[0 .. $ - back] : bytes;
    }
    if (c < 0x80) {
      break;
    }
  }
  return bytes;
}

////// TESTS /////

unittest {
  assert(safeTextFromPath("/tmp/клип.mkv") == "/tmp/клип.mkv");
  assert(safeTextFromPath("a\xFF.mkv\n") == "a\uFFFD.mkv\uFFFD");
}

unittest {
  import std.algorithm.searching : count;
  import std.array : replicate;

  assert(previewTextFromBytes("a\tb\r\nc\n", false) == "a  b\nc");
  assert(previewTextFromBytes("", false).length == 0);
  assert(previewTextFromBytes("a\0b", false) is null);
  assert(previewTextFromBytes("caf\xE9", false) is null);
  // A character cut by the limit is dropped; elsewhere it is an error.
  assert(previewTextFromBytes("caf\xC3", true) == "caf");
  assert(previewTextFromBytes("caf\xC3", false) is null);
  assert(previewTextFromBytes("€\xE2\x82", true) == "€");
  assert(previewTextFromBytes("caf\u00E9", true) == "caf\u00E9");
  assert(previewTextFromBytes("x\n".replicate(100), false).count('\n') ==
    maxTextLines - 1);
}

// Text, binary, unreadable and special files; nothing blocks.
unittest {
  import core.sys.posix.sys.stat : mkfifo;
  import std.algorithm.searching : canFind, startsWith;
  import std.conv : octal;
  import std.file : mkdir, rmdirRecurse, symlink, tempDir, write;
  import std.path : buildPath;
  import std.string : toStringz;
  import std.uuid : randomUUID;
  import yguilib.uisystem : makeHeadlessUiSystem;

  const string dir =
    buildPath(tempDir(), "guidemo_preview_" ~ randomUUID().toString);
  mkdir(dir);
  scope(exit) rmdirRecurse(dir);
  write(dir ~ "/notes.txt", "one\ntwo\n");
  write(dir ~ "/data.bin", "\x7FELF\0\0");
  write(dir ~ "/big.txt", new ubyte[1234]);
  symlink(dir ~ "/missing", dir ~ "/broken");
  assert(mkfifo((dir ~ "/fifo").toStringz, octal!600) == 0);

  const notes = summaryFromFile(dir ~ "/notes.txt");
  assert(notes.name == "notes.txt" && notes.text == "one\ntwo");
  assert(notes.details.startsWith("8 bytes\n20"), notes.details);
  assert(summaryFromFile(dir ~ "/data.bin").text.length == 0);
  assert(summaryFromFile(dir ~ "/big.txt").details.startsWith("1,234 bytes"));
  assert(summaryFromFile(dir ~ "/fifo").details == "Not a regular file");
  assert(headFromRegularFile(dir ~ "/fifo").errorCode != 0);
  assert(summaryFromFile("/dev/zero").details == "Not a regular file");
  assert(summaryFromFile(dir ~ "/broken").details
    .startsWith("Cannot be read: "));

  auto ui = makeHeadlessUiSystem();
  auto pane = WidgetBuilder.make(ui).name("pane").fixedSize(240, 400)
    .flexColumn().build();
  auto preview = new DemoFilePreview();
  preview.build(ui, pane);
  string caption(size_t i) {
    return pane.getChildren()[i].components.textLabel.caption;
  }

  assert(caption(0) == "No file selected");
  preview.show(dir ~ "/notes.txt");
  assert(caption(0) == "notes.txt" && caption(1).canFind("8 bytes"));
  assert(caption(2) == "one\ntwo");
  preview.clear();
  assert(caption(0) == "No file selected" && caption(2).length == 0);
}
