/// Entry point for the `yvidtrim` video trimmer application.
module yvidtrim.app;

import std.path : baseName;
import std.process : environment;
import std.stdio : stderr, stdout, write, writeln;
import yguilib.app : App;
import yguilib.controls.register : registerStandardControls;
import yguilib.controls.scrollbars : ScrollbarModel;
import yguilib.model : ModelTracker;
import yguilib.theme : ControlLook, ThemeKind;
import yguilib.utils.debugdraw : DebugDrawControllerBuilder;
import yguilib.utils.screenshot : ScreenshotControllerBuilder;
import yguilib.utils.uiscale : defaultUiScalePercent,
  UiScaleControllerBuilder;
import yvidtrim.cli : CliAction, CliOptions, CliParseResult, parseCliArgs;
import yvidtrim.clibs.sdl3 : yvidtrim_sdl3_audio_init, yvidtrim_sdl3_audio_quit;
import yvidtrim.commands : registerYvidtrimCommands;
import yvidtrim.controller : MainController, MainControllerParams;
import yvidtrim.media.player : PlayerSession, PlayerSessionParams;
import yvidtrim.media.probe : formatMediaInfoText, KeyframeIndex, MediaInfo,
  probeMediaFile, ProbeResult;
import yvidtrim.media.shuttle : ShuttleController, ShuttleParams;
import yvidtrim.model : MainModel, OptionsModel, OverlayKind;
import yvidtrim.uitree.mainview : MainEvents;
import yvidtrim.uitree.timeline : makeTimelineScrollbarModel;
import yvidtrim.user_config : isTutorialPending, loadControlLook, loadTheme,
  loadUiScalePercent, loadUserKeyBindings, markTutorialShown, saveControlLook,
  saveTheme, saveUiScalePercent, userConfigPath, userKeyBindingsPath;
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

  MediaInfo info = copyMediaInfo(probed.info);
  KeyframeIndex kf = probed.keyframes;

  auto app = App.makeAppWithTitleWh(
    "yvidtrim - " ~ baseName(info.path), opts.windowWidth, opts.windowHeight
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

  // Before the view is built, so that the first frame has the saved theme.
  app.getUi().getTheme().setKind(loadTheme(configPath));
  app.getUi().getTheme().setLook(loadControlLook(configPath));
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

  PlayerSessionParams sessionParams;
  sessionParams.withUi(app.getUi()).withMediaInfo(info).withKeyframes(kf)
    .withEosEvent(events.videoEos.id)
    .withSwDecode(opts.swDecode);
  auto session = new PlayerSession(sessionParams);
  scope (exit) session.close();

  auto sbTracker = ModelTracker!ScrollbarModel(makeInitialScrollbarModel(info));
  auto optionsTracker = ModelTracker!OptionsModel(new OptionsModel());

  MainViewParams vp;
  vp.withUi(app.getUi())
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withStream(info.hasVideo() ? session.getStream() : null);
  auto view = new MainView(vp);
  if (info.hasVideo()) {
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
    .withControlLookStore(&storeControlLook);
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
  m.infoText = formatMediaInfoText(info, kf) ~ "\n\n" ~ yvidtrimVersionBanner();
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
