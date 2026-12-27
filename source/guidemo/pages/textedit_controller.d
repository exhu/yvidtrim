/**
 * textedit_controller.d - Page 13 controller validating and committing the
 * text edit showcase fields.
 */
module guidemo.pages.textedit_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.model : DemoModel, DemoPage, TextEditPageModel;
import guidemo.pages.textedit_page : TextEditPage, TextEditPageEvents,
  TextEditPageModels;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.widgets.text_edit_comp : TextEditModel, TextEditPayload,
  TextSelection;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;

/// Parameters for constructing TextEditPageController.
alias TextEditPageControllerParams =
  PageControllerParams!(TextEditPage, TextEditPageModels);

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
    fDemo = params.getDemo();
    fModels = params.getModels();
    page = params.page;
    auto store = params.ui.getModelStore();
    foreach (slot; [
      fDemo.getSlotId(),
      fModels.page.getSlotId(),
      fModels.any.getSlotId(),
      fModels.timecode.getSlotId(),
      fModels.fileName.getSlotId(),
      fModels.clipboard.getSlotId(),
    ]) {
      if (!slot.isNull) {
        store.watchController(slot, this);
      }
    }
    syncPageStatus(fDemo, DemoPage.textEdit, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    syncPageStatus(fDemo, DemoPage.textEdit, page.formatStatus());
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
      return storeSelection(fModels.any, ev);
    }
    if (id == fEvents.timecodeSelection) {
      return storeSelection(fModels.timecode, ev);
    }
    if (id == fEvents.fileNameSelection) {
      return storeSelection(fModels.fileName, ev);
    }
    if (id == fEvents.clipboardSelection) {
      return storeSelection(fModels.clipboard, ev);
    }
    return super.handleEvent(ev);
  }

