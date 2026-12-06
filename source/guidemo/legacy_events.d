module guidemo.legacy_events;

// Temporary (removed in phase 5): registers every old string event-name
// constant of guidemo so the string-taking builder overloads resolve them.

import guidemo.pages.button_page : btnCountActionEvent, btnCountResetEvent;
import guidemo.pages.button_system_page : sysBtnCountActionEvent,
  sysBtnCountResetEvent;
import guidemo.pages.dialogs_page : dialogsOpenExportEvent,
  dialogsBackdropToggleEvent, dialogsOpenFileEvent, dialogsChooseFileEvent,
  dialogsCloseEvent;
import guidemo.pages.knob_page : knobDownEvent, knobDragEvent, knobUpEvent;
import guidemo.pages.popupmenu_page : popupMenuEditAreaDownEvent,
  popupMenuFileAreaDownEvent, popupMenuClipboardToggleEvent,
  popupMenuEditActionEvent, popupMenuEditClosedEvent, popupMenuFileActionEvent,
  popupMenuFileClosedEvent;
import guidemo.pages.scrollbars_page : page6HorizScrollEvent,
  page6VertScrollEvent, page6LiveScrollEvent, page6ReleaseScrollEvent,
  page6JumpScrollEvent, page6PlaygroundScrollEvent, page6VisDecEvent,
  page6VisIncEvent, page6RangeToggleEvent, page6NarrowBarEvent,
  page6WidenBarEvent, page6ResetBarEvent;
import guidemo.pages.simple_button_page : simpleBtnPrimaryEvent,
  simpleBtnSecondaryEvent, simpleBtnDangerEvent, simpleBtnTargetEvent,
  simpleBtnToggleEvent, simpleBtnFixedEvent, simpleBtnAutoEvent;
import guidemo.pages.tabcontrol_page : pageTabSwitchEvent,
  dynamicTabSwitchEvent, verticalTabSwitchEvent, page5AddTabEvent,
  page5RemoveTabEvent, page5ResetTabsEvent, page5NarrowViewportEvent,
  page5WidenViewportEvent;
import guidemo.pages.textedit_page : textEditAnyEditedEvent,
  textEditAnySelectionEvent, textEditTimecodeEditedEvent,
  textEditTimecodeSelectionEvent, textEditFileNameEditedEvent,
  textEditFileNameSelectionEvent, textEditClipboardEditedEvent,
  textEditClipboardSelectionEvent;
import guidemo.pages.video_page : videoPresentedEvent, videoSeekEvent,
  videoDragEvent, videoPlayEvent, videoBack5Event, videoFrameBackEvent,
  videoFrameFwdEvent, videoFwd5Event;
import guidemo.pages.video_producer : videoEosEvent;
import guidemo.pages.virtlist_page : page7VertChangedEvent,
  page7HorizChangedEvent, page7ExpandRowEvent, page7InsertAboveEvent,
  page7InsertHereEvent, page7RemoveHereEvent, page7ToggleCountEvent,
  page7Jump5000Event, page7HorizResizeEvent, page7HorizInsertEvent,
  page7HorizRemoveEvent, page7HorizNarrowEvent, page7HorizWidenEvent,
  page7HorizResetEvent;
import guidemo.view : headerTabSwitchEvent;
import yguilib.events.event_id : EventRegistry;

/// Registers every guidemo event name constant (and the literal names
/// the pages use) in `registry`. Idempotent; main thread only.
void registerLegacyEventNames(EventRegistry registry) {
  assert(registry !is null);
  static immutable string[] literals = [
    "fadeBtn1Click",
    "mouseEnter",
    "mouseLeave",
    "mouseDown",
    "mouseUp",
    "mouseMove",
    "hoverBtn.enter",
    "hoverBtn.leave",
    "hoverBtn.down",
    "hoverBtn.up",
    "hoverBtn.move",
    "customAction",
  ];
  foreach (name; literals) {
    registry.register(name);
  }
  registry.register(btnCountActionEvent);
  registry.register(btnCountResetEvent);
  registry.register(sysBtnCountActionEvent);
  registry.register(sysBtnCountResetEvent);
  registry.register(dialogsOpenExportEvent);
  registry.register(dialogsBackdropToggleEvent);
  registry.register(dialogsOpenFileEvent);
  registry.register(dialogsChooseFileEvent);
  registry.register(dialogsCloseEvent);
  registry.register(knobDownEvent);
  registry.register(knobDragEvent);
  registry.register(knobUpEvent);
  registry.register(popupMenuEditAreaDownEvent);
  registry.register(popupMenuFileAreaDownEvent);
  registry.register(popupMenuClipboardToggleEvent);
  registry.register(popupMenuEditActionEvent);
  registry.register(popupMenuEditClosedEvent);
  registry.register(popupMenuFileActionEvent);
  registry.register(popupMenuFileClosedEvent);
  registry.register(page6HorizScrollEvent);
  registry.register(page6VertScrollEvent);
  registry.register(page6LiveScrollEvent);
  registry.register(page6ReleaseScrollEvent);
  registry.register(page6JumpScrollEvent);
  registry.register(page6PlaygroundScrollEvent);
  registry.register(page6VisDecEvent);
  registry.register(page6VisIncEvent);
  registry.register(page6RangeToggleEvent);
  registry.register(page6NarrowBarEvent);
  registry.register(page6WidenBarEvent);
  registry.register(page6ResetBarEvent);
  registry.register(simpleBtnPrimaryEvent);
  registry.register(simpleBtnSecondaryEvent);
  registry.register(simpleBtnDangerEvent);
  registry.register(simpleBtnTargetEvent);
  registry.register(simpleBtnToggleEvent);
  registry.register(simpleBtnFixedEvent);
  registry.register(simpleBtnAutoEvent);
  registry.register(pageTabSwitchEvent);
  registry.register(dynamicTabSwitchEvent);
  registry.register(verticalTabSwitchEvent);
  registry.register(page5AddTabEvent);
  registry.register(page5RemoveTabEvent);
  registry.register(page5ResetTabsEvent);
  registry.register(page5NarrowViewportEvent);
  registry.register(page5WidenViewportEvent);
  registry.register(textEditAnyEditedEvent);
  registry.register(textEditAnySelectionEvent);
  registry.register(textEditTimecodeEditedEvent);
  registry.register(textEditTimecodeSelectionEvent);
  registry.register(textEditFileNameEditedEvent);
  registry.register(textEditFileNameSelectionEvent);
  registry.register(textEditClipboardEditedEvent);
  registry.register(textEditClipboardSelectionEvent);
  registry.register(videoPresentedEvent);
  registry.register(videoSeekEvent);
  registry.register(videoDragEvent);
  registry.register(videoPlayEvent);
  registry.register(videoBack5Event);
  registry.register(videoFrameBackEvent);
  registry.register(videoFrameFwdEvent);
  registry.register(videoFwd5Event);
  registry.register(videoEosEvent);
  registry.register(page7VertChangedEvent);
  registry.register(page7HorizChangedEvent);
  registry.register(page7ExpandRowEvent);
  registry.register(page7InsertAboveEvent);
  registry.register(page7InsertHereEvent);
  registry.register(page7RemoveHereEvent);
  registry.register(page7ToggleCountEvent);
  registry.register(page7Jump5000Event);
  registry.register(page7HorizResizeEvent);
  registry.register(page7HorizInsertEvent);
  registry.register(page7HorizRemoveEvent);
  registry.register(page7HorizNarrowEvent);
  registry.register(page7HorizWidenEvent);
  registry.register(page7HorizResetEvent);
  registry.register(headerTabSwitchEvent);
}
