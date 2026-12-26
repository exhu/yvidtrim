/// Entry point for the `yvidtrim` video trimmer application.
module yvidtrim.app;

import std.path : absolutePath, baseName, dirName;
import std.process : environment;
import std.stdio : stderr, stdout, write, writeln;
import yguilib.app : App;
import yguilib.controls.register : registerStandardControls;
import yguilib.controls.scrollbars : ScrollbarModel;
import yguilib.model : ModelTracker;
import yguilib.settings : MouseOpenAction;
import yguilib.theme : ControlLook, ThemeKind;
import yguilib.utils.debugdraw : DebugDrawControllerBuilder;
import yguilib.utils.screenshot : ScreenshotControllerBuilder;
import yguilib.utils.uiscale : defaultUiScalePercent,
  UiScaleControllerBuilder;
import yvidtrim.cli : CliAction, CliOptions, CliParseResult, parseCliArgs;
import yvidtrim.clibs.sdl3 : yvidtrim_sdl3_audio_init, yvidtrim_sdl3_audio_quit;
import yvidtrim.commands : registerYvidtrimCommands;
import yvidtrim.controller : MainController, MainControllerParams;
import yvidtrim.media.player : PlayerSession, PlayerSessionParams,
  TransportHost;
import yvidtrim.media.probe : formatMediaInfoText, KeyframeIndex, MediaInfo,
  probeMediaFile, ProbeResult;
import yvidtrim.media.shuttle : ShuttleController, ShuttleParams;
import yvidtrim.model : MainModel, OptionsModel, OverlayKind;
import yvidtrim.uitree.mainview : MainEvents;
import yvidtrim.uitree.timeline : makeTimelineScrollbarModel;
import yvidtrim.user_config : isTutorialPending, loadControlLook,
  loadLastOpenDir, loadMouseOpenAction, loadOutputDir, loadTheme,
  loadUiScalePercent, loadUseOutputDir, loadUserKeyBindings,
  markTutorialShown, saveControlLook, saveLastOpenDir, saveMouseOpenAction,
  saveOutputDir, saveTheme, saveUiScalePercent, saveUseOutputDir,
  userConfigPath, userKeyBindingsPath;
import yvidtrim.version_info : yvidtrimVersionBanner;
import yvidtrim.view : MainView, MainViewParams;

int main(string[] args) {
  const CliParseResult cli = parseCliArgs(args);
  if (cli.action == CliAction.resetScale) {
    resetSavedUiScale();
    writeln("UI scale reset to 100%.");
    stdout.flush();
    return 0;
  }
  if (cli.action != CliAction.run) {
    if (cli.outputText.length > 0) {
      write(cli.outputText);
      stdout.flush();
    }
    if (cli.errorText.length > 0) {
      stderr.write(cli.errorText);
      stderr.flush();
    }
    return cli.exitCode;
  }
  const CliOptions opts = cli.options;

  ProbeResult probed;
  if (opts.inputPath.length > 0) {
    probed = probeMediaFile(opts.inputPath);
    if (!probed.ok) {
      stderr.writefln("Error: cannot probe '%s': %s", opts.inputPath,
        probed.errorMessage);
      return 1;
    }
  }

  runPlayerApp(probed, opts);
  return 0;
}

private:

void resetSavedUiScale() {
  const string configPath =
    userConfigPath((name) => environment.get(name));
  if (configPath.length > 0) {
    saveUiScalePercent(configPath, defaultUiScalePercent);
  }
}

