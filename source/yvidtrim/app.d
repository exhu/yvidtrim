/// Entry point for the `yvidtrim` video trimmer application.
module yvidtrim.app;

import std.path : baseName;
import std.stdio : stderr, stdout, write, writeln;
import yguilib.app : App;
import yguilib.controls.scrollbars : registerScrollbars, ScrollbarModel;
import yguilib.controls.tooltip : TooltipSystem;
import yguilib.controls.virtlist : registerVirtList;
import yguilib.model : ModelTracker;
import yvidtrim.clibs.sdl3 : yvidtrim_sdl3_audio_init, yvidtrim_sdl3_audio_quit;
import yvidtrim.controller : MainController, MainControllerParams;
import yvidtrim.media.player : PlayerSession, PlayerSessionParams;
import yvidtrim.media.probe : formatMediaInfoText, KeyframeIndex, MediaInfo,
  probeMediaFile, ProbeResult;
import yvidtrim.media.shuttle : ShuttleController, ShuttleParams;
import yvidtrim.model : MainModel;
import yvidtrim.view : MainView, MainViewParams;

int main(string[] args) {
  CliOptions opts;
  if (!parseCliArgs(args, opts)) {
    return opts.exitCode;
  }

  const ProbeResult probed = probeMediaFile(opts.inputPath);
  if (!probed.ok) {
    stderr.writefln("Error: cannot probe '%s': %s", opts.inputPath,
      probed.errorMessage);
    return 1;
  }

  runPlayerApp(probed, opts);
  return 0;
}

private:

struct CliOptions {
  string inputPath;
  string explicitOutput;
  bool overwrite;
  int exitCode = 1;
}

bool parseCliArgs(string[] args, ref CliOptions opts) {
  import std.getopt : config, defaultGetoptPrinter, getopt, GetOptException;

  try {
    auto helpInfo = getopt(
      args,
      config.bundling,
      "o|output", "Output media file path", &opts.explicitOutput,
      "y|overwrite", "Overwrite existing output file", &opts.overwrite
    );
    if (helpInfo.helpWanted) {
      defaultGetoptPrinter(
        "Usage: yvidtrim [options] <media-file>", helpInfo.options
      );
      opts.exitCode = 0;
      return false;
    }
  } catch (GetOptException ex) {
    stderr.writefln("Error: %s", ex.msg);
    stderr.writeln("Run 'yvidtrim --help' for usage.");
    opts.exitCode = 1;
    return false;
  }

  if (args.length != 2 || args[1].length == 0) {
    stderr.writeln("Error: expected exactly one <media-file> argument.");
    stderr.writeln("Usage: yvidtrim [options] <media-file>");
    opts.exitCode = 1;
    return false;
  }
  opts.inputPath = args[1];
  return true;
}

void runPlayerApp(in ProbeResult probed, in CliOptions opts) {
  yvidtrim_sdl3_audio_init();
  scope (exit) yvidtrim_sdl3_audio_quit();

  MediaInfo info = copyMediaInfo(probed.info);
  KeyframeIndex kf = probed.keyframes;

  auto app = App.makeAppWithTitleWh(
    "yvidtrim - " ~ baseName(info.path), 1280, 720
  );
  registerUiSystems(app);

  PlayerSessionParams sessionParams;
  sessionParams.withUi(app.ui).withMediaInfo(info).withKeyframes(kf);
  auto session = new PlayerSession(sessionParams);
  scope (exit) session.close();

  auto modelTracker = ModelTracker!MainModel(makeInitialModel(info, kf));
  auto sbTracker = ModelTracker!ScrollbarModel(makeInitialScrollbarModel(info));

  MainViewParams vp;
  vp.withUi(app.ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withStream(info.hasVideo() ? session.stream() : null);
  auto view = new MainView(vp);
  if (info.hasVideo()) {
    session.videoWidget(view.videoWidget());
    session.notifyClockChanged();
  }
  app.withRootWidget(view.rootWidget());

  auto shuttle = makeShuttle(session, info, kf);
  MainControllerParams cp;
  cp.withUi(app.ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withView(view)
    .withShuttle(shuttle)
    .withMediaInfo(info)
    .withKeyframes(kf)
    .withSession(session)
    .withExplicitOutput(opts.explicitOutput)
    .withOverwrite(opts.overwrite);
  auto controller = new MainController(cp);
  app.ui.pushController(controller);
  view.update();

  app.run();

  if (controller.shouldDumpOnExit()) {
    writeln("# Unexported In/Out marks -- smart-cut command(s):");
    write(controller.formatExitDump());
    stdout.flush();
  }
}

void registerUiSystems(App app) {
  app.ui.registerWidgetSystem(new TooltipSystem());
  app.ui.pushController(registerScrollbars(app.ui));
  app.ui.pushController(registerVirtList(app.ui));
}

ShuttleController makeShuttle(
  PlayerSession session,
  in MediaInfo info,
  in KeyframeIndex kf
) {
  const long fd = info.frameDurationUs > 0 ? info.frameDurationUs : 40_000;
  ShuttleParams sp;
  sp.withHost(session)
    .withKeyframes(kf)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(fd)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(info.hasVideo());
  return new ShuttleController(sp);
}

MainModel makeInitialModel(in MediaInfo info, in KeyframeIndex kf) {
  auto m = new MainModel();
  m.hasVideo = info.hasVideo();
  m.durationUs = info.durationUs;
  m.frameDurationUs = info.frameDurationUs > 0 ? info.frameDurationUs : 40_000;
  m.markInUs = 0;
  m.markOutUs = info.lastPositionUs;
  m.filename = baseName(info.path);
  m.fullPath = info.path;
  m.infoText = formatMediaInfoText(info, kf);
  return m;
}

ScrollbarModel makeInitialScrollbarModel(in MediaInfo info) {
  const long maxMs = info.durationUs > 0 ? info.durationUs / 1000 : 0;
  const long visMs = maxMs > 40 ? maxMs / 40 : 1;
  const long stepMs = info.frameDurationUs >= 1000
    ? info.frameDurationUs / 1000
    : 1;
  return new ScrollbarModel()
    .withRange(0, maxMs)
    .withValue(0)
    .withVisibleSize(visMs)
    .withStepSize(stepMs);
}

MediaInfo copyMediaInfo(in MediaInfo src) {
  MediaInfo copy;
  copy.path = src.path;
  copy.formatName = src.formatName;
  copy.durationUs = src.durationUs;
  copy.startTimeUs = src.startTimeUs;
  copy.bitRate = src.bitRate;
  copy.primaryVideoIndex = src.primaryVideoIndex;
  copy.primaryAudioIndex = src.primaryAudioIndex;
  copy.frameDurationUs = src.frameDurationUs;
  copy.lastPositionUs = src.lastPositionUs;
  copy.streams = src.streams.dup;
  return copy;
}
