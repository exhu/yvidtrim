/**
 * dir_reader.d - Reads directories without blocking the GUI: one daemon thread
 * per read, which answers with a `Kind.user` event. The thread is never joined,
 * so a dead mount cannot block closing.
 */
module yguilib.internal.dir_reader;

import std.typecons : Nullable;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.uisystem : UiSystem;

package(yguilib):

/// One entry of a directory.
struct DirItem {
  /// The real name, for paths. May be invalid UTF-8.
  string name;
  /// The name to show: valid UTF-8 without control characters.
  string label;
  /// `label` in lower case, for comparing without case.
  string key;
  /// True also for a symlink to a directory.
  bool isDir;
  /// Bytes of a regular file; null for others and if it cannot be read.
  Nullable!ulong size;
  /// Modification time (Unix time in seconds); null if it cannot be read.
  Nullable!long modTime;

  /// Returns an item without size and time.
  static DirItem withName(string name, bool isDir) {
    import std.uni : toLower;

    DirItem item;
    item.name = name;
    item.label = labelFromName(name);
    item.key = item.label.toLower;
    item.isDir = isDir;
    return item;
  }
}

/// What was read from a directory. Not changed after it is made, so threads
/// can share it.
final class DirListing {
  @disable this();

  /// `errorText` is null if the directory was read.
  this(string path, const(DirItem)[] items, string errorText) {
    this.path = path;
    this.items = items;
    this.errorText = errorText;
  }

  /// The path as requested.
  const string path;
  /// Entries in no particular order; empty after an error.
  const DirItem[] items;
  /// Why the directory could not be read, for the user; null if it was.
  const string errorText;
}

/// A read to start with `startDirRead`.
struct DirReadRequest {
  /// Id of the answering `Kind.user` event.
  EventId eventId;
  /// Number chosen by the caller to recognize the answer.
  ulong number;
  /// Absolute path of the directory.
  string path;
}

/// Payload of the answer.
struct DirReadResult {
  /// `DirReadRequest.number`.
  ulong number;
  /// Never null.
  DirListing listing;
}

/// Starts reading a directory and returns at once. Exactly one event with a
/// `DirReadResult` follows, also after an error, unless the read never ends.
void startDirRead(UiSystem ui, DirReadRequest request) {
  import core.thread : Thread;

  assert(ui !is null, "ui must not be null");
  assert(!request.eventId.isNull, "eventId must not be null");
  // Made here, so that the thread has an answer even without memory.
  auto failure = new DirListing(request.path, null, unknownErrorText);
  try {
    auto thread = new Thread({ readAndSend(ui, request, failure); });
    thread.isDaemon = true;
    thread.start();
  } catch (Throwable) {
    // No more threads (an `Error` in D).
    sendResult(ui, request, failure);
  }
}

/// Returns the result carried by `ev`, or null if `ev` is not an answer with
/// `eventId`.
const(DirReadResult)* dirReadResultFromEvent(
  return ref const AppEvent ev, EventId eventId
) {
  if (ev.getKind() != AppEvent.Kind.user || ev.getUser().id != eventId) {
    return null;
  }
  return ev.getUser().payload.peek!DirReadResult();
}

/// Returns `name` (or a path) as text to show: invalid UTF-8 and control
/// characters are replaced by U+FFFD, each invalid byte by one.
string labelFromName(string name) {
  import std.array : appender;
  import std.uni : isControl;
  import std.utf : decode, replacementDchar, UTFException;

  auto text = appender!string();
  size_t pos = 0;
  while (pos < name.length) {
    size_t next = pos;
    dchar c;
    try {
      c = decode(name, next);
    } catch (UTFException) {
      // Skips one byte. `byDchar` would also drop valid characters after it,
      // e.g. the dot of a suffix.
      c = replacementDchar;
      next = pos + 1;
    }
    text.put(isControl(c) ? replacementDchar : c);
    pos = next;
  }
  return text[];
}

