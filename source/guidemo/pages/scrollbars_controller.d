/**
 * scrollbars_controller.d - Page 6 controller for Scrollbars showcase.
 */
module guidemo.pages.scrollbars_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.model : DemoModel, DemoPage, ScrollbarsPageModel;
import guidemo.pages.scrollbars_page : ScrollbarsPage, ScrollbarsPageEvents,
  ScrollbarsPageTrackers, playgroundDefaultWidth;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.controls.scrollbars : ScrollbarModel;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;

/// Parameters for constructing ScrollbarsPageController.
alias ScrollbarsPageControllerParams =
  PageControllerParams!(ScrollbarsPage, ScrollbarsPageTrackers);

/// Minimum playground scrollbar width in pixels.
enum float playgroundMinWidth = 260.0f;
/// Playground scrollbar width change per narrow/widen click.
enum float playgroundWidthStep = 75.0f;

/// Controller handling Page 6 scrollbar position and playground events.
final class ScrollbarsPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref ScrollbarsPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!ScrollbarsPageEvents();
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.tracker = ModelTracker!ScrollbarsPageModel.from(
      params.getTrackers().page
    );
    this.playgroundTracker = ModelTracker!ScrollbarModel.from(
      params.getTrackers().playground
    );
    this.page = params.page;
    syncPageStatus(
      this.demoTracker,
      DemoPage.scrollbars,
      page.formatStatus()
    );
  }

  invariant {
    assert(page !is null);
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    const bool playgroundChanged = playgroundTracker.update();
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.scrollbars,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
      requestUpdate();
    }
    return (demoChanged || pageChanged || playgroundChanged || statusChanged)
      ? Effects.withView()
      : Effects();
  }

  override bool updateView() {
    page.update();
    return true;
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }

    if (handleScrollEvent(ev) || handleMutation(ev.getView().id)) {
      requestUpdate();
      return HandleResult.consumedUpdate();
    }
    return super.handleEvent(ev);
  }

