/**
 * Saves one source frame as a PNG with ffmpeg, with the crop, rotation,
 * flips and scale of the export options applied.
 */
module yvidtrim.screenshot;

import core.sync.mutex : Mutex;
import core.thread : Thread;

import yvidtrim.media.geometry : FrameSize, squarePixelSize;
import yvidtrim.media.probe : MediaInfo;
import yvidtrim.model : OptionsModel, ScaleSize;
import yvidtrim.reencode : appendVideoFilters, ReencodeRequest;
import yvidtrim.smartcut.planner : formatSecondsUs;

/// What `buildScreenshotArgv` needs besides the export options.
struct ScreenshotRequest {
  MediaInfo mediaInfo;
  string inputPath;
  string outputPath;
  /// Presentation time of the frame to save.
  long ptsUs;
  /// When false, ffmpeg refuses to replace an existing file.
  bool overwrite;
}

/// Outcome of a capture.
struct ScreenshotResult {
  string outputPath;
  /// Empty on success.
  string error;
}

/// The ffmpeg command writing the frame of `req` to its PNG.
string[] buildScreenshotArgv(
  in ScreenshotRequest req, const OptionsModel opt
) {
  assert(opt !is null, "opt must not be null");
  // Just before the frame, so rounding cannot skip to the next one.
  enum long seekMarginUs = 1_000;
  // Input seeking is inexact in some containers (MPEG-TS), so it stops
  // this early and the output `-ss` decodes up to the frame.
  enum long prerollUs = 10_000_000;
  const long target =
    req.ptsUs > seekMarginUs ? req.ptsUs - seekMarginUs : 0;
  const long coarse = target > prerollUs ? target - prerollUs : 0;
  string[] argv = [
    "ffmpeg", "-v", "error", req.overwrite ? "-y" : "-n",
    "-ss", formatSecondsUs(coarse),
    "-i", req.inputPath,
    "-ss", formatSecondsUs(target - coarse),
    "-map", "0:v:0", "-frames:v", "1", "-update", "1",
  ];
  argv ~= ["-vf", filterChain(req.mediaInfo, opt), req.outputPath];
  return argv;
}

/// Runs one capture at a time on a worker thread.
final class ScreenshotRunner {
public:
  @disable this();

  /// `onDone` (must not be null) is called on the worker thread.
  this(void delegate() nothrow onDone) {
    assert(onDone !is null, "onDone must not be null");
    fOnDone = onDone;
    fMutex = new Mutex();
  }

  invariant {
    assert(fOnDone !is null);
    assert(fMutex !is null);
  }

  /// Runs `argv`, which writes `outputPath`. False, doing nothing, until the
  /// result of the previous capture was taken.
  bool start(string[] argv, string outputPath) {
    if (fBusy) {
      return false;
    }
    waitForCompletion();
    fBusy = true;
    fArgv = argv;
    fResult = ScreenshotResult(outputPath, "");
    fWorker = new Thread(&run);
    fWorker.start();
    return true;
  }

  /// The result of the finished capture; call once after `onDone`.
  ScreenshotResult takeResult() {
    fBusy = false;
    fMutex.lock();
    scope (exit) fMutex.unlock();
    return fResult;
  }

  /// Blocks until the worker, if any, has ended.
  void waitForCompletion() {
    if (fWorker !is null) {
      fWorker.join();
      fWorker = null;
    }
  }

private:
  void delegate() nothrow fOnDone;
  Mutex fMutex;
  /// Null when no worker was started or it was joined.
  Thread fWorker;
  string[] fArgv;
  ScreenshotResult fResult;
  /// Main thread only.
  bool fBusy;

  void run() {
    const string error = runCapture(fArgv);
    {
      fMutex.lock();
      scope (exit) fMutex.unlock();
      fResult.error = error;
    }
    fOnDone();
  }
}

private:

/// Empty when `argv` succeeded, else its last line of output.
string runCapture(const string[] argv) {
  import std.process : execute;
  import std.string : lastIndexOf, strip;

  try {
    const run = execute(argv);
    if (run.status == 0) {
      return "";
    }
    const string text = run.output.strip();
    return text.length > 0
      ? text[text.lastIndexOf('\n') + 1 .. $] : "ffmpeg failed";
  } catch (Exception e) {
    return e.msg;
  }
}

