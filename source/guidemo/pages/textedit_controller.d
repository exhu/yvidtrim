/**
 * textedit_controller.d - Page 13 controller validating and committing the
 * text edit showcase fields.
 */
module guidemo.pages.textedit_controller;

import guidemo.common : PageControllerParams, syncPageShellView,
  syncPageStatus;
import guidemo.model : DemoModel, DemoPage, TextEditPageModel;
import guidemo.pages.textedit_page : TextEditPage, TextEditPageTrackers,
  textEditAnyEditedEvent, textEditAnySelectionEvent,
  textEditClipboardEditedEvent, textEditClipboardSelectionEvent,
  textEditFileNameEditedEvent, textEditFileNameSelectionEvent,
  textEditTimecodeEditedEvent, textEditTimecodeSelectionEvent;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.widget.text_edit_comp : TextEditModel, TextEditPayload;
import yguilib.events : AppEvent;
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
    this.demoTracker = ModelTracker!DemoModel.from(params.demoTracker);
    this.trackers = TextEditPageTrackers.from(params.trackers);
    this.page = params.page;
    syncPageShellView(
      this.demoTracker.model,
      DemoPage.textEdit,
      page.rootWidget()
    );
    syncPageStatus(this.demoTracker, DemoPage.textEdit, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override bool update() {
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
    }
    return demoChanged || pageChanged || statusChanged;
  }

  override bool updateView() {
    page.update();
    syncPageShellView(
      demoTracker.model,
      DemoPage.textEdit,
      page.rootWidget()
    );
    return true;
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.kind != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    switch (ev.view.eventName) {
    case textEditAnyEditedEvent:
      return handleAnyEdited(payloadFromEvent(ev));
    case textEditTimecodeEditedEvent:
      return handleTimecodeEdited(payloadFromEvent(ev));
    case textEditFileNameEditedEvent:
      return handleFileNameEdited(payloadFromEvent(ev));
    case textEditClipboardEditedEvent:
      return handleClipboardEdited(payloadFromEvent(ev));
    case textEditAnySelectionEvent:
      return storeSelection(trackers.any, ev);
    case textEditTimecodeSelectionEvent:
      return storeSelection(trackers.timecode, ev);
    case textEditFileNameSelectionEvent:
      return storeSelection(trackers.fileName, ev);
    case textEditClipboardSelectionEvent:
      return storeSelection(trackers.clipboard, ev);
    default:
      return super.handleEvent(ev);
    }
  }

private:
  /// Returns the edited payload of `ev` (asserted non-null).
  static TextEditPayload payloadFromEvent(in AppEvent ev) {
    auto p = cast(TextEditPayload) ev.view.data;
    assert(p !is null, "edited event without TextEditPayload");
    return p;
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
    auto m = t.edit();
    m.cursor = cast(size_t) ev.view.value[0];
    m.selStart = cast(size_t) ev.view.value[1];
    m.selEnd = cast(size_t) ev.view.value[2];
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
    return HandleResult(HandleResult.Result.update, true);
  }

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

  auto res = new TextEditPayload();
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
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget : Widget;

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

  AppEvent editedEv(string name, string text, size_t cursor) {
    auto p = new TextEditPayload();
    p.text = text;
    p.cursor = cursor;
    p.selStart = cursor;
    p.selEnd = cursor;
    return ViewAppEventBuilder(name).data(p).build();
  }

  // Any text: accepted and committed with its selection.
  const hr = ctrl.handleEvent(editedEv(textEditAnyEditedEvent, "abc", 2));
  assert(hr.result == HandleResult.Result.update && hr.consume);
  assert(trackers.any.model.text == "abc");
  assert(trackers.any.model.cursor == 2);
  assert(trackers.page.model.accepted == 1);

  // Timecode: valid text accepted, invalid rejected (model unchanged).
  ctrl.handleEvent(editedEv(textEditTimecodeEditedEvent, "01:02.5", 7));
  assert(trackers.timecode.model.text == "01:02.5");
  const tcVersion = trackers.timecode.model.modelVersion;
  assert(ctrl.handleEvent(
    editedEv(textEditTimecodeEditedEvent, "01:x2", 3)
  ).consume);
  assert(trackers.timecode.model.text == "01:02.5");
  assert(trackers.timecode.model.modelVersion == tcVersion);
  assert(trackers.page.model.rejected == 1);
  assert(trackers.page.model.accepted == 2);
  assert(trackers.page.model.lastEvent == "timecode: rejected \"01:x2\"");

  // File name: forbidden characters stripped, cursor shifted.
  ctrl.handleEvent(editedEv(textEditFileNameEditedEvent, "a/b:c*.mp4", 6));
  assert(trackers.fileName.model.text == "abc.mp4");
  assert(trackers.fileName.model.cursor == 3);
  assert(trackers.page.model.lastEvent == "file name: stripped to " ~
    "\"abc.mp4\"");
  ctrl.handleEvent(editedEv(textEditFileNameEditedEvent, "ok.txt", 2));
  assert(trackers.page.model.lastEvent == "file name: accepted \"ok.txt\"");
  assert(trackers.page.model.accepted == 4);

  // Composite TextInput: accepted and committed.
  assert(ctrl.handleEvent(
    editedEv(textEditClipboardEditedEvent, "pasted", 6)
  ).consume);
  assert(trackers.clipboard.model.text == "pasted");
  assert(trackers.clipboard.model.cursor == 6);
  assert(trackers.page.model.lastEvent == "textInput: accepted \"pasted\"");
  assert(trackers.page.model.accepted == 5);

  // Selection events store cursor and selection in the matching model.
  const ulong[AppEvent.ViewData.valueSize] sel = [1, 1, 3, 0];
  auto selEv = ViewAppEventBuilder(textEditAnySelectionEvent)
    .valueArray(sel)
    .build();
  assert(ctrl.handleEvent(selEv).consume);
  assert(trackers.any.model.cursor == 1);
  assert(trackers.any.model.selStart == 1 && trackers.any.model.selEnd == 3);
  assert(trackers.any.model.text == "abc");

  // Labels sync; the status is synced only for the active page.
  assert(ctrl.update());
  ctrl.updateView();
  assert(page.anyValueLabel().components.textLabel.caption ==
    "Model text: \"abc\"\ncursor 1 | sel 1..3");
  assert(page.formatStatus() ==
    "Accepted: 5 | Rejected: 1 | Last: textInput: accepted \"pasted\"");
  assert(demoTracker.model.statusText.length == 0);

  // Unrelated events pass through.
  auto other = ViewAppEventBuilder("somethingElse").build();
  const hrOther = ctrl.handleEvent(other);
  assert(hrOther.result == HandleResult.Result.nothing && !hrOther.consume);

  // Page visibility and status follow DemoModel.activePage.
  assert(!page.visible());
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.textEdit;
  demoTracker.commit(dm);
  assert(ctrl.update());
  ctrl.updateView();
  assert(page.visible());
  assert(demoTracker.model.statusText ==
    "Page 13: Text Edit | " ~ page.formatStatus());
}

// Sanitising keeps a selection on the remaining characters.
unittest {
  auto p = new TextEditPayload();
  p.text = "<a>|b";
  p.cursor = 5;
  p.selStart = 1;
  p.selEnd = 5;
  const s = sanitizedFileName(p);
  assert(s.text == "ab");
  assert(s.cursor == 2);
  assert(s.selStart == 0 && s.selEnd == 2);
  assert(isTimecodeText("") && isTimecodeText("12:34.5"));
  assert(!isTimecodeText("1 2"));
}
