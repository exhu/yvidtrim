/**
 * Input context stack and `InputMode` classification for scoped key binding
 * resolution. Main-thread only.
 */
module yguilib.commands.context;

import yguilib.internal.allochelpers : SmallBuffer;
import yguilib.model : VersionedModel;

/// Always-active context evaluated last; never blocked by lower barriers.
enum string globalInputContext = "global";
/// Default base context present at the bottom of every `InputContextStack`.
enum string mainInputContext = "main";
/// Context pushed while a modal dialog is open.
enum string dialogInputContext = "dialog";
/// Context pushed while a viewport has captured input.
enum string capturedInputContext = "captured";

/// Coarse classification of the UI's current input mode.
enum InputMode {
  normal,
  widgetFocus,
  modalDialog,
  capturedViewport,
}

/// One entry on an `InputContextStack`.
struct InputContext {
  /// Non-empty context name (never `globalInputContext`).
  string name;
  /// When true, contexts below this entry are inactive for key resolution.
  bool blocksLower;
}

/**
 * Stack of active input contexts, ordered bottom to top. Always starts with
 * `[InputContext(mainInputContext, false)]` at index 0, which cannot be
 * popped. Main-thread only.
 */
final class InputContextStack {
  /// Constructs a stack containing only the base `mainInputContext`.
  this() {
    fEntries = [InputContext(mainInputContext, false)];
  }

  /// Pushes `name` onto the top of the stack. Asserts `name` is non-empty
  /// and not `globalInputContext`.
  void push(string name, bool blocksLower) {
    assert(name.length > 0, "input context name must not be empty");
    assert(
      name != globalInputContext,
      "globalInputContext is always active and must not be pushed"
    );
    fEntries ~= InputContext(name, blocksLower);
  }

  /// Removes the topmost entry matching `name` and returns true, or false if
  /// not found. Refuses to pop the base `mainInputContext` at index 0
  /// (returns false).
  bool pop(string name) {
    size_t i = fEntries.length;
    while (i > 0) {
      i--;
      if (fEntries[i].name == name) {
        if (i == 0) {
          return false;
        }
        fEntries = fEntries[0 .. i] ~ fEntries[i + 1 .. $];
        return true;
      }
    }
    return false;
  }

  /// True if `name` is `globalInputContext` or present anywhere on the stack.
  bool has(string name) const {
    if (name == globalInputContext) {
      return true;
    }
    foreach (const e; fEntries) {
      if (e.name == name) {
        return true;
      }
    }
    return false;
  }

  /// True if any entry on the stack has `blocksLower == true`.
  bool hasBlocking() const {
    foreach (const e; fEntries) {
      if (e.blocksLower) {
        return true;
      }
    }
    return false;
  }

  /// Returns the stack entries from bottom (index 0) to top.
  const(InputContext)[] getEntries() const {
    return fEntries;
  }

  /// True if `name` is `globalInputContext` or appears in the active
  /// (unblocked) top portion of the stack.
  bool isNameActive(string name) const {
    if (name == globalInputContext) {
      return true;
    }
    foreach_reverse (const e; fEntries) {
      if (e.name == name) {
        return true;
      }
      if (e.blocksLower) {
        break;
      }
    }
    return false;
  }

package(yguilib):
  /// Clears `outNames` and fills it with active context names in priority
  /// order (top to bottom, deduplicated, stopping after the first entry with
  /// `blocksLower == true`), followed by `globalInputContext`.
  void collectActiveNames(ref SmallBuffer!(string, 16) outNames) const {
    outNames.clear();
    foreach_reverse (const e; fEntries) {
      outNames.addUnique(e.name);
      if (e.blocksLower) {
        break;
      }
    }
    outNames.addUnique(globalInputContext);
  }

private:
  invariant {
    assert(fEntries.length >= 1);
    assert(fEntries[0].name == mainInputContext);
  }

  InputContext[] fEntries;
}

