# yvidtrim
Video trimming tool

This is a research project (although of a practical necessity) to grasp how LLM
assistance could help develop a new thing in niche tech (that's why D language,
new gui lib instead of bindings to c++ lib or electron etc).

MVP is a working app with gui lib covering the basic needs of it. UI is
constructed by code. The final goal is to build a reusable gui lib beyond this
app with a visual WYSIWYG editor.

## How to build
Build D targets with DUB (`ldc2`); Meson + Ninja builds only the private C
wrapper libraries into `_clibs/` (invoked automatically by DUB):
```
dub build --compiler=ldc2
dub build :guidemo --compiler=ldc2
```

### Build dependencies
Tools: `ldc2` with `dub` and `rdmd`, a C compiler, Meson (1.3 or newer), Ninja
and `pkg-config`.

Libraries, with their development files, by `pkg-config` name:

* `sdl3`, `sdl3-ttf`, `sdl3-image`: window, text and images
* `libavformat`, `libavcodec`, `libavutil`, `libswresample`, `libswscale`:
  video decoding (FFmpeg)
* `egl`: OpenGL ES
* `fontconfig` (optional): finding system fonts

`fontconfig` (`libfontconfig-dev` on Debian and Ubuntu) lets `yguilib` find
installed fonts for characters that its built-in font lacks, such as Chinese or
Arabic. The build works without it, but then no system fonts are found. If you
install it after the first build, run
`rdmd tools/build_clibs.d --reconfigure` once.

Arabic, Hindi and other scripts whose letters join or change places need an
SDL3_ttf built with HarfBuzz. Without it their letters are drawn one by one.

## Usage & Shortcuts
Run `yvidtrim` on a media file:
```
./_build/yvidtrim [options] <media-file>
```
CLI options:
* `-o`, `--output <path>`: Explicit output media file path
* `-d`, `--output-dir <dir>`: Output directory for auto-named exports
* `-y`, `--overwrite`: Overwrite existing output file
* `--sw-decode`: Force software video decoding. By default VAAPI hardware
  decoding is used when available, with software fallback; run with
  `SDL_LOGGING=app=info` to see the `video decode: ...` line naming the
  method in use and why
* `--tutorial`: Start with the tutorial, also if it has been shown before
* `-V`, `--version`: Print version (`<semver>+<vcsTag>`) and exit
* `-h`, `--help`: Show CLI usage and exit