private:
  /// Returns the edited payload of `ev`.
  static TextEditPayload payloadFromEvent(in AppEvent ev) {
    return ev.getView().payload.get!TextEditPayload();
  }

  HandleResult handleAnyEdited(TextEditPayload p) {
    commitPayload(fModels.any, p);
    logEvent("any: accepted \"" ~ p.text ~ "\"", true);
    return HandleResult.consumed();
  }

  HandleResult handleTimecodeEdited(TextEditPayload p) {
    if (!isTimecodeText(p.text)) {
      // The edit model is left untouched, so the field reverts.
      logEvent("timecode: rejected \"" ~ p.text ~ "\"", false);
      return HandleResult.consumed();
    }
    commitPayload(fModels.timecode, p);
    logEvent("timecode: accepted \"" ~ p.text ~ "\"", true);
    return HandleResult.consumed();
  }

  HandleResult handleFileNameEdited(TextEditPayload p) {
    auto s = sanitizedFileName(p);
    const bool stripped = s.text.length != p.text.length;
    commitPayload(fModels.fileName, s);
    logEvent(
      stripped
        ? "file name: stripped to \"" ~ s.text ~ "\""
        : "file name: accepted \"" ~ p.text ~ "\"",
      true
    );
    return HandleResult.consumed();
  }

  HandleResult handleClipboardEdited(TextEditPayload p) {
    commitPayload(fModels.clipboard, p);
    logEvent("textInput: accepted \"" ~ p.text ~ "\"", true);
    return HandleResult.consumed();
  }

  /// Stores cursor and selection of a selection event in `h`'s model.
  HandleResult storeSelection(
    ref ModelHandle!TextEditModel h,
    in AppEvent ev
  ) {
    const sel = ev.getView().payload.get!TextSelection();
    h.mutate((m) {
      m.cursor = sel.cursor;
      m.selStart = sel.selStart;
      m.selEnd = sel.selEnd;
    });
    return HandleResult.consumed();
  }

  /// Commits text, cursor and selection of `p` to `h`'s model.
  static void commitPayload(
    ref ModelHandle!TextEditModel h,
    const TextEditPayload p
  ) {
    h.mutate((m) {
      m.text = p.text;
      m.cursor = p.cursor;
      m.selStart = p.selStart;
      m.selEnd = p.selEnd;
    });
  }

  /// Records `description` as the last event and counts the commit.
  void logEvent(string description, bool accepted) {
    fModels.page.mutate((m) {
      m.lastEvent = description;
      if (accepted) {
        m.accepted++;
      } else {
        m.rejected++;
      }
    });
  }

  const TextEditPageEvents fEvents;
  ModelHandle!DemoModel fDemo;
  TextEditPageModels fModels;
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
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  ui.pushController(registerTextInput(ui));
  auto root = new Widget(ui.nextWidgetId());
  auto demoHandle = store.createShared!DemoModel();
  auto models = TextEditPageModels.make(store);
  auto page = new TextEditPage(ui, root, models);
  TextEditPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(models)
    .withPage(page);
  auto ctrl = new TextEditPageController(params);
  ui.pushController(ctrl);

  const events = ui.getEvents().set!TextEditPageEvents();
  AppEvent editedEv(EventId id, string text, size_t cursor) {
    auto p = TextEditPayload(text, cursor, cursor, cursor);
    return ViewAppEventBuilder(id).payload(p).build();
  }

  // Any text: accepted and committed with its selection.
  const hr = ctrl.handleEvent(editedEv(events.anyEdited, "abc", 2));
  assert(hr.consume);
  assert(models.any.get().text == "abc");
  assert(models.any.get().cursor == 2);
  assert(models.page.get().accepted == 1);

  // Timecode: valid text accepted, invalid rejected (model unchanged).
  ctrl.handleEvent(editedEv(events.timecodeEdited, "01:02.5", 7));
  assert(models.timecode.get().text == "01:02.5");
  const tcVersion = models.timecode.get().getModelVersion();
  assert(ctrl.handleEvent(
    editedEv(events.timecodeEdited, "01:x2", 3)
  ).consume);
  assert(models.timecode.get().text == "01:02.5");
  assert(models.timecode.get().getModelVersion() == tcVersion);
  assert(models.page.get().rejected == 1);
  assert(models.page.get().accepted == 2);
  assert(models.page.get().lastEvent == "timecode: rejected \"01:x2\"");

  // File name: forbidden characters stripped, cursor shifted.
  ctrl.handleEvent(editedEv(events.fileNameEdited, "a/b:c*.mp4", 6));
  assert(models.fileName.get().text == "abc.mp4");
  assert(models.fileName.get().cursor == 3);
  assert(models.page.get().lastEvent == "file name: stripped to " ~
    "\"abc.mp4\"");
  ctrl.handleEvent(editedEv(events.fileNameEdited, "ok.txt", 2));
  assert(models.page.get().lastEvent == "file name: accepted \"ok.txt\"");
  assert(models.page.get().accepted == 4);

  // Composite TextInput: accepted and committed.
  assert(ctrl.handleEvent(
    editedEv(events.clipboardEdited, "pasted", 6)
  ).consume);
  assert(models.clipboard.get().text == "pasted");
  assert(models.clipboard.get().cursor == 6);
  assert(models.page.get().lastEvent == "textInput: accepted \"pasted\"");
  assert(models.page.get().accepted == 5);

  // Selection events store cursor and selection in the matching model.
  auto selEv = ViewAppEventBuilder(events.anySelection)
    .payload(TextSelection(1, 1, 3))
    .build();
  assert(ctrl.handleEvent(selEv).consume);
  assert(models.any.get().cursor == 1);
  assert(models.any.get().selStart == 1 && models.any.get().selEnd == 3);
  assert(models.any.get().text == "abc");

  // Labels sync; the status is synced only for the active page.
  runQueuedEvents(ui);
  assert(page.getAnyValueLabel().components.textLabel.caption ==
    "Model text: \"abc\"\ncursor 1 | sel 1..3");
  assert(page.formatStatus() ==
    "Accepted: 5 | Rejected: 1 | Last: textInput: accepted \"pasted\"");
  assert(demoHandle.get().statusText.length == 0);

  // Unrelated events pass through.
  const otherEvId = ui.getEvents().register("test.textEdit.other");
  auto other = ViewAppEventBuilder(otherEvId).build();
  const hrOther = ctrl.handleEvent(other);
  assert(hrOther == HandleResult.nothing() && !hrOther.consume);

  // Status follows DemoModel.activePage.
  demoHandle.mutate((dm) { dm.activePage = DemoPage.textEdit; });
  runQueuedEvents(ui);
  assert(demoHandle.get().statusText ==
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
