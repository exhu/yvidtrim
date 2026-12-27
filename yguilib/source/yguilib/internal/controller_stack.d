module yguilib.internal.controller_stack;

package(yguilib):

import yguilib.internal.allochelpers : ReusableArray, SmallBuffer;
import yguilib.controller : Controller;

/// Storage of the ordered controller list (`UiSystem.pushController`):
/// oldest at index 0, newest (active) last.
struct ControllerStackStorage {
  void push(Controller c) {
    assert(c !is null, "Controller must not be null");
    assert(!inTransition, "Re-entrant ControllerStackStorage mutation");
    assert(!contains(c), "Controller already on stack");
    inTransition = true;
    scope (exit) inTransition = false;
    stack.push(c);
    c.onPush();
  }

  void pop() {
    assert(!inTransition, "Re-entrant ControllerStackStorage mutation");
    if (stack.empty) {
      return;
    }
    Controller c = stack.getBack();
    remove(c);
  }

  /// Removes `c` from the stack by identity regardless of position,
  /// preserving the relative order of remaining controllers, and calls
  /// `c.onPop()`. Returns false if `c` is not present.
  bool remove(Controller c) {
    assert(c !is null, "Controller must not be null");
    assert(!inTransition, "Re-entrant ControllerStackStorage mutation");
    if (!stack.removeFirst(c)) {
      return false;
    }
    inTransition = true;
    scope (exit) inTransition = false;
    c.onPop();
    return true;
  }

  /// Returns the top controller, or null if the stack is empty.
  Controller activeOrNull() {
    if (!stack.empty) {
      return stack.getBack();
    }
    return null;
  }

  bool empty() const {
    return stack.empty;
  }

  size_t length() const {
    return stack.length;
  }

  /// Copies active controllers (bottom to top) into `dst`.
  void snapshot(ref SmallBuffer!(Controller, 16) dst) {
    dst.clear();
    foreach (c; stack[]) {
      dst.push(c);
    }
  }

  inout(Controller) opIndex(size_t i) inout {
    assert(i < stack.length);
    return stack[i];
  }

  int opApply(scope int delegate(Controller) dg) {
    SmallBuffer!(Controller, 16) snap;
    snapshot(snap);
    foreach (c; snap[]) {
      if (int res = dg(c)) {
        return res;
      }
    }
    return 0;
  }

  bool contains(in Controller c) const {
    foreach (entry; stack[]) {
      if (entry is c) {
        return true;
      }
    }
    return false;
  }

private:
  ReusableArray!Controller stack;
  bool inTransition = false;
}

// Verifies ControllerStackStorage push, pop, order, snapshot, and guards.
unittest {
  import core.exception : AssertError;
  import std.exception : assertThrown;
  import yguilib.events.app_event : AppEvent;
  import yguilib.controller : Effects, HandleResult;
  import yguilib.timers : FrameTime, TimerId;
  import yguilib.widgets.widget : Widget;

  class TrackController : Controller {
    string[]* log;
    string name;
    void delegate() onPushHook;
    void delegate() onPopHook;

    this(string name, string[]* log) {
      assert(log !is null);
      this.name = name;
      this.log = log;
    }

    override HandleResult handleEvent(AppEvent ev) {
      return HandleResult.nothing();
    }

    override void updateView() {
    }

    override Effects update() {
      return Effects();
    }

    override void onModelsChanged() {
    }

    override Effects onTimer(TimerId id, float dt) {
      return Effects();
    }

    override Effects onFrame(in FrameTime time) {
      return Effects();
    }

    override void onPush() {
      *log ~= name ~ ":onPush";
      if (onPushHook !is null) {
        onPushHook();
      }
    }

    override void onPop() {
      *log ~= name ~ ":onPop";
      if (onPopHook !is null) {
        onPopHook();
      }
    }

    override void onWidgetReleased(Widget w) {
    }
  }

  string[] log;
  ControllerStackStorage stack;
  assert(stack.empty());
  assert(stack.length == 0);

  // Empty pop is a safe no-op.
  stack.pop();
  assert(stack.empty());

  auto c1 = new TrackController("c1", &log);
  auto c2 = new TrackController("c2", &log);
  auto c3 = new TrackController("c3", &log);

  // Push + pop.
  stack.push(c1);
  assert(stack.activeOrNull() is c1);
  assert(stack.length == 1);
  stack.pop();
  assert(stack.empty());
  assert(log == ["c1:onPush", "c1:onPop"]);

  // c1 -> c2 -> c3.
  log = null;
  stack.push(c1);
  stack.push(c2);
  stack.push(c3);
  assert(stack.length == 3);
  assert(stack[0] is c1);
  assert(stack[1] is c2);
  assert(stack[2] is c3);

  // opApply order (bottom to top) and early break.
  Controller[] visited;
  foreach (c; stack) {
    visited ~= c;
  }
  assert(visited.length == 3);
  assert(visited[0] is c1 && visited[1] is c2 && visited[2] is c3);

  visited = null;
  foreach (c; stack) {
    visited ~= c;
    if (c is c2) {
      break;
    }
  }
  assert(visited.length == 2);
  assert(visited[0] is c1 && visited[1] is c2);

  // Duplicate push guard.
  assertThrown!AssertError(stack.push(c1));

  stack.pop();
  assert(stack.activeOrNull() is c2);
  stack.pop();
  assert(stack.activeOrNull() is c1);
  stack.pop();
  assert(stack.empty());
  assert(stack.activeOrNull() is null);

  assert(log == [
    "c1:onPush",
    "c2:onPush",
    "c3:onPush",
    "c3:onPop",
    "c2:onPop",
    "c1:onPop"
  ]);

  // Re-entrancy guard during onPush / onPop.
  auto reent = new TrackController("reent", &log);
  reent.onPushHook = () {
    stack.push(c1);
  };
  assertThrown!AssertError(stack.push(reent));
  assert(stack.activeOrNull() is reent);
  reent.onPushHook = null;

  reent.onPopHook = () {
    stack.pop();
  };
  assertThrown!AssertError(stack.pop());
  assert(stack.empty());
}