private:
  bool handleScrollEvent(in AppEvent ev) {
    import yguilib.controls.scrollbars : ScrollPos;

    const EventId id = ev.getView().id;
    auto model = tracker.edit();
    bool handled = true;
    if (id == fEvents.horizScroll) {
      model.hScroll = ev.getView().payload.get!ScrollPos().offset;
    } else if (id == fEvents.vertScroll) {
      model.vScroll = ev.getView().payload.get!ScrollPos().offset;
    } else if (id == fEvents.liveScroll) {
      model.liveValue = ev.getView().payload.get!ScrollPos().offset;
      model.liveEventCount += 1;
    } else if (id == fEvents.releaseScroll) {
      model.releaseValue = ev.getView().payload.get!ScrollPos().offset;
      model.releaseEventCount += 1;
    } else if (id == fEvents.jumpScroll) {
      model.jumpValue = ev.getView().payload.get!ScrollPos().offset;
      model.jumpEventCount += 1;
    } else if (id == fEvents.playgroundScroll) {
      model.playgroundValue = ev.getView().payload.get!ScrollPos().offset;
    } else {
      handled = false;
    }
    tracker.commit(model);
    return handled;
  }

  bool handleMutation(EventId id) {
    if (id == fEvents.visDec) {
      shrinkVisibleSize();
    } else if (id == fEvents.visInc) {
      growVisibleSize();
    } else if (id == fEvents.rangeToggle) {
      togglePlaygroundRange();
    } else if (id == fEvents.narrowBar) {
      commitBarWidth(narrowedWidth(tracker.getModel().playgroundBarWidth));
    } else if (id == fEvents.widenBar) {
      commitBarWidth(widenedWidth(tracker.getModel().playgroundBarWidth));
    } else if (id == fEvents.resetBar) {
      resetPlayground();
    } else {
      return false;
    }
    return true;
  }

  /// Halves the playground visible size (min 20).
  void shrinkVisibleSize() {
    auto m = playgroundTracker.edit();
    if (m.visibleSize > 20) {
      m.visibleSize = (m.visibleSize > 100) ? (m.visibleSize / 2) : 20;
    }
    playgroundTracker.commit(m);
  }

  /// Doubles the playground visible size (max 1000).
  void growVisibleSize() {
    auto m = playgroundTracker.edit();
    if (m.visibleSize < 1000) {
      m.visibleSize = (m.visibleSize < 500) ? (m.visibleSize * 2) : 1000;
    }
    playgroundTracker.commit(m);
  }

  /// Toggles the playground range max between 1000 and 10000.
  void togglePlaygroundRange() {
    auto m = playgroundTracker.edit();
    m.max = (m.max <= 1000) ? 10000 : 1000;
    if (m.value > m.max) {
      m.value = m.max;
    }
    playgroundTracker.commit(m);
    syncPlaygroundValue();
  }

  /// Resets the playground scrollbar model and width to defaults.
  void resetPlayground() {
    auto m = playgroundTracker.edit();
    m.min = 0;
    m.max = 1000;
    m.value = 200;
    m.visibleSize = 200;
    m.stepSize = 50;
    playgroundTracker.commit(m);
    commitBarWidth(playgroundDefaultWidth);
    syncPlaygroundValue();
  }

  /// Copies the playground scrollbar value into the page model.
  void syncPlaygroundValue() {
    auto model = tracker.edit();
    model.playgroundValue = playgroundTracker.getModel().value;
    tracker.commit(model);
  }

  /// Stores the playground bar `width` in the page model.
  void commitBarWidth(float width) {
    auto model = tracker.edit();
    model.playgroundBarWidth = width;
    tracker.commit(model);
  }

  /// Returns `width` narrowed by one step (min `playgroundMinWidth`).
  static float narrowedWidth(float width) {
    if (width <= playgroundMinWidth) {
      return width;
    }
    const float w = width - playgroundWidthStep;
    return (w < playgroundMinWidth) ? playgroundMinWidth : w;
  }

  /// Returns `width` widened by one step (max `playgroundDefaultWidth`).
  static float widenedWidth(float width) {
    if (width >= playgroundDefaultWidth) {
      return width;
    }
    const float w = width + playgroundWidthStep;
    return (w > playgroundDefaultWidth) ? playgroundDefaultWidth : w;
  }

  const ScrollbarsPageEvents fEvents;
  ModelTracker!DemoModel demoTracker;
  ModelTracker!ScrollbarsPageModel tracker;
  ModelTracker!ScrollbarModel playgroundTracker;
  ScrollbarsPage page;
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : UiSystem, makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  ScrollbarsPageController makeController(
    UiSystem ui,
    Widget root,
    ref ModelTracker!DemoModel demoTracker,
    ref ScrollbarsPageTrackers trackers
  ) {
    auto page = new ScrollbarsPage(ui, root, trackers);
    ScrollbarsPageControllerParams params;
    params.withUi(ui)
      .withDemoTracker(demoTracker)
      .withTrackers(trackers)
      .withPage(page);
    return new ScrollbarsPageController(params);
  }

  auto ui = makeHeadlessUiSystem();
  auto root = new Widget(ui.nextWidgetId());
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto trackers = ScrollbarsPageTrackers.make();
  auto ctrl = makeController(ui, root, demoTracker, trackers);

  import yguilib.controls.scrollbars : ScrollPos;

  const events = ui.getEvents().set!ScrollbarsPageEvents();
  auto evHScroll = ViewAppEventBuilder(events.horizScroll)
    .payload(ScrollPos(120))
    .build();
  assert(ctrl.handleEvent(evHScroll).consume);
  assert(trackers.page.getModel().hScroll == 120);

  auto evLive = ViewAppEventBuilder(events.liveScroll)
    .payload(ScrollPos(480))
    .build();
  assert(ctrl.handleEvent(evLive).consume);
  assert(trackers.page.getModel().liveValue == 480);
  assert(trackers.page.getModel().liveEventCount == 1);
  auto evJump = ViewAppEventBuilder(events.jumpScroll)
    .payload(ScrollPos(610))
    .build();
  assert(ctrl.handleEvent(evJump).consume);
  assert(trackers.page.getModel().jumpValue == 610);
  assert(trackers.page.getModel().jumpEventCount == 1);

  // Playground mutations edit the shared trackers
  auto evVisDec = ViewAppEventBuilder(events.visDec).build();
  assert(ctrl.handleEvent(evVisDec).consume);
  assert(trackers.playground.getModel().visibleSize == 100);
  auto evRange = ViewAppEventBuilder(events.rangeToggle).build();
  assert(ctrl.handleEvent(evRange).consume);
  assert(trackers.playground.getModel().max == 10000);
  auto evNarrow = ViewAppEventBuilder(events.narrowBar).build();
  assert(ctrl.handleEvent(evNarrow).consume);
  assert(trackers.page.getModel().playgroundBarWidth == 495.0f);
  auto evReset = ViewAppEventBuilder(events.resetBar).build();
  assert(ctrl.handleEvent(evReset).consume);
  assert(trackers.playground.getModel().max == 1000);
  assert(trackers.playground.getModel().visibleSize == 200);
  assert(trackers.page.getModel().playgroundBarWidth == playgroundDefaultWidth);
  assert(trackers.page.getModel().playgroundValue == 200);

  // Unrelated event is not consumed
  const otherEvId = ui.getEvents().register("test.scrollbars.other");
  auto evOther = ViewAppEventBuilder(otherEvId).build();
  auto hrOther = ctrl.handleEvent(evOther);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // Phase 2 update() detects activePage changes
  auto demoTracker2 = ModelTracker!DemoModel(new DemoModel());
  auto trackers2 = ScrollbarsPageTrackers.make();
  auto ctrl2 = makeController(ui, root, demoTracker2, trackers2);
  auto dm = demoTracker2.edit();
  dm.activePage = DemoPage.scrollbars;
  demoTracker2.commit(dm);
  assert(ctrl2.update() == Effects.withView());
  assert(ctrl2.update() == Effects());
  ctrl2.updateView();
}