The first successful start shows the tutorial: three pages of labels on the
controls of the window. A click, `Space`, `Enter` or `Right` shows the next page
and closes the last one, `Left` or `Backspace` goes back, `Esc` closes it.
`"tutorialShown": true` in `config.json` (see
[Theme and UI scale](#theme-and-ui-scale)) records that it has been shown. Open
it again with `--tutorial` or with `Show tutorial` in the Help dialog.

Player keyboard shortcuts (also listed in-app via `?`):
* `Space` / `J` / `K` / `L`: Play/pause and shuttle (`-32x`..`+32x`;
  `K`+tap/hold for 1-frame step or `+-0.5x`)
* `[` / `]`, `Left` / `Right`: Step 1 frame (`Shift+Left/Right` steps 1 second)
* `Home` / `End`: Jump to start / end
* `i` / `o`, `Shift+I` / `O`, `Shift+L`: Set/jump Mark In/Out and toggle loop
* `R`: Reset Mark In/Out to the start and end of the video
* `S`: Enable scaling and open the Scale tab of export options with the width
  field focused (type the width, `Enter` applies it)
* `Ctrl+S`: Save the displayed frame as `<name>-<time>.png` in the export
  directory, with crop, rotation, flips and scale applied
* `M`: Toggle audio mute (`Mute` button, `MUTED` HUD badge)
* `F`: Toggle fullscreen (`Full` button; `Esc` exits when no popup is open)
* `V` or tap/click the video: Cycle viewport UI (full UI, video-only,
  top-left/bottom-right timecode)
* `P`: Full preview: show the video as exported (crop, rotate, flip, scale)
  at 100%
* `Enter` / `Ctrl+Enter`: Dump the `ffmpeg` export plan / run the export
* `Ctrl+,`: Export options: keep audio, or re-encode instead of the default
  smart cut. The Flip/Rotate tab mirrors or rotates the re-encoded video. The
  Encode tab picks the container (`.mp4` / `.webm`, ffmpeg default codecs) and
  can copy the original audio while re-encoding video
* `Ctrl+-` / `Ctrl+=` (or `Ctrl++`) / `Ctrl+0`: Shrink / enlarge the UI /
  reset it to 100%
* `C`: Select the crop area on the video (`Enter` confirms, `Esc` cancels;
  both then open the Crop tab of export options)
* `Ctrl+Alt+I` / `?` / `Esc` / `q`: Media info / Help / close popup / quit

In dialogs, hold `Alt` to underline the letters of the controls. `Alt` with that
letter presses a button, toggles a checkbox or focuses a field or a list, for
example `Alt+O` for `OK`. In Options each tab has its own letters.

### Theme and UI scale
The Appearance tab of the export options sets the theme (`Dark`, `Light`, or
`Light, high contrast`, the default, with black text and stronger outlines) and
the look of the controls (`3D relief`, the default, or `Flat`), and
shows the UI scale (50 to 400 percent, on top of the display scaling), which
has an `Adjust...` button. The button opens a small dialog in the top-left
corner, with `-` and `+` to step the scale, a field to type it and
`Cancel`/`Confirm` (`Enter` confirms; Cancel, `Esc` or a tap outside restores
the old value).
All apply at once and are saved in `config.json`, in the same folder as the
key bindings below; `theme` is `"dark"`, `"light"` or `"lightContrast"`,
`controlLook` is `"relief"` or `"flat"`:

```json
{"theme": "light", "controlLook": "flat", "uiScalePercent": 200}
```

`Ctrl+-` and `Ctrl+=` (or `Ctrl++`) step the UI scale from anywhere, dialogs
included. `Ctrl+0` sets it back to 100%, also if a large scale pushes dialogs
off screen.

### Custom key bindings
The keys above are defaults, defined in
[key_bindings.json](assets/yvidtrim/key_bindings.json). To change them, create
a file in the same format, listing only the commands you want to change:

* Linux: `$XDG_CONFIG_HOME/yvidtrim/key_bindings.json`, or
  `~/.config/yvidtrim/key_bindings.json`
* macOS: `~/Library/Application Support/yvidtrim/key_bindings.json`
* Windows: `%APPDATA%\yvidtrim\key_bindings.json`

```json
{
  "version": 2,
  "bindings": {
    "yvidtrim.cmd.playPause": ["P", {"gamepad": "Pad A"}],
    "yvidtrim.cmd.shuttleJ": ["A"],
    "yvidtrim.cmd.mute": []
  }
}
```

* A listed command gets exactly the listed inputs; `[]` unbinds it. An input
  given to a command is taken away from any other.
* A string is a key, optionally with `Ctrl+`, `Alt+`, `Shift+` or
  `Gui+`. Keys are named as SDL names them (`Return`, `Escape`,
  `Keypad Enter`, `Left`, `[`).
* `{"mouse": "Ctrl+RMB"}` and `{"gamepad": "Pad A"}` bind buttons.
* `repeat` (fire while held), `hold` (press and release, as J/K/L need) and
  `context` default to what the command already uses.
* Screenshot (`yguilib.screenshot.capture`) can be rebound too.
* A broken file or entry is reported on stderr and skipped.

See [CHANGELOG.md](CHANGELOG.md) for release notes.

## Dependencies
The project depends on external C and C++ libraries, e.g. SDL3,
ffmpeg, however full C bindings for D are not used, and not generated.
Instead private C libraries are built as part of the project which are
in "yvidtrim-clibs" and "yguilib/yguilib-clibs" directories. They wrap C/C++
dependencies by exporting custom functions that do a meaningful minimal work
to be called from D code. Third party types and constants if necessary are
defined as opaque. The private libraries (wrappers) hide away external
api details, so that D code is dependent only on those opaque custom
wrappers. This allows to consume any new version of the C/C++
dependencies and helps to catch errors early and have LSP support when
updating and editing the related C code.

### ffmpeg CLI and smart cut
Exports run the `ffmpeg` command line tool. Smart cut copies the middle of
the video by packet count (`-frames:v`) and drops the leading pictures of an
open-GOP start keyframe with the `noise` bitstream filter. The count leaves
the dropped pictures out, because ffmpeg 6.1 counts `-frames` after the
bitstream filters; ffmpeg does not document that order. If another version
counted before them, exports would silently lose frames. The unittest in
`source/yvidtrim/smartcut/runner.d` exports `test-samples/` clips with the
real `ffmpeg` and checks the output frame counts: run the tests after an
ffmpeg upgrade. They skip that check when `ffmpeg`/`ffprobe` are not on
`PATH`.

## Wrapper C libraries
Each wrapper library uses only one C/C++ third-party library and is named
following the pattern `<project>_LIBRARY_NAME`, e.g. for sdl3 it will be
`yvidtrim_sdl3` or `yguilib_sdl3`.

Each wrapper C library's public interface bindings are declared in a
corresponding D module in `./source/yvidtrim/clibs/` (for yvidtrim) or
`./yguilib/source/yguilib/clibs/` (for yguilib),
e.g. `./source/yvidtrim/clibs/sdl3.d` for `./yvidtrim-clibs/yvidtrim_sdl3.h`,
or `./yguilib/source/yguilib/clibs/sdl3.d` for
`./yguilib/yguilib-clibs/yguilib_sdl3.h`.

Each public symbol in a wrapper library is prefixed with the library name,
e.g. `yvidtrim_sdl3_` for `yvidtrim_sdl3` library, or `yguilib_sdl3_` for
`yguilib_sdl3`.

Meson is used only to build and test these C wrapper libraries (in `_clibs/`);
DUB builds all D code (in `_build/`) and invokes Meson automatically.

## yguilib
`./yguilib` is an independent GUI library that uses SDL3 (via
`yguilib/yguilib-clibs`). Sources in `./yguilib/` must not depend on
`./source/yvidtrim` or `./yvidtrim-clibs`.

Dependency on SDL3_image

## guidemo (GUI Feature Demo)
`guidemo` is an optional interactive demo application built alongside
`yvidtrim` to showcase and visually test GUI features as they are added to
`yguilib` (and later `yvidtrim`, e.g. video player components).

Build and run:
```bash
dub build :guidemo --compiler=ldc2
./_build/guidemo
```

Features demonstrated:
* Drawing styles (`widget_painter.d`): solid rect/round backgrounds, dashed
  and rounded borders, dynamic alpha transparency, clipping (`clipChildren`
  and `clipContents`), and visibility culling.
* TextLabel component (`drawing_comp.d`): horizontal alignment (left,
  center, right), overflow ellipsis (`overflowEllipsis = true/false` on single
  and multiline), multiline word wrapping and newline handling, and interactive
  playground.
* Layout system (`layout_system.d`): `SizingMode` (fixed, auto, fraction),
  min/max dimension bounds, padding and margin insets, flexbox directions,
  gap spacing, `JustifyContent`, `AlignItems`, and out-of-flow `Anchor` pinning.
* File dialogs (`file_dialog.d`, page 18): open a file, save a file or select a
  directory, with file type filters, an optional New folder button and an
  optional preview pane. The page writes no files; it only shows the result.

Interactive keyboard controls:
* `[Ctrl+Tab]` / `[Ctrl+Shift+Tab]` / `[1]`-`[0]`: Switch demo page
* `[Tab]` / `[Shift+Tab]`: Move focus inside a focus group
* `[F6]` / `[Shift+F6]`: Move focus between focus groups
* `[Enter]` / `[Space]`: Press the focused button; in a dialog `[Enter]` presses
  the default button unless another button is focused
* `[Alt]`: Hold to underline the access keys of a dialog; `[Alt]` + the letter
  presses or focuses the control
* `[M]`: Toggle multiline on interactive TextLabel
* `[E]`: Toggle overflow ellipsis on interactive TextLabel
* `[L]`: Cycle alignment (left -> center -> right)
* `[D]`: Toggle FlexDirection (row <-> column)
* `[J]`: Cycle JustifyContent (start -> end -> center -> spaceBetween)
* `[A]`: Cycle AlignItems (stretch -> start -> end -> center)
* `[G]`: Cycle flex gap (0, 8, 16, 24 px)
* `[V]`: Toggle child visibility (test dynamic flexbox re-flow)
* `[T]`: Cycle text caption (test dynamic auto-sizing / sample text)
* `[Q]` / `[Esc]`: Quit

## Profiling
GALLIUM_HUD="fps,cpu+GPU-load" ./_build/yvidtrim

## Logging
SDL_LOGGING=app=trace ./_build/yvidtrim

## Features for 1.0
Implemented:
	* efficient keyboard control:
		- i, o for in and out points
		- j-k-l seek control (back, stop, forward; multiply speed)
		- alternative: [,] for per frame seek
		- smart reencoding output
		- g to enter time to jump to
	 * basic gui with mouse control
	 * other
		- script execution not leaving the app
		- raw ffmpeg script output
		- no audio
		- crop
		- scale
		- rotate

Final project will implement the following:
	 * other
	    - simple project file to save filters selected, in/out
		- tag time code (to mark scenes)
		- edit lists (multiple scenes cut) and simple file project support
		- export profiles
			- no audio
			- video codec, bitrate/quality
			- audio codec, bitrate
			- container
		- transform profiles
			- crop
			- scale
			- rotate

## Raspberry 5 with touch panel 7" 800x480
Checked that it actually works like on amd64 desktop, plus pinch zoom works as
expected, virtual keyboard is displayed in window mode when editing text fields
(not displayed in fullscreen), interface scaling works.
