/**
 * textedit_controller.d - Page 13 controller validating and committing the
 * text edit showcase fields.
 */
module guidemo.pages.textedit_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.model : DemoModel, DemoPage, TextEditPageModel;
import guidemo.pages.textedit_page : TextEditPage, TextEditPageEvents,
  TextEditPageTrackers;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.widgets.text_edit_comp : TextEditModel, TextEditPayload,
  TextSelection;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;

/// Parameters for constructing TextEditPageController.
alias TextEditPageControllerParams =
  PageControllerParams!(TextEditPage, TextEditPageTrackers);

/// Characters stripped from the file name field.
enum string forbiddenFileNameChars = "/\\:*?\"<>|";

/// Controller validating and committing the Page 13 text edits.
final class TextEditPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref TextEditPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!TextEditPageEvents();
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.trackers = TextEditPageTrackers.from(params.getTrackers());
    this.page = params.page;
    syncPageStatus(this.demoTracker, DemoPage.textEdit, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    bool pageChanged = trackers.page.update();
    pageChanged = trackers.any.update() || pageChanged;
    pageChanged = trackers.timecode.update() || pageChanged;
    pageChanged = trackers.fileName.update() || pageChanged;
    pageChanged = trackers.clipboard.update() || pageChanged;
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.textEdit,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
      requestUpdate();
    }
    return (demoChanged || pageChanged || statusChanged)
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
    const EventId id = ev.getView().id;
    if (id == fEvents.anyEdited) {
      return handleAnyEdited(payloadFromEvent(ev));
    }
    if (id == fEvents.timecodeEdited) {
      return handleTimecodeEdited(payloadFromEvent(ev));
    }
    if (id == fEvents.fileNameEdited) {
      return handleFileNameEdited(payloadFromEvent(ev));
    }
    if (id == fEvents.clipboardEdited) {
      return handleClipboardEdited(payloadFromEvent(ev));
    }
    if (id == fEvents.anySelection) {
      return storeSelection(trackers.any, ev);
    }
    if (id == fEvents.timecodeSelection) {
      return storeSelection(trackers.timecode, ev);
    }
    if (id == fEvents.fileNameSelection) {
      return storeSelection(trackers.fileName, ev);
    }
    if (id == fEvents.clipboardSelection) {
      return storeSelection(trackers.clipboard, ev);
    }
    return super.handleEvent(ev);
  }

private:
  /// Returns the edited payload of `ev`.
  static TextEditPayload payloadFromEvent(in AppEvent ev) {
    return ev.getView().payload.get!TextEditPayload();
  }

  HandleResult handleAnyEdited(TextEditPayload p) {
    commitPayload(trackers.any, p);
    logEvent("any: accepted \"" ~ p.text ~ "\"", true);
    return updated();
  }

  HandleResult handleTimecodeEdited(TextEditPayload p) {
    if (!isTimecodeText(p.text)) {
      // The edit model is left untouched, so the field reverts.
      logEvent("timecode: rejected \"" ~ p.text ~ "\"", false);
      return updated();
    }
    commitPayload(trackers.timecode, p);
    logEvent("timecode: accepted \"" ~ p.text ~ "\"", true);
    return updated();
  }

  HandleResult handleFileNameEdited(TextEditPayload p) {
    auto s = sanitizedFileName(p);
    const bool stripped = s.text.length != p.text.length;
    commitPayload(trackers.fileName, s);
    logEvent(
      stripped
        ? "file name: stripped to \"" ~ s.text ~ "\""
        : "file name: accepted \"" ~ p.text ~ "\"",
      true
    );
    return updated();
  }

  HandleResult handleClipboardEdited(TextEditPayload p) {
    commitPayload(trackers.clipboard, p);
    logEvent("textInput: accepted \"" ~ p.text ~ "\"", true);
    return updated();
  }

  /// Stores cursor and selection of a selection event in `t`'s model.
  HandleResult storeSelection(
    ref ModelTracker!TextEditModel t,
    in AppEvent ev
  ) {
    const sel = ev.getView().payload.get!TextSelection();
    auto m = t.edit();
    m.cursor = sel.cursor;
    m.selStart = sel.selStart;
    m.selEnd = sel.selEnd;
    t.commit(m);
    return updated();
  }

  /// Commits text, cursor and selection of `p` to `t`'s model.
  static void commitPayload(
    ref ModelTracker!TextEditModel t,
    const TextEditPayload p
  ) {
    auto m = t.edit();
    m.text = p.text;
    m.cursor = p.cursor;
    m.selStart = p.selStart;
    m.selEnd = p.selEnd;
    t.commit(m);
  }

  /// Records `description` as the last event and counts the commit.
  void logEvent(string description, bool accepted) {
    auto m = trackers.page.edit();
    m.lastEvent = description;
    if (accepted) {
      m.accepted++;
    } else {
      m.rejected++;
    }
    trackers.page.commit(m);
  }

  static HandleResult updated() {
    return HandleResult.consumedUpdate();
  }

  const TextEditPageEvents fEvents;
  ModelTracker!DemoModel demoTracker;
  TextEditPageTrackers trackers;
  TextEditPage page;
}

/// True when `text` holds only digits, ':' and '.'.
bool isTimecodeText(string text) {
  foreach (char c; text) {
    if (!((c >= '0' && c <= '9') || c == ':' || c == '.')) {
      return false;
    }
  }
  return true;
}

/**
 * Returns `p` with `forbiddenFileNameChars` stripped; cursor and selection
 * move left by the stripped bytes before them (clamped to the new text).
 */