// Verifies ControllerStackStorage.remove(c) for bottom, middle, top, absent,
// order preservation, and re-entrancy guard during onPop().
unittest {
  import core.exception : AssertError;
  import std.exception : assertThrown;
  import yguilib.controller : Effects, HandleResult;
  import yguilib.events.app_event : AppEvent;
  import yguilib.timers : FrameTime, TimerId;
  import yguilib.widgets.widget : Widget;

  class RemoveTrackCtrl : Controller {
    string[]* log;
    string name;
    void delegate() onPopHook;

    this(string name, string[]* log) {
      assert(log !is null);
      this.name = name;
      this.log = log;
    }

    override HandleResult handleEvent(AppEvent ev) {
      return HandleResult.nothing();
    }
    override void updateView() {}
    override Effects update() { return Effects(); }
    override void onModelsChanged() {}
    override Effects onTimer(TimerId id, float dt) { return Effects(); }
    override Effects onFrame(in FrameTime time) { return Effects(); }
    override void onPush() {}
    override void onPop() {
      *log ~= name ~ ":onPop";
      if (onPopHook !is null) {
        onPopHook();
      }
    }
    override void onWidgetReleased(Widget w) {}
  }

  string[] log;
  ControllerStackStorage stack;
  auto c1 = new RemoveTrackCtrl("c1", &log);
  auto c2 = new RemoveTrackCtrl("c2", &log);
  auto c3 = new RemoveTrackCtrl("c3", &log);
  auto c4 = new RemoveTrackCtrl("c4", &log);

  // Absent controller returns false and calls nothing.
  assert(!stack.remove(c1));
  assert(log.length == 0);

  stack.push(c1);
  stack.push(c2);
  stack.push(c3);
  stack.push(c4);

  // Remove absent while non-empty.
  auto absent = new RemoveTrackCtrl("absent", &log);
  assert(!stack.remove(absent));
  assert(stack.length == 4);

  // Remove middle (c2) preserves order [c1, c3, c4].
  assert(stack.remove(c2));
  assert(stack.length == 3);
  assert(stack[0] is c1 && stack[1] is c3 && stack[2] is c4);
  assert(!stack.contains(c2));

  // Remove bottom (c1) preserves order [c3, c4].
  assert(stack.remove(c1));
  assert(stack.length == 2);
  assert(stack[0] is c3 && stack[1] is c4);

  // Remove top (c4) leaves [c3].
  assert(stack.remove(c4));
  assert(stack.length == 1);
  assert(stack.activeOrNull() is c3);

  assert(log == ["c2:onPop", "c1:onPop", "c4:onPop"]);

  // Re-entrancy guard during onPop().
  c3.onPopHook = () {
    stack.remove(c1);
  };
  assertThrown!AssertError(stack.remove(c3));
  assert(stack.empty());
}