/**
 * System-owned `VersionedModel` tracking the current input mode, active
 * `InputContext` stack, blocking barrier, viewport capture, and focus state.
 * Main-thread only.
 */
final class InputStateModel : VersionedModel {
  /// Returns the coarse classification of the current UI input mode.
  InputMode getInputMode() const nothrow @safe @nogc {
    return fInputMode;
  }

  /// Returns the active input context stack entries from bottom to top.
  const(InputContext)[] getInputContexts() const nothrow @safe @nogc {
    return fContexts;
  }

  /// Returns true if any entry on the stack has `blocksLower == true`.
  bool hasBlockingInputContext() const nothrow @safe @nogc {
    return fHasBlocking;
  }

  /// Returns true while a viewport has captured input.
  bool isViewportCaptured() const nothrow @safe @nogc {
    return fCaptured;
  }

  /// Returns true while a widget holds keyboard focus.
  bool hasFocusedWidget() const nothrow @safe @nogc {
    return fHasFocus;
  }

package(yguilib):
  /// Sets initial state during `UiSystemImpl` construction without marking
  /// the store slot dirty.
  void setInitial(
    InputMode mode,
    const(InputContext)[] contexts,
    bool hasBlocking,
    bool captured,
    bool hasFocus
  ) {
    fInputMode = mode;
    fContexts = contexts.dup;
    fHasBlocking = hasBlocking;
    fCaptured = captured;
    fHasFocus = hasFocus;
  }

  /// Updates stored input state and commits only when a field changes.
  void sync(
    InputMode mode,
    const(InputContext)[] contexts,
    bool hasBlocking,
    bool captured,
    bool hasFocus
  ) {
    if (
      fInputMode == mode &&
      fHasBlocking == hasBlocking &&
      fCaptured == captured &&
      fHasFocus == hasFocus &&
      fContexts == contexts
    ) {
      return;
    }
    edit();
    fInputMode = mode;
    fContexts = contexts.dup;
    fHasBlocking = hasBlocking;
    fCaptured = captured;
    fHasFocus = hasFocus;
    commit();
  }

private:
  InputMode fInputMode = InputMode.normal;
  InputContext[] fContexts;
  bool fHasBlocking = false;
  bool fCaptured = false;
  bool fHasFocus = false;
}

// Base main context, push/pop, and refusal to pop base main.
unittest {
  auto stack = new InputContextStack();
  assert(stack.getEntries().length == 1);
  assert(stack.getEntries()[0] == InputContext(mainInputContext, false));
  assert(stack.has(mainInputContext));
  assert(stack.has(globalInputContext));
  assert(!stack.has(dialogInputContext));
  assert(!stack.hasBlocking());
  assert(stack.isNameActive(mainInputContext));
  assert(stack.isNameActive(globalInputContext));
  assert(!stack.isNameActive(dialogInputContext));

  // Refuses to pop the base main context at index 0.
  assert(!stack.pop(mainInputContext));
  assert(stack.getEntries().length == 1);
  assert(!stack.pop("nonexistent"));

  // Push and pop a context.
  stack.push(capturedInputContext, false);
  assert(stack.getEntries().length == 2);
  assert(stack.has(capturedInputContext));
  assert(!stack.hasBlocking());
  assert(stack.pop(capturedInputContext));
  assert(!stack.has(capturedInputContext));
  assert(stack.getEntries().length == 1);
}