void runPlayerApp(in ProbeResult probed, in CliOptions opts) {
  yvidtrim_sdl3_audio_init();
  scope (exit) yvidtrim_sdl3_audio_quit();

  const bool hasMedia = opts.inputPath.length > 0 && probed.ok;
  MediaInfo info = hasMedia ? copyMediaInfo(probed.info) : MediaInfo.init;
  KeyframeIndex kf = hasMedia ? probed.keyframes : KeyframeIndex.init;

  const string title = hasMedia
    ? "yvidtrim - " ~ baseName(info.path) : "yvidtrim";
  auto app = App.makeAppWithTitleWh(
    title, opts.windowWidth, opts.windowHeight
  );
  const string configPath =
    userConfigPath((name) => environment.get(name));
  const bool tutorialPending = isTutorialPending(configPath);
  MainModel initialModel = makeInitialModel(info, kf);
  if (tutorialPending || opts.showTutorial) {
    initialModel.activeOverlay = OverlayKind.tutorial;
  }
  if (opts.resetScale) {
    initialModel.uiScalePercent = defaultUiScalePercent;
    if (configPath.length > 0) {
      saveUiScalePercent(configPath, defaultUiScalePercent);
    }
  } else {
    initialModel.uiScalePercent = loadUiScalePercent(configPath);
  }
  auto modelTracker = ModelTracker!MainModel(initialModel);

  void storeUiScale(int percent) {
    auto m = modelTracker.edit();
    m.uiScalePercent = percent;
    modelTracker.commit(m);
    if (configPath.length > 0) {
      saveUiScalePercent(configPath, percent);
    }
  }

  void storeTheme(ThemeKind kind) {
    if (configPath.length > 0) {
      saveTheme(configPath, kind);
    }
  }

  void storeControlLook(ControlLook look) {
    if (configPath.length > 0) {
      saveControlLook(configPath, look);
    }
  }

  void storeMouseOpenAction(MouseOpenAction action) {
    if (configPath.length > 0) {
      saveMouseOpenAction(configPath, action);
    }
  }

  void storeLastOpenDir(string dir) {
    if (configPath.length > 0) {
      saveLastOpenDir(configPath, dir);
    }
  }

  void storeOutputDir(string dir) {
    if (configPath.length > 0) {
      saveOutputDir(configPath, dir);
    }
  }

  void storeUseOutputDir(bool enabled) {
    if (configPath.length > 0) {
      saveUseOutputDir(configPath, enabled);
    }
  }

  const string initialLastOpenDir = loadLastOpenDir(configPath);
  const bool initialUseOutputDir = loadUseOutputDir(configPath);
  const string initialOutputDir = initialUseOutputDir
    ? loadOutputDir(configPath) : "";
  if (hasMedia) {
    storeLastOpenDir(dirName(absolutePath(info.path)));
  }

  // Before the view is built, so that the first frame has the saved theme.
  app.getUi().getTheme().setKind(loadTheme(configPath));
  app.getUi().getTheme().setLook(loadControlLook(configPath));
  app.getUi().getSettings().setMouseOpenAction(
    loadMouseOpenAction(configPath)
  );
  registerUiSystems(app);
  registerYvidtrimCommands(app.getUi());
  // Building these registers their commands, so that the user's key bindings
  // can name them; loaded before the view, whose tooltips show the keys.
  auto screenshots = ScreenshotControllerBuilder.make(app.getUi()).build();
  auto debugDraw = DebugDrawControllerBuilder.make(app.getUi()).build();
  auto uiScale = UiScaleControllerBuilder.make(app.getUi())
    .withInitialPercent(initialModel.uiScalePercent)
    .withChangeCallback(&storeUiScale)
    .build();
  loadUserKeyBindings(app.getUi().getCommands(),
    userKeyBindingsPath((name) => environment.get(name)));
  const events =
    app.getUi().getEvents().registerSet!MainEvents("yvidtrim.main");

  PlayerSession session = null;
  if (hasMedia) {
    PlayerSessionParams sessionParams;
    sessionParams.withUi(app.getUi()).withMediaInfo(info).withKeyframes(kf)
      .withEosEvent(events.videoEos.id)
      .withSwDecode(opts.swDecode);
    session = new PlayerSession(sessionParams);
  }
  scope (exit) {
    if (session !is null) {
      session.close();
    }
  }

  auto sbTracker = ModelTracker!ScrollbarModel(makeInitialScrollbarModel(info));
  auto initOpts = new OptionsModel();
  initOpts.outputDir = initialOutputDir;
  initOpts.useOutputDir = initialUseOutputDir;
  auto optionsTracker = ModelTracker!OptionsModel(initOpts);

  MainViewParams vp;
  vp.withUi(app.getUi())
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withStream(hasMedia && info.hasVideo() ? session.getStream() : null);
  auto view = new MainView(vp);
  if (hasMedia && info.hasVideo()) {
    session.setVideoWidget(view.getVideoWidget());
    session.notifyClockChanged();
  }
  app.withRootWidget(view.getRootWidget());

  if (opts.fullscreen) {
    app.getUi().setFullscreen(true);
  }

  auto shuttle = makeShuttle(session, info, kf);
  MainControllerParams cp;
  cp.withUi(app.getUi())
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withOptionsTracker(optionsTracker)
    .withEvents(events)
    .withView(view)
    .withShuttle(shuttle)
    .withMediaInfo(info)
    .withKeyframes(kf)
    .withSession(session)
    .withExplicitOutput(opts.explicitOutput)
    .withOutputDir(opts.outputDir)
    .withOverwrite(opts.overwrite)
    .withUiScale(uiScale)
    .withThemeStore(&storeTheme)
    .withControlLookStore(&storeControlLook)
    .withMouseOpenActionStore(&storeMouseOpenAction)
    .withLastOpenDirStore(&storeLastOpenDir)
    .withOutputDirStore(&storeOutputDir)
    .withUseOutputDirStore(&storeUseOutputDir)
    .withLastOpenDir(initialLastOpenDir)
    .withSwDecode(opts.swDecode)
    .withOpenOnStartup(!hasMedia);
  auto controller = new MainController(cp);
  app.getUi().pushController(controller);
  // UI scale keys, F12 screenshots and Alt+F12 debug draw; pushed last to see
  // keys first.
  app.getUi().pushController(uiScale);
  app.getUi().pushController(screenshots);
  app.getUi().pushController(debugDraw);
  view.update();

  // Only now, so that a failed start does not use up the tutorial.
  if (tutorialPending) {
    markTutorialShown(configPath);
  }
  app.run();
  // Quitting with the UI scale dialog open must not keep the previewed scale.
  controller.cancelUiScaleAdjust();

  if (controller.shouldDumpOnExit()) {
    writeln("# Unexported In/Out marks -- export command(s):");
    write(controller.formatExitDump());
    stdout.flush();
  }
}

