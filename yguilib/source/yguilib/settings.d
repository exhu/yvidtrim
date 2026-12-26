/**
 * settings.d - Global UI behavior settings (`UiSettingsModel`) shared across a
 * `UiSystem` (`getSettings()`).
 */
module yguilib.settings;

import yguilib.model : VersionedModel;

/// How mouse clicks open items in lists such as file dialogs.
enum MouseOpenAction {
  /// First click selects; double-click opens.
  doubleClick,
  /// Single click opens immediately.
  singleClick,
}

/// The mouse open action a `UiSettingsModel` starts with.
enum defaultMouseOpenAction = MouseOpenAction.doubleClick;

/// Global UI behavior settings of a `UiSystem` (`getSettings()`).
/// Main-thread only.
final class UiSettingsModel : VersionedModel {
  /// Returns how mouse clicks open items in file dialogs and similar lists.
  MouseOpenAction getMouseOpenAction() const nothrow @safe {
    return fMouseOpenAction;
  }

  /// Sets how mouse clicks open items; commits only when the value changes.
  void setMouseOpenAction(MouseOpenAction action) {
    if (action == fMouseOpenAction) {
      return;
    }
    edit();
    fMouseOpenAction = action;
    commit();
  }

private:
  MouseOpenAction fMouseOpenAction = defaultMouseOpenAction;
}

// UiSettingsModel defaults to doubleClick and commits only real changes.
unittest {
  auto m = new UiSettingsModel();
  assert(m.getMouseOpenAction() == MouseOpenAction.doubleClick);
  const v = m.getModelVersion();
  m.setMouseOpenAction(MouseOpenAction.doubleClick);
  assert(m.getModelVersion() == v);

  m.setMouseOpenAction(MouseOpenAction.singleClick);
  assert(m.getModelVersion() == v + 1);
  assert(m.getMouseOpenAction() == MouseOpenAction.singleClick);

  m.setMouseOpenAction(MouseOpenAction.singleClick);
  assert(m.getModelVersion() == v + 1);

  m.setMouseOpenAction(MouseOpenAction.doubleClick);
  assert(m.getModelVersion() == v + 2);
  assert(m.getMouseOpenAction() == MouseOpenAction.doubleClick);
}