/// The `-vf` value: RGB first, so that odd crops are exact, then the export
/// filters without the even-dimension pads.
string filterChain(in MediaInfo info, const OptionsModel opt) {
  // A PNG has square pixels, so anamorphic video is stretched.
  const ScaleSize input = opt.inputScaleSize();
  const FrameSize shown = squarePixelSize(
    FrameSize(input.w, input.h), opt.inputScaleSar()
  );
  const bool stretch = shown != FrameSize(input.w, input.h);

  ReencodeRequest req;
  req.withMediaInfo(cast() info)
    .withCrop(opt.cropEnabled, opt.cropRect)
    .withRotate(opt.rotateEnabled, opt.rotateAngle)
    .withFlip(opt.flipHorizontal, opt.flipVertical)
    .withScale(
      opt.scaleEnabled || stretch,
      opt.scaleEnabled
        ? opt.outputScaleSize() : ScaleSize(shown.w, shown.h)
    );
  string[] filters;
  appendVideoFilters(filters, req);
  return filters.length > 0 ? "format=rgb24," ~ filters[1] : "format=rgb24";
}

version (unittest) {
  import yvidtrim.media.geometry : PixelAspect;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.model : CropRect;

  MediaInfo videoInfo() {
    MediaInfo info;
    StreamInfo vid;
    vid.kind = StreamKind.video;
    info.primaryVideoIndex = 0;
    info.streams ~= vid;
    return info;
  }
}

// The command seeks just before the frame; options shape the filter chain.
unittest {
  auto opt = new OptionsModel();
  opt.sourceWidth = 720;
  opt.sourceHeight = 576;
  auto req = ScreenshotRequest(
    videoInfo(), "/v/in.mkv", "/o.png", 2_000_000, false
  );
  assert(buildScreenshotArgv(req, opt) == [
    "ffmpeg", "-v", "error", "-n", "-ss", "0.000000", "-i", "/v/in.mkv",
    "-ss", "1.999000",
    "-map", "0:v:0", "-frames:v", "1", "-update", "1",
    "-vf", "format=rgb24", "/o.png",
  ]);

  req.ptsUs = 25_000_000;
  const late = buildScreenshotArgv(req, opt);
  assert(late[5] == "14.999000" && late[9] == "10.000000");

  req.ptsUs = 0;
  req.overwrite = true;
  const first = buildScreenshotArgv(req, opt);
  assert(first[3] == "-y" && first[5] == "0.000000");

  opt.cropEnabled = true;
  opt.cropRect = CropRect(1, 3, 301, 151);
  opt.cropPadEven = true;
  opt.flipHorizontal = true;
  assert(buildScreenshotArgv(req, opt)[$ - 2]
    == "format=rgb24,crop=301:151:1:3,hflip");

  // Typed scale values count only while scaling; no pad.
  opt.setScaleDimension(ScaleAxis.w, 601);
  opt.scalePadEven = true;
  assert(buildScreenshotArgv(req, opt)[$ - 2]
    == "format=rgb24,crop=301:151:1:3,hflip");
  opt.scaleEnabled = true;
  assert(buildScreenshotArgv(req, opt)[$ - 2]
    == "format=rgb24,crop=301:151:1:3,hflip,scale=601:301,setsar=1");

  // Anamorphic without scaling: stretched to square pixels.
  opt.scaleEnabled = false;
  opt.cropEnabled = false;
  opt.flipHorizontal = false;
  opt.sourceSar = PixelAspect(16, 15);
  assert(buildScreenshotArgv(req, opt)[$ - 2]
    == "format=rgb24,scale=768:576,setsar=1");
}

version (unittest) import yvidtrim.model : ScaleAxis;

// The runner reports failures and takes one capture at a time.
unittest {
  import core.atomic : atomicLoad, atomicStore;

  shared bool done;
  auto runner = new ScreenshotRunner(() nothrow { atomicStore(done, true); });
  assert(runner.start(["false"], "/o.png"));
  assert(!runner.start(["true"], "/p.png"));
  runner.waitForCompletion();
  assert(atomicLoad(done));
  const failed = runner.takeResult();
  assert(failed.outputPath == "/o.png" && failed.error == "ffmpeg failed");

  assert(runner.start(["true"], "/p.png"));
  runner.waitForCompletion();
  assert(runner.takeResult().error.length == 0);
}