void registerUiSystems(App app) {
  registerStandardControls(app.getUi());
}

final class NullTransportHost : TransportHost {
  override uint seek(long targetUs, bool keyframeOnly) {
    return 0;
  }

  override void play() {
  }

  override void pause() {
  }

  override void setPlaybackRate(float r) {
  }

  override void setAudioEnabled(bool enabled) {
  }

  override void setMuted(bool enabled) {
  }

  override long getClockNowUs() {
    return 0;
  }

  override void notifyClockChanged() {
  }
}

ShuttleController makeShuttle(
  PlayerSession session,
  in MediaInfo info,
  in KeyframeIndex kf
) {
  const long fd = info.frameDurationUs > 0 ? info.frameDurationUs : 40_000;
  TransportHost host = session;
  if (host is null) {
    host = new NullTransportHost();
  }
  ShuttleParams sp;
  sp.withHost(host)
    .withKeyframes(kf)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(fd)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(info.hasVideo());
  return new ShuttleController(sp);
}

MainModel makeInitialModel(in MediaInfo info, in KeyframeIndex kf) {
  auto m = new MainModel();
  const bool hasMedia = info.path.length > 0;
  m.hasMedia = hasMedia;
  m.hasVideo = hasMedia && info.hasVideo();
  m.durationUs = info.durationUs;
  m.frameDurationUs = info.frameDurationUs > 0 ? info.frameDurationUs : 40_000;
  m.markInUs = 0;
  m.markOutUs = info.lastPositionUs;
  m.filename = hasMedia ? baseName(info.path) : "";
  m.fullPath = info.path;
  m.infoText = hasMedia
    ? formatMediaInfoText(info, kf) ~ "\n\n" ~ yvidtrimVersionBanner()
    : "";
  return m;
}

ScrollbarModel makeInitialScrollbarModel(in MediaInfo info) {
  return makeTimelineScrollbarModel(info.durationUs, info.frameDurationUs);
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