TextEditPayload sanitizedFileName(const TextEditPayload p) {
  import std.algorithm.comparison : min;
  import std.string : indexOf;

  TextEditPayload res;
  size_t[3] indices = [p.cursor, p.selStart, p.selEnd];
  size_t[3] shifted = indices;
  foreach (i, char c; p.text) {
    if (forbiddenFileNameChars.indexOf(c) < 0) {
      res.text ~= c;
      continue;
    }
    foreach (k; 0 .. indices.length) {
      if (i < indices[k]) {
        shifted[k]--;
      }
    }
  }
  res.cursor = min(shifted[0], res.text.length);
  res.selStart = min(shifted[1], res.text.length);
  res.selEnd = min(shifted[2], res.text.length);
  return res;
}

unittest {
  import yguilib.controls.text_input : registerTextInput;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerTextInput(ui));
  auto root = new Widget(ui.nextWidgetId());
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto trackers = TextEditPageTrackers.make();
  auto page = new TextEditPage(ui, root, trackers);
  TextEditPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(trackers)
    .withPage(page);
  auto ctrl = new TextEditPageController(params);

  const events = ui.getEvents().set!TextEditPageEvents();
  AppEvent editedEv(EventId id, string text, size_t cursor) {
    auto p = TextEditPayload(text, cursor, cursor, cursor);
    return ViewAppEventBuilder(id).payload(p).build();
  }

  // Any text: accepted and committed with its selection.
  const hr = ctrl.handleEvent(editedEv(events.anyEdited, "abc", 2));
  assert(hr.effects.update && hr.consume);
  assert(trackers.any.getModel().text == "abc");
  assert(trackers.any.getModel().cursor == 2);
  assert(trackers.page.getModel().accepted == 1);

  // Timecode: valid text accepted, invalid rejected (model unchanged).
  ctrl.handleEvent(editedEv(events.timecodeEdited, "01:02.5", 7));
  assert(trackers.timecode.getModel().text == "01:02.5");
  const tcVersion = trackers.timecode.getModel().getModelVersion();
  assert(ctrl.handleEvent(
    editedEv(events.timecodeEdited, "01:x2", 3)
  ).consume);
  assert(trackers.timecode.getModel().text == "01:02.5");
  assert(trackers.timecode.getModel().getModelVersion() == tcVersion);
  assert(trackers.page.getModel().rejected == 1);
  assert(trackers.page.getModel().accepted == 2);
  assert(trackers.page.getModel().lastEvent == "timecode: rejected \"01:x2\"");

  // File name: forbidden characters stripped, cursor shifted.
  ctrl.handleEvent(editedEv(events.fileNameEdited, "a/b:c*.mp4", 6));
  assert(trackers.fileName.getModel().text == "abc.mp4");
  assert(trackers.fileName.getModel().cursor == 3);
  assert(trackers.page.getModel().lastEvent == "file name: stripped to " ~
    "\"abc.mp4\"");
  ctrl.handleEvent(editedEv(events.fileNameEdited, "ok.txt", 2));
  assert(trackers.page.getModel().lastEvent
    == "file name: accepted \"ok.txt\"");
  assert(trackers.page.getModel().accepted == 4);

  // Composite TextInput: accepted and committed.
  assert(ctrl.handleEvent(
    editedEv(events.clipboardEdited, "pasted", 6)
  ).consume);
  assert(trackers.clipboard.getModel().text == "pasted");
  assert(trackers.clipboard.getModel().cursor == 6);
  assert(trackers.page.getModel().lastEvent
    == "textInput: accepted \"pasted\"");
  assert(trackers.page.getModel().accepted == 5);

  // Selection events store cursor and selection in the matching model.
  auto selEv = ViewAppEventBuilder(events.anySelection)
    .payload(TextSelection(1, 1, 3))
    .build();
  assert(ctrl.handleEvent(selEv).consume);
  assert(trackers.any.getModel().cursor == 1);
  assert(trackers.any.getModel().selStart == 1
    && trackers.any.getModel().selEnd == 3);
  assert(trackers.any.getModel().text == "abc");

  // Labels sync; the status is synced only for the active page.
  assert(ctrl.update() == Effects.withView());
  ctrl.updateView();
  assert(page.getAnyValueLabel().components.textLabel.caption ==
    "Model text: \"abc\"\ncursor 1 | sel 1..3");
  assert(page.formatStatus() ==
    "Accepted: 5 | Rejected: 1 | Last: textInput: accepted \"pasted\"");
  assert(demoTracker.getModel().statusText.length == 0);

  // Unrelated events pass through.
  const otherEvId = ui.getEvents().register("test.textEdit.other");
  auto other = ViewAppEventBuilder(otherEvId).build();
  const hrOther = ctrl.handleEvent(other);
  assert(hrOther == HandleResult.nothing() && !hrOther.consume);

  // Status follows DemoModel.activePage.
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.textEdit;
  demoTracker.commit(dm);
  assert(ctrl.update() == Effects.withView());
  ctrl.updateView();
  assert(demoTracker.getModel().statusText ==
    "Page 13: Text Edit | " ~ page.formatStatus());
}

// Sanitising keeps a selection on the remaining characters.
unittest {
  const p = TextEditPayload("<a>|b", 5, 1, 5);
  const s = sanitizedFileName(p);
  assert(s.text == "ab");
  assert(s.cursor == 2);
  assert(s.selStart == 0 && s.selEnd == 2);
  assert(isTimecodeText("") && isTimecodeText("12:34.5"));
  assert(!isTimecodeText("1 2"));
}
