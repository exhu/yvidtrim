/**
 * user_dirs.d - Default places of file dialogs: Home, the XDG user directories
 * and the file system root.
 */
module yguilib.internal.user_dirs;

import yguilib.controls.file_dialog : FilePlace;

package(yguilib):

/// Returns the home directory, or `/` if it is unknown.
string homeDirectory() {
  import std.path : expandTilde, isAbsolute;
  import yguilib.internal.dir_reader : normalizedPath;

  // Uses $HOME, or else the user database.
  const string home = expandTilde("~");
  return isAbsolute(home) ? normalizedPath(home) : "/";
}

/// Returns the existing default places: Home, the XDG directories, `/`.
FilePlace[] defaultPlaces() {
  import std.process : environment;

  const string home = homeDirectory();
  return existingPlaces(placesFromText(
    userDirsText(environment.get("XDG_CONFIG_HOME", ""), home), home
  ));
}

/**
 * Returns Home, the directories in the text of a `user-dirs.dirs` file and `/`,
 * each path once. Lines that are not understood are skipped.
 */
FilePlace[] placesFromText(string text, string home) {
  import std.path : baseName;
  import std.string : lineSplitter;
  import yguilib.internal.dir_reader : labelFromName;

  FilePlace[] places;
  void add(string name, string path) {
    import std.algorithm.searching : canFind;

    if (!places.canFind!(p => p.path == path)) {
      places ~= FilePlace(name, path);
    }
  }

  add("Home", home);
  foreach (line; text.lineSplitter) {
    const string path = pathFromLine(line, home);
    // The root comes last, under its own name.
    if (path.length != 0 && path != "/") {
      add(labelFromName(baseName(path)), path);
    }
  }
  add("/", "/");
  return places;
}

private:

/// Returns the text of `user-dirs.dirs`, empty if it cannot be read.
/// `configHome` is `$XDG_CONFIG_HOME`; `~/.config` is used if it is empty or,
/// as the specification says, relative.
string userDirsText(string configHome, string home) {
  import std.file : FileException, readText;
  import std.path : buildPath, isAbsolute;
  import std.utf : UTFException;

  const string dir = isAbsolute(configHome)
    ? configHome
    : buildPath(home, ".config");
  try {
    return readText(buildPath(dir, "user-dirs.dirs"));
  } catch (FileException) {
    return "";
  } catch (UTFException) {
    return "";
  }
}

/// Returns the absolute path set by a line `XDG_NAME_DIR="$HOME/path"` or
/// `XDG_NAME_DIR="/path"`, or null for any other line.
string pathFromLine(string line, string home) {
  import std.algorithm.searching : endsWith, findSplit, startsWith;
  import std.path : isAbsolute;
  import std.string : strip;
  import yguilib.internal.dir_reader : normalizedPath;

  const parts = line.strip.findSplit("=");
  const string key = parts[0].strip;
  const string quoted = parts[2].strip;
  if (!key.startsWith("XDG_") || !key.endsWith("_DIR") ||
      !quoted.startsWith("\"")) {
    return null;
  }
  const string value = unquote(quoted);
  enum string homePrefix = "$HOME";
  if (value == homePrefix || value.startsWith(homePrefix ~ "/")) {
    return normalizedPath(home ~ value[homePrefix.length .. $]);
  }
  return isAbsolute(value) ? normalizedPath(value) : null;
}

/// Returns the text between the quote that starts `quoted` and the next one,
/// without the backslashes of escaped characters. Null if it is not closed.
string unquote(string quoted) {
  string value;
  for (size_t i = 1; i < quoted.length; ++i) {
    if (quoted[i] == '"') {
      return value;
    }
    if (quoted[i] == '\\' && i + 1 < quoted.length) {
      ++i;
    }
    value ~= quoted[i];
  }
  return null;
}

FilePlace[] existingPlaces(FilePlace[] places) {
  import std.algorithm.iteration : filter;
  import std.array : array;

  return places.filter!(p => isExistingDirectory(p.path)).array;
}

bool isExistingDirectory(string path) {
  import std.file : FileException, isDir;

  try {
    return isDir(path);
  } catch (FileException) {
    return false;
  }
}

// Order, duplicates, escapes and lines that are not understood.
unittest {
  const places = placesFromText(
    "# comment\n" ~
    "XDG_DESKTOP_DIR=\"$HOME/\"\n" ~
    "XDG_DOWNLOAD_DIR=\"$HOME/Downloads\"\n" ~
    "  XDG_VIDEOS_DIR = \"/data/My \\\"best\\\" clips/\"  # mine\r\n" ~
    "XDG_MUSIC_DIR=\"$HOME/Downloads/\"\n" ~
    "XDG_PICTURES_DIR=\"relative\"\n" ~
    "XDG_DOCUMENTS_DIR=\"$HOMELESS/x\"\n" ~
    "XDG_TEMPLATES_DIR=\"$HOME/open\n" ~
    "XDG_PUBLICSHARE_DIR=\"/\"\n" ~
    "XDG_EMPTY_DIR=\n" ~
    "OTHER=\"/other\"\n",
    "/home/me"
  );
  assert(places == [
    FilePlace("Home", "/home/me"),
    FilePlace("Downloads", "/home/me/Downloads"),
    FilePlace("My \"best\" clips", "/data/My \"best\" clips"),
    FilePlace("/", "/"),
  ]);
}

// Without a file: Home and the root, once if they are the same.
unittest {
  assert(placesFromText("", "/home/me") == [
    FilePlace("Home", "/home/me"), FilePlace("/", "/")
  ]);
  assert(placesFromText("", "/") == [FilePlace("Home", "/")]);
}

// The file is found and missing directories are dropped.
unittest {
  import std.file : mkdir, mkdirRecurse, rmdirRecurse, tempDir, write;
  import std.path : absolutePath, buildPath;
  import std.uuid : randomUUID;

  const string home = buildPath(
    tempDir().absolutePath, "yguilib_userdirs_" ~ randomUUID().toString()
  );
  mkdirRecurse(buildPath(home, ".config"));
  scope (exit) rmdirRecurse(home);
  mkdir(buildPath(home, "Videos"));
  write(buildPath(home, "file"), "");
  const string text = "XDG_VIDEOS_DIR=\"$HOME/Videos\"\n" ~
    "XDG_MUSIC_DIR=\"$HOME/Music\"\nXDG_DESKTOP_DIR=\"$HOME/file\"\n";
  write(buildPath(home, ".config", "user-dirs.dirs"), text);

  assert(userDirsText("", home) == text);
  assert(userDirsText("relative", home) == text);
  assert(userDirsText(buildPath(home, ".config"), "/missing") == text);
  assert(userDirsText(home, home) == "");
  assert(existingPlaces(placesFromText(text, home)) == [
    FilePlace("Home", home),
    FilePlace("Videos", buildPath(home, "Videos")),
    FilePlace("/", "/"),
  ]);
  write(buildPath(home, "user-dirs.dirs"), "\xff");
  assert(userDirsText(home, home) == "");
}
