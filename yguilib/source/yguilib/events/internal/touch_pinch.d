/**
 * Two-finger pinch recognizer for touchscreens: turns direct-touch finger
 * events into `AppEvent.Kind.pinch`. Touchpad pinches come from SDL itself.
 */
module yguilib.events.internal.touch_pinch;

package(yguilib):

import std.math : sqrt;
import std.typecons : Nullable;
import yguilib.clibs.sdl3 : yguilib_sdl3_EventType, yguilib_sdl3_FingerEvent;
import yguilib.events.app_event : AppEvent;

/**
 * Tracks up to two fingers of one touch device. A pinch starts when the
 * second finger lands (reported with scale 1, so that one-finger drags can be
 * cancelled) and ends when either one is lifted. Further fingers and other
 * devices are ignored meanwhile.
 */
struct TouchPinch {
  /// Returns the pinch step caused by `ev`, or null.
  Nullable!AppEvent eventFromFinger(in yguilib_sdl3_FingerEvent ev) {
    if (ev.type == yguilib_sdl3_EventType.fingerDown) {
      return addFinger(ev);
    }
    const int i = indexOfFinger(ev);
    if (i < 0) {
      return Nullable!AppEvent.init;
    }
    if (ev.type == yguilib_sdl3_EventType.fingerUp) {
      fFingers[i].used = false;
      return Nullable!AppEvent.init;
    }
    return moveFinger(ev, i);
  }

private:
  struct Finger {
    bool used;
    ulong touchId;
    ulong fingerId;
    float x = 0.0f;
    float y = 0.0f;
  }

  /// Fingers closer than this (window units) do not change the scale.
  enum float minDistance = 8.0f;

  Finger[2] fFingers;

  int indexOfFinger(in yguilib_sdl3_FingerEvent ev) const nothrow @safe @nogc {
    foreach (i, ref const f; fFingers) {
      if (f.used && f.touchId == ev.touchId && f.fingerId == ev.fingerId) {
        return cast(int) i;
      }
    }
    return -1;
  }

  Nullable!AppEvent addFinger(in yguilib_sdl3_FingerEvent ev) {
    // A lost up event leaves a stale finger of another device behind.
    foreach (ref f; fFingers) {
      if (f.used && f.touchId != ev.touchId) {
        fFingers = typeof(fFingers).init;
        break;
      }
    }
    int slot = indexOfFinger(ev);
    if (slot < 0) {
      slot = !fFingers[0].used ? 0 : (!fFingers[1].used ? 1 : -1);
    }
    if (slot < 0) {
      return Nullable!AppEvent.init;
    }
    fFingers[slot] = Finger(true, ev.touchId, ev.fingerId, ev.x, ev.y);
    if (!isPinching()) {
      return Nullable!AppEvent.init;
    }
    return makeEvent(ev.windowId, 1.0f, 0.0f, 0.0f);
  }

  Nullable!AppEvent moveFinger(in yguilib_sdl3_FingerEvent ev, int i) {
    const float oldDistance = distance();
    const float oldX = centerX();
    const float oldY = centerY();
    fFingers[i].x = ev.x;
    fFingers[i].y = ev.y;
    if (!isPinching()) {
      return Nullable!AppEvent.init;
    }
    const float newDistance = distance();
    const float scale =
      oldDistance >= minDistance && newDistance >= minDistance
      ? newDistance / oldDistance : 1.0f;
    return makeEvent(ev.windowId, scale, centerX() - oldX, centerY() - oldY);
  }

  Nullable!AppEvent makeEvent(uint windowId, float scale, float dx, float dy) {
    AppEvent.PinchData data;
    data.windowId = windowId;
    data.scale = scale;
    data.x = centerX();
    data.y = centerY();
    data.hasPosition = true;
    data.dx = dx;
    data.dy = dy;
    return Nullable!AppEvent(AppEvent.pinchEvent(data));
  }

  bool isPinching() const nothrow @safe @nogc {
    return fFingers[0].used && fFingers[1].used;
  }

  float centerX() const nothrow @safe @nogc {
    return (fFingers[0].x + fFingers[1].x) * 0.5f;
  }

  float centerY() const nothrow @safe @nogc {
    return (fFingers[0].y + fFingers[1].y) * 0.5f;
  }

  float distance() const nothrow @safe @nogc {
    const float dx = fFingers[1].x - fFingers[0].x;
    const float dy = fFingers[1].y - fFingers[0].y;
    return sqrt(dx * dx + dy * dy);
  }
}

// Two fingers make a pinch with ratio and centroid motion; one finger, a
// third finger and lifted fingers make none.
unittest {
  alias Type = yguilib_sdl3_EventType;

  TouchPinch pinch;
  Nullable!AppEvent feed(Type type, ulong finger, float x, float y) {
    return pinch.eventFromFinger(
      yguilib_sdl3_FingerEvent(type, 3, 7, finger, x, y)
    );
  }

  assert(feed(Type.fingerDown, 1, 100, 100).isNull);
  assert(feed(Type.fingerMotion, 1, 110, 100).isNull);
  auto begin = feed(Type.fingerDown, 2, 210, 100);
  assert(!begin.isNull);
  assert(begin.get().getPinch().scale == 1.0f);
  assert(begin.get().getPinch().hasPosition);
  assert(begin.get().getPinch().x == 160.0f);
  assert(begin.get().getPinch().windowId == 3);

  auto step = feed(Type.fingerMotion, 2, 310, 100).get();
  assert(step.getPinch().scale == 2.0f);
  assert(step.getPinch().x == 210.0f);
  assert(step.getPinch().dx == 50.0f && step.getPinch().dy == 0.0f);

  assert(feed(Type.fingerDown, 3, 0, 0).isNull);
  assert(feed(Type.fingerMotion, 3, 50, 0).isNull);
  assert(feed(Type.fingerUp, 1, 110, 100).isNull);
  assert(feed(Type.fingerMotion, 2, 320, 100).isNull);
}