/**
 * Returns the absolute `path` without `.`, `..` and extra slashes, not looking
 * at symlinks. Unlike `std.path.buildNormalizedPath`, which replaces invalid
 * UTF-8, it keeps every byte of the names.
 */
string normalizedPath(string path) {
  assert(path.length != 0 && path[0] == '/', "path must be absolute");
  string result;
  size_t start = 1;
  foreach (end; 1 .. path.length + 1) {
    if (end < path.length && path[end] != '/') {
      continue;
    }
    const string name = path[start .. end];
    start = end + 1;
    if (name == "..") {
      while (result.length != 0 && result[$ - 1] != '/') {
        result = result[0 .. $ - 1];
      }
      result = result.length != 0 ? result[0 .. $ - 1] : result;
    } else if (name.length != 0 && name != ".") {
      result ~= "/" ~ name;
    }
  }
  return result.length != 0 ? result : "/";
}

/// Returns the path of the entry `name` (one real name) of the absolute
/// `directory`.
string pathFromName(string directory, string name) {
  assert(directory.length != 0, "directory must not be empty");
  return directory[$ - 1] == '/' ? directory ~ name : directory ~ "/" ~ name;
}

/// Returns the last name of the normalized absolute `path`, null for `/`.
string nameFromPath(string path) {
  size_t start = path.length;
  while (start > 0 && path[start - 1] != '/') {
    start -= 1;
  }
  return start < path.length ? path[start .. $] : null;
}

private:

enum string unknownErrorText = "The directory cannot be read";

/// Runs on the reader thread; nothing may escape it.
void readAndSend(UiSystem ui, DirReadRequest request, DirListing failure) {
  DirListing listing = failure;
  try {
    listing = listingFromPath(request.path);
  } catch (Throwable) {
    // Keeps `failure`.
  }
  try {
    sendResult(ui, request, listing);
  } catch (Throwable) {
    // Nobody left to tell.
  }
}

void sendResult(UiSystem ui, DirReadRequest request, DirListing listing) {
  AppEvent.UserData data;
  data.id = request.eventId;
  data.payload.set(DirReadResult(request.number, listing));
  ui.sendAppEvent(AppEvent.userEvent(data));
}

DirListing listingFromPath(string path) {
  import std.array : appender;
  import std.file : dirEntries, FileException, SpanMode;

  auto items = appender!(DirItem[])();
  try {
    foreach (entry; dirEntries(path, SpanMode.shallow, false)) {
      items.put(itemFromEntry(entry));
    }
  } catch (FileException e) {
    return new DirListing(path, null, errorTextFromErrno(e.errno));
  }
  return new DirListing(path, items[], null);
}

/// `Entry` is `std.file.DirEntry`.
DirItem itemFromEntry(Entry)(ref Entry entry) {
  import std.file : FileException;
  import std.path : baseName;

  const string name = baseName(entry.name);
  try {
    // All of these follow symlinks.
    auto item = DirItem.withName(name, entry.isDir);
    const long modTime = entry.timeLastModified.toUnixTime!long;
    if (entry.isFile) {
      item.size = ulong(entry.size);
    }
    item.modTime = modTime;
    return item;
  } catch (FileException) {
    // Broken symlink, no permission, or deleted meanwhile. The type may still
    // be known without the rest.
    return DirItem.withName(name, isDirOrFalse(entry));
  }
}

bool isDirOrFalse(Entry)(ref Entry entry) {
  import std.file : FileException;

  try {
    return entry.isDir;
  } catch (FileException) {
    return false;
  }
}

string errorTextFromErrno(uint code) {
  import core.stdc.errno : EACCES, ELOOP, ENAMETOOLONG, ENOENT, ENOTDIR,
    EPERM;

  switch (code) {
  case ENOENT:
    return "The directory does not exist";
  case ENOTDIR:
    return "This is not a directory";
  case EACCES:
  case EPERM:
    return "No permission to read the directory";
  case ELOOP:
    return "Too many symbolic links";
  case ENAMETOOLONG:
    return "The path is too long";
  default:
    return unknownErrorText;
  }
}

