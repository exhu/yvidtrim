/// Bindings to yguilib_fontconfig C library.
module yguilib.clibs.fontconfig;

package(yguilib):

extern(C) nothrow @nogc {
  /// Finds an installed scalable, non-color font that has `codePoint`. `path`
  /// (`cap` bytes, gets a null-terminated string) and `faceIndex` must be
  /// non-null. Returns 1 if found, 0 if no font has it, or -1 on error,
  /// also when built without fontconfig.
  int yguilib_fontconfig_find_font(
    uint codePoint,
    char* path,
    size_t cap,
    int* faceIndex
  );

  /// Frees the font configuration; a later call loads it again.
  void yguilib_fontconfig_quit();
}

unittest {
  char[8] path;
  int face;
  assert(yguilib_fontconfig_find_font('A', null, 0, &face) == -1);
  assert(yguilib_fontconfig_find_font('A', path.ptr, path.length, null) == -1);
  yguilib_fontconfig_quit();
}