// collectActiveNames priority order, blocksLower barrier, global always last.
unittest {
  auto stack = new InputContextStack();
  SmallBuffer!(string, 16) active;

  stack.collectActiveNames(active);
  assert(active[] == [mainInputContext, globalInputContext]);

  // Non-blocking context stacks above main.
  stack.push("timeline", false);
  stack.collectActiveNames(active);
  assert(active[] == ["timeline", mainInputContext, globalInputContext]);
  assert(stack.isNameActive("timeline"));
  assert(stack.isNameActive(mainInputContext));
  assert(stack.isNameActive(globalInputContext));

  // Blocking context stops lower contexts, but global is still appended.
  stack.push(dialogInputContext, true);
  assert(stack.hasBlocking());
  stack.collectActiveNames(active);
  assert(active[] == [dialogInputContext, globalInputContext]);
  assert(stack.isNameActive(dialogInputContext));
  assert(stack.isNameActive(globalInputContext));
  assert(!stack.isNameActive("timeline"));
  assert(!stack.isNameActive(mainInputContext));

  // Non-blocking context above a blocking context: both are active, lower not.
  stack.push("dialogSearch", false);
  stack.collectActiveNames(active);
  assert(active[] == ["dialogSearch", dialogInputContext, globalInputContext]);
  assert(stack.isNameActive("dialogSearch"));
  assert(stack.isNameActive(dialogInputContext));
  assert(!stack.isNameActive("timeline"));
  assert(!stack.isNameActive(mainInputContext));
}

// Out-of-order pop and duplicate names.
unittest {
  auto stack = new InputContextStack();
  stack.push("a", false);
  stack.push("b", true);
  stack.push("c", false);

  // Pop middle entry out of order.
  assert(stack.pop("b"));
  assert(!stack.has("b"));
  assert(!stack.hasBlocking());
  assert(stack.getEntries().length == 3);
  assert(stack.getEntries()[0].name == mainInputContext);
  assert(stack.getEntries()[1].name == "a");
  assert(stack.getEntries()[2].name == "c");

  // Duplicate name: pops topmost first, deduplicates in collectActiveNames.
  stack.push("a", false);
  SmallBuffer!(string, 16) active;
  stack.collectActiveNames(active);
  assert(active[] == ["a", "c", mainInputContext, globalInputContext]);

  assert(stack.pop("a"));
  assert(stack.has("a"));
  assert(stack.pop("a"));
  assert(!stack.has("a"));

  // Duplicate main above index 0 can be popped, base index 0 cannot.
  stack.push(mainInputContext, false);
  assert(stack.pop(mainInputContext));
  assert(!stack.pop(mainInputContext));
  assert(stack.getEntries()[0].name == mainInputContext);
}

// InputStateModel no-op skip on unchanged sync and version bump on changes.
unittest {
  auto model = new InputStateModel();
  const auto v0 = model.getModelVersion();
  const InputContext[] base = [InputContext(mainInputContext, false)];

  model.sync(InputMode.normal, base, false, false, false);
  const auto v1 = model.getModelVersion();
  assert(v1 > v0);
  assert(model.getInputMode() == InputMode.normal);
  assert(model.getInputContexts() == base);
  assert(!model.hasBlockingInputContext());
  assert(!model.isViewportCaptured());
  assert(!model.hasFocusedWidget());

  // Identical sync skips edit()/commit().
  const InputContext[] baseCopy = [InputContext(mainInputContext, false)];
  model.sync(InputMode.normal, baseCopy, false, false, false);
  assert(model.getModelVersion() == v1);

  // Focus change bumps version.
  model.sync(InputMode.widgetFocus, base, false, false, true);
  const auto v2 = model.getModelVersion();
  assert(v2 > v1);
  assert(model.getInputMode() == InputMode.widgetFocus);
  assert(model.hasFocusedWidget());

  // Context stack / blocking change bumps version.
  const InputContext[] withDialog = [
    InputContext(mainInputContext, false),
    InputContext(dialogInputContext, true),
  ];
  model.sync(InputMode.modalDialog, withDialog, true, false, false);
  const auto v3 = model.getModelVersion();
  assert(v3 > v2);
  assert(model.hasBlockingInputContext());
  assert(model.getInputContexts() == withDialog);

  // Capture change bumps version.
  model.sync(InputMode.capturedViewport, withDialog, true, true, false);
  assert(model.getModelVersion() > v3);
  assert(model.isViewportCaptured());
}