version (unittest) {
  import yguilib.controller : DefaultController, HandleResult;

  /// Collects the answers to `eventId`.
  final class ResultCollector : DefaultController {
    this(UiSystem ui, EventId eventId) {
      assert(ui !is null, "ui must not be null");
      super(ui);
      this.eventId = eventId;
    }

    const EventId eventId;
    const(DirReadResult)[] results;

    override HandleResult handleEvent(in AppEvent ev) {
      if (const result = dirReadResultFromEvent(ev, eventId)) {
        results ~= *result;
      }
      return HandleResult.nothing();
    }
  }

  /// Reads `paths` at the same time; returns the answers in that order.
  const(DirListing)[] readForTest(string[] paths) {
    import core.thread : Thread;
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : find;
    import std.array : empty;
    import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;

    auto ui = makeHeadlessUiSystem();
    const id = ui.getEvents().register("test.dirreader.done");
    auto collector = new ResultCollector(ui, id);
    ui.pushController(collector);
    foreach (i, path; paths) {
      startDirRead(ui, DirReadRequest(id, i + 7, path));
    }
    const deadline = MonoTime.currTime + 20.seconds;
    while (collector.results.length < paths.length) {
      assert(MonoTime.currTime < deadline, "no answer from the reader");
      Thread.sleep(1.msecs);
      runQueuedEvents(ui);
    }
    const(DirListing)[] listings;
    foreach (i, path; paths) {
      // Threads answer in any order.
      const found = collector.results.find!(r => r.number == i + 7);
      assert(!found.empty, "a request has no answer");
      assert(found[0].listing.path == path);
      listings ~= found[0].listing;
    }
    return listings;
  }

  const(DirItem) itemWithName(const DirListing listing, string name) {
    foreach (ref item; listing.items) {
      if (item.name == name) {
        return item;
      }
    }
    assert(false, "not listed: " ~ labelFromName(name));
  }

  /// Creates an empty directory with a unique name.
  string makeTestDir() {
    import std.file : mkdir, tempDir;
    import std.path : absolutePath, buildPath;
    import std.uuid : randomUUID;

    const string dir = buildPath(
      tempDir().absolutePath, "yguilib_dirreader_" ~ randomUUID().toString()
    );
    mkdir(dir);
    return dir;
  }
}

// Files, directories, symlinks and invalid names.
unittest {
  import std.file : mkdir, rmdirRecurse, setTimes, symlink, write;
  import std.path : buildPath;
  import std.datetime.systime : SysTime;
  import std.utf : validate;

  const string dir = makeTestDir();
  scope (exit) rmdirRecurse(dir);
  const string badName = "bad\xff\xfe.mkv";
  write(buildPath(dir, "Clip.MKV"), "12345");
  const time = SysTime.fromUnixTime(1_700_000_000);
  setTimes(buildPath(dir, "Clip.MKV"), time, time);
  mkdir(buildPath(dir, "sub"));
  symlink(buildPath(dir, "sub"), buildPath(dir, "link"));
  symlink(buildPath(dir, "nowhere"), buildPath(dir, "broken"));
  write(buildPath(dir, badName), "x");
  write(buildPath(dir, "a\nb"), "");

  const listing = readForTest([dir])[0];
  assert(listing.errorText is null);
  assert(listing.items.length == 6);

  const clip = itemWithName(listing, "Clip.MKV");
  assert(!clip.isDir && clip.size.get() == 5);
  assert(clip.modTime.get() == 1_700_000_000);
  assert(clip.label == "Clip.MKV" && clip.key == "clip.mkv");

  foreach (name; ["sub", "link"]) {
    const sub = itemWithName(listing, name);
    assert(sub.isDir && sub.size.isNull && !sub.modTime.isNull);
  }
  const broken = itemWithName(listing, "broken");
  assert(!broken.isDir && broken.size.isNull && broken.modTime.isNull);

  const bad = itemWithName(listing, badName);
  validate(bad.label);
  assert(bad.label == "bad\uFFFD\uFFFD.mkv" && bad.size.get() == 1);
  assert(itemWithName(listing, "a\nb").label == "a\uFFFDb");
}

