/**
 * Finds installed fonts for characters that the UI font lacks, through
 * fontconfig. Finds nothing when built without it.
 */
module yguilib.render.internal.system_fonts;

import std.typecons : Nullable;
import yguilib.clibs.fontconfig;
import yguilib.render.font : FontFile;

package(yguilib):

/**
 * Returns an installed font that has `codePoint`, or null if there is none.
 * Main thread only. The first call takes some milliseconds, later ones less
 * than one; `FontManager` remembers the answers.
 */
Nullable!FontFile systemFontFromCodePoint(dchar codePoint) {
  import std.logger : info;
  import std.string : fromStringz;

  char[4096] path = void;
  int faceIndex = 0;
  const int result = yguilib_fontconfig_find_font(
    codePoint, path.ptr, path.length, &faceIndex
  );
  if (result < 0 && !loggedFailure) {
    loggedFailure = true;
    info("System fonts cannot be searched for missing characters");
  }
  if (result != 1) {
    return Nullable!FontFile.init;
  }
  return Nullable!FontFile(
    FontFile(fromStringz(path.ptr).idup, faceIndex)
  );
}

private:

bool loggedFailure;

unittest {
  import std.file : exists;

  // Depends on the machine: check only what holds everywhere.
  assert(systemFontFromCodePoint('\U0010FFFF').isNull);
  foreach (dchar c; "A\u65E5\u0627"d) {
    const found = systemFontFromCodePoint(c);
    if (!found.isNull) {
      assert(found.get.path.exists && found.get.faceIndex >= 0);
    }
  }
}

// A found font works as a fallback.
unittest {
  import std.functional : toDelegate;
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.font : Font;

  if (systemFontFromCodePoint('\u65E5').isNull) {
    return; // no such font installed
  }
  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();
  Font f = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 16.0f, 1.0f
  );
  scope(exit) f.destroy();
  f.setFallbackFinder(toDelegate(&systemFontFromCodePoint));
  f.ensureCoverage("\u65E5");
  assert(f.getFallbacks().length == 1);
}