// Empty, missing and wrong paths; each request gets its own answer.
unittest {
  import std.file : rmdirRecurse, mkdir, write;
  import std.path : buildPath;

  const string dir = makeTestDir();
  scope (exit) rmdirRecurse(dir);
  const string empty = buildPath(dir, "empty");
  const string file = buildPath(dir, "file");
  mkdir(empty);
  write(file, "x");

  const listings = readForTest([empty, buildPath(dir, "missing"), file]);
  assert(listings[0].errorText is null && listings[0].items.length == 0);
  assert(listings[1].errorText == "The directory does not exist");
  assert(listings[1].items.length == 0);
  assert(listings[2].errorText == "This is not a directory");
}

// No permission to list a directory, or to look at its entries.
unittest {
  import core.sys.posix.unistd : geteuid;
  import std.conv : octal;
  import std.file : mkdir, rmdirRecurse, setAttributes, write;
  import std.path : buildPath;

  if (geteuid() == 0) {
    return; // Root may read everything.
  }
  const string dir = makeTestDir();
  scope (exit) rmdirRecurse(dir);
  const string closed = buildPath(dir, "closed");
  const string listOnly = buildPath(dir, "listonly");
  mkdir(closed);
  mkdir(listOnly);
  write(buildPath(listOnly, "file"), "x");
  mkdir(buildPath(listOnly, "sub"));
  setAttributes(closed, 0);
  setAttributes(listOnly, octal!400);
  scope (exit) {
    setAttributes(closed, octal!700);
    setAttributes(listOnly, octal!700);
  }

  const listings = readForTest([closed, listOnly]);
  assert(listings[0].errorText == "No permission to read the directory");
  assert(listings[1].errorText is null && listings[1].items.length == 2);
  foreach (name; ["file", "sub"]) {
    const item = itemWithName(listings[1], name);
    assert(item.size.isNull && item.modTime.isNull);
  }
}

unittest {
  assert(labelFromName("Été 😀.mkv") == "Été 😀.mkv");
  assert(labelFromName("caf\xe9.mkv") == "caf\uFFFD.mkv");
  assert(labelFromName("\xff\xc3") == "\uFFFD\uFFFD");
  assert(labelFromName("a\tb\x7f") == "a\uFFFDb\uFFFD");
}

unittest {
  assert(normalizedPath("/") == "/");
  assert(normalizedPath("//a/./b//") == "/a/b");
  assert(normalizedPath("/a/b/../c/..") == "/a");
  assert(normalizedPath("/a/../../..") == "/");
  assert(normalizedPath("/../a\xff/..b/...") == "/a\xff/..b/...");
}

// Only events with the same id and a result are answers.
unittest {
  AppEvent.UserData data;
  data.id = EventId(3);
  const other = AppEvent.userEvent(data);
  assert(dirReadResultFromEvent(other, EventId(3)) is null);
  data.payload.set(DirReadResult(5, new DirListing("/", null, null)));
  const answer = AppEvent.userEvent(data);
  assert(dirReadResultFromEvent(answer, EventId(4)) is null);
  assert(dirReadResultFromEvent(answer, EventId(3)).number == 5);
}

// Joining and splitting keeps every byte of the names.
unittest {
  assert(pathFromName("/", "a\xff") == "/a\xff");
  assert(pathFromName("/data", "b") == "/data/b");
  assert(nameFromPath("/data/a\xff") == "a\xff");
  assert(nameFromPath("/data") == "data");
  assert(nameFromPath("/") is null);
}
