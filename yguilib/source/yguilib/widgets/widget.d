module yguilib.widgets.widget;
import yguilib.widgets.drawing_comp;
import yguilib.render.render_types;
import yguilib.widgets.layout_comp;
import yguilib.widgets.input_comp;
import yguilib.widgets.data_comp;
import yguilib.internal.serhelpers : SerIgnore, shortTypeName, toJsonValue;
import yguilib.events.event_id : EventId, EventIdMap;
import yguilib.model : VersionedModel;
import yguilib.model_registry : ModelId;
import std.array : Appender;
import std.json : JSONValue;

/// Base class of components attached to widgets via `WidgetComponents`.
abstract class WidgetComponent {
}

/// Widgets can have this component to mark a root view to rename events
/// (e.g. "buttonClick" into "togglePlay"), or to select which events are
/// propagated up via the same event name.
/// This component is needed to implement widget tree reuse, e.g. to have
/// commonly used dialogs, or complex widgets (e.g. text input field with a
/// label, or button that highlights on mouse hover).
/// A widget subtree is the view, and attached code that translates events and
/// updates data in the view is a view controller.
/// The view event name and view widget reference help the corresponding
/// controller handle the proper event.
/// The default controllers are the whole screen.
///
/// Event handling flow:
/// 1. Capture-pass widget systems (focus keys, focused text edit, open
///    popup menu) see raw input first; then the controller list.
/// 2. If no controller consumes the raw input event, the bubble pass
///    passes it to InputSystem.
/// 3. InputSystem generates a view event (e.g. defined name for a mouseDown)
///    and bubbles it up the hierarchy through parent views.
/// 4. At each View boundary, renameIds is checked:
///    - If mapped to a non-null id: renames the event and updates
///      event.view.viewWidget to that view widget.
///    - If mapped to the null id: suppresses (consumes) the event.
///    - If unmapped: passes through unchanged up the tree.
///    Then `ViewArguments.events` of the same widget is applied the same way.
/// 5. When the root widget for the window is reached (i.e. parent is null),
///    UiSystem.sendAppEvent is called.
///
/// Thus the widget tree can be constructed separately from controller code.
/// Controllers are then created with pointers to view widgets and data.
class ViewComponent : WidgetComponent {
  /// Renames an event (by id) and changes event.view.viewWidget to the
  /// attached widget. A null target suppresses the event: it does not go up
  /// the tree. Used by composite widget designer for events that mirror inner
  /// controls.
  @SerIgnore EventIdMap renameIds;

  /// Replaces the rename mappings with a copy of `map`.
  void setRenames(ref const EventIdMap map) {
    renameIds.clear();
    renameIds.append(map);
  }

  // The following is for when graphical WYSIWYG editor (first building
  // widget tree via json) phase of yguilib will be in development:
  /// Add this widget to registered named WidgetViewController. Useful for
  /// composite widgets.
  /// E.g. an app needs to implement one hover button or a colour picker
  /// controller to monitor and animate Widgets, that controller gets registered
  /// by name and widgets are autowired to it.
  // visual editor features:
  // TODO implement
  //string controllerName;
  // TODO optional (can be null) translator for events in renameIds
  // and to update values from model
  string widgetViewName;

  /// Events that this view (composite widget) generates when event renaming is
  /// not enough (i.e. the widget's controller needs to process the event and
  /// then send a new one declared there (checkbox, button case).
  /// `ViewArguments.events` maps them to user events.
  EventId[] declaredEvents;
  /// Parameter name to accepted model type (see `UiSystem.getModels()`), e.g.
  /// a checkbox may declare a 'model' parameter of type `CheckboxModel`.
  /// `ViewArguments.models` holds the instances under the same names.
  // TODO the view's controller checks these models on update.
  ModelId[string] declaredModels;
}

/// User data to pass to the composite widget (added together with
/// ViewComponent). Or in future may be the component of a widget that lazily
/// loads a widget tree of a composite widget (the root widget of which has
/// ViewComponent).
class ViewArguments : WidgetComponent {
  /// Maps composite widget's declared events to those handled by user code.
  /// Applied after `ViewComponent.renameIds`; a null target suppresses the
  /// event, an unmapped event keeps its declared id.
  @SerIgnore EventIdMap events;
  /// Model instances by the parameter names of `ViewComponent.declaredModels`
  /// (all required).
  VersionedModel[string] models;
}

struct WidgetComponents {
  // layout
  FlexContainer flexContainer;
  Size size;
  Anchor anchor;
  AttachId attachId;
  AttachedTo attachedTo;

  // drawing
  Background background;
  TextLabel textLabel;
  Border border;
  CustomDraw customDraw;
  import yguilib.widgets.icon_comp : IconComponent;
  IconComponent icon;
  import yguilib.widgets.state_look_comp : StateLook;
  StateLook stateLook;

  import yguilib.widgets.scroll_comp : ScrollableArea;
  // action/logic
  ScrollableArea scrollableArea;
  ViewComponent view;
  ViewArguments viewArgs;
  Focus focus;
  DefaultButton defaultButton;
  KeyboardEvent keyboardEvent;
  KeyEvents keyEvents;
  AccessKey accessKey;
  MouseEvent mouseEvent;
  HoverState hoverState;
  PressState pressState;
  PressAction pressAction;
  ViewportCapture viewportCapture;

  import yguilib.widgets.virtlist_comp : VirtListComponent;

  // data driven
  WidgetArrayComponent widgetArray;
  VirtListComponent virtList;

  import yguilib.widgets.video_comp : VideoSurface;
  // media
  VideoSurface videoSurface;

  import yguilib.widgets.dialog_layer_comp : DialogLayerComponent;
  import yguilib.widgets.popup_menu_comp : PopupMenuLayerComponent;
  import yguilib.widgets.switcher_comp : SwitcherComponent;
  import yguilib.widgets.text_edit_comp : TextEditComponent;
  import yguilib.widgets.text_view_comp : TextViewComponent;
  import yguilib.widgets.tooltip_comp : Tooltip, TooltipLayerComponent;
  // interactive built-in components
  DialogLayerComponent dialogLayer;
  PopupMenuLayerComponent popupMenuLayer;
  SwitcherComponent switcher;
  TooltipLayerComponent tooltipLayer;
  Tooltip tooltip;
  TextEditComponent textEdit;
  TextViewComponent textView;

  DebugDrawComponent debugDraw;

  /// True if `C` is one of the built-in component fields on `WidgetComponents`.
  template isBuiltinComponent(C) {
    import std.traits : FieldNameTuple, hasUDA;
    private static bool check() {
      enum fieldNames = FieldNameTuple!WidgetComponents;
      static foreach (i; 0 .. fieldNames.length) {
        static if (!hasUDA!(
              __traits(getMember, WidgetComponents, fieldNames[i]),
              SerIgnore)) {
          if (is(C == typeof(WidgetComponents.init.tupleof[i]))) {
            return true;
          }
        }
      }
      return false;
    }
    enum bool isBuiltinComponent = check();
  }

  /// Attaches or replaces a user-defined component of type `C`.
  /// Pass `null` to remove the component of type `C`.
  void set(C : WidgetComponent)(C comp) {
    static assert(
      !isBuiltinComponent!C,
      "Use the built-in field on WidgetComponents instead of set!C"
    );
    if (comp is null) {
      custom.remove(typeid(C));
    } else {
      custom[typeid(C)] = CustomComponentEntry(
        comp,
        (const WidgetComponent c) {
          return toJsonValue(cast(const C) c);
        }
      );
    }
  }

  /// Retrieves a user-defined component of type `C`, or `null` if absent.
  inout(C) get(C : WidgetComponent)() inout {
    static assert(
      !isBuiltinComponent!C,
      "Use the built-in field on WidgetComponents instead of get!C"
    );
    if (auto p = typeid(C) in custom) {
      return cast(inout(C)) p.component;
    }
    return null;
  }

  /// Returns true if a user-defined component of type `C` is attached.
  bool has(C : WidgetComponent)() const {
    static assert(
      !isBuiltinComponent!C,
      "Use the built-in field on WidgetComponents instead of has!C"
    );
    return (typeid(C) in custom) !is null;
  }

  /**
   * Returns the component of type `C`, or `null` if absent: the built-in
   * field of type `C` when `isBuiltinComponent!C`, otherwise the
   * user-defined component (`get!C`). Use it in generic code that accepts
   * both kinds.
   */
  inout(C) find(C : WidgetComponent)() inout {
    static if (isBuiltinComponent!C) {
      return this.tupleof[builtinFieldIndex!C];
    } else {
      return get!C();
    }
  }

  /// Appends user-defined custom components to serialized fields.
  void onSerializeFields(ref JSONValue[string] fields) const {
    JSONValue[string] customMap;
    foreach (ti, entry; custom) {
      if (entry.component !is null) {
        if (entry.serializer !is null) {
          customMap[ti.toString()] = entry.serializer(entry.component);
        } else {
          customMap[ti.toString()] = toJsonValue(entry.component);
        }
      }
    }
    fields["custom"] = JSONValue(customMap);
  }

  /// Returns names of all non-null built-in and custom components.
  string[] getNonNullComponentNames() const {
    import std.traits : FieldNameTuple, hasUDA;
    string[] names;
    enum fieldNames = FieldNameTuple!WidgetComponents;
    static foreach (i; 0 .. fieldNames.length) {
      static if (!hasUDA!(
            __traits(getMember, WidgetComponents, fieldNames[i]),
            SerIgnore)) {
        if (this.tupleof[i] !is null) {
          names ~= fieldNames[i];
        }
      }
    }
    foreach (ti, entry; custom) {
      if (entry.component !is null) {
        names ~= shortTypeName(entry.component);
      }
    }
    return names;
  }

  /// Clears all built-in and custom component references.
  void clear() {
    import std.traits : FieldNameTuple, hasUDA;
    enum fieldNames = FieldNameTuple!WidgetComponents;
    static foreach (i; 0 .. fieldNames.length) {
      static if (!hasUDA!(
            __traits(getMember, WidgetComponents, fieldNames[i]),
            SerIgnore)) {
        this.tupleof[i] = null;
      }
    }
    custom.clear();
  }

package(yguilib):
  /// Index into `tupleof` of the built-in field of type `C`.
  template builtinFieldIndex(C) {
    private static size_t index() {
      foreach (i, T; typeof(WidgetComponents.init.tupleof)) {
        if (is(T == C)) {
          return i;
        }
      }
      assert(false, "not a built-in component");
    }
    enum size_t builtinFieldIndex = index();
  }

private:
  struct CustomComponentEntry {
    WidgetComponent component;
    JSONValue function(const WidgetComponent) serializer;
  }

  @SerIgnore CustomComponentEntry[TypeInfo_Class] custom;
}

/// Specifies which aspect of a widget changed when calling `Widget.update`.
///
/// Semantics overview:
/// - `parentView`: Recomputes cached `parentView` for this widget and all
///   descendants. Use when `ViewComponent` is added/removed or a subtree is
///   attached.
/// - `content`: Marks `dirty = true` on this widget, and if `hasAutoSizing()`
///   is true, marks this widget and its ancestors `layoutDirty` and `dirty`.
///   Use when text caption, font, multiline, ellipsis, or image content
///   changed.
/// - `visuals`: Marks only `this.dirty = true` without triggering layout
///   recalculation. Use when color, alpha, corner radius, dash style, or
///   alignment within fixed bounds changed.
/// - `layout`: Marks this widget and its ancestors `layoutDirty = true` and
///   `dirty = true`. Use when `visible`, `rect`, `Size`, `FlexContainer`,
///   `Anchor`, `AttachId`, `AttachedTo`, padding, margin, or border width
///   changed.
/// - `all`: Recomputes `parentView` for the subtree, marks ancestors
///   `layoutDirty`, and marks this widget and all descendants `dirty` and
///   `layoutDirty`. Safe catch-all and full-tree invalidation (e.g. window
///   redraw or scaling change).
enum WidgetUpdateScope {
  /// Recomputes cached `parentView` for this widget and all descendants.
  /// Use when `ViewComponent` is added/removed or a subtree is attached.
  parentView,
  /// Intrinsic content changed (e.g. text caption, font, multiline, ellipsis,
  /// or image). Sets `dirty = true`, and if `hasAutoSizing()` is true, marks
  /// this widget and its ancestors `layoutDirty` and `dirty`.
  content,
  /// Visual-only properties changed (e.g. color, alpha, corner radius, dash
  /// style, or alignment within fixed bounds). Sets `dirty = true` on this
  /// widget and never triggers layout recalculation.
  visuals,
  /// Geometry, visibility, or layout components changed (e.g. `visible`,
  /// `rect`, `Size`, `FlexContainer`, `Anchor`, `AttachId`, `AttachedTo`,
  /// padding, margin, or border width). Marks this widget and its ancestors
  /// `layoutDirty = true` and `dirty = true`.
  layout,
  /// Full invalidation: recomputes `parentView` for the subtree, marks
  /// ancestors `layoutDirty`, and marks this widget and all descendants
  /// `dirty` and `layoutDirty`.
  all,
}

final class Widget {
  @disable this();

  /// Constructs a widget with unique ID.
  /// User code should create widgets via `UiSystem.makeWidget()` (or
  /// `WidgetBuilder.make(ui)`) rather than constructing `Widget` directly.
  this(uint uId) {
    this.uId = uId;
  }

  /// Adds `w` as a child of this widget.
  /// If `w` already has a parent, removes `w` from that parent first.
  void addChild(Widget w) {
    assert(!fReleased, "Cannot add child to a released widget");
    assert(w !is null, "Child widget must not be null");
    assert(!w.getReleased(), "Cannot add a released widget as child");
    assert(w !is this, "Widget cannot be a child of itself");
    assert(!isChildOf(w), "Cannot add an ancestor as a child");
    if (fReleased || w is null || w.fReleased || w is this || isChildOf(w)) {
      return;
    }

    if (w.fParent is this) {
      return;
    }
    if (w.fParent !is null) {
      w.fParent.removeChildInternal(w);
    }
    w.fParent = this;
    fChildren ~= w;
    w.updateParentViews();
    markLayoutDirty();
    w.markTreeDirty();
  }

  /// Removes `w` from this widget if it is a child.
  bool removeChild(Widget w) {
    if (w is null || w.fParent !is this) {
      return false;
    }
    removeChildInternal(w);
    w.fParentView = null;
    w.updateParentViews();
    w.markTreeDirty();
    return true;
  }

  /// Returns true if this widget is a descendant of `ancestor`.
  bool isChildOf(const Widget ancestor) const {
    if (ancestor is null || fParent is null) {
      return false;
    }
    if (fParent is ancestor) {
      return true;
    }
    return fParent.isChildOf(ancestor);
  }

  /// Invalidates cached state and marks the widget for redraw and/or layout
  /// according to `scope_`.
  void update(WidgetUpdateScope scope_) {
    if (fReleased) {
      return;
    }
    final switch (scope_) {
    case WidgetUpdateScope.parentView:
      updateParentViews();
      break;
    case WidgetUpdateScope.visuals:
      setDirty(true);
      break;
    case WidgetUpdateScope.content:
      setDirty(true);
      if (hasAutoSizing()) {
        markLayoutDirty();
      }
      break;
    case WidgetUpdateScope.layout:
      markLayoutDirty();
      break;
    case WidgetUpdateScope.all:
      updateParentViews();
      markLayoutDirty();
      markTreeDirty();
      break;
    }
  }

  /// Returns the widget's content area rectangle, accounting for border
  /// and padding components.
  RectF getContentArea() const {
    import std.algorithm.comparison : max;

    float borderWidth = 0.0f;
    if (components.border !is null &&
        components.border.style != Border.Style.none) {
      borderWidth = max(0.0f, components.border.width);
    }

    float padLeft = 0.0f;
    float padRight = 0.0f;
    float padTop = 0.0f;
    float padBottom = 0.0f;

    if (components.size !is null) {
      padLeft = components.size.padding.left;
      padRight = components.size.padding.right;
      padTop = components.size.padding.top;
      padBottom = components.size.padding.bottom;
    }

    const float startX = borderWidth + padLeft;
    const float startY = borderWidth + padTop;
    const float availW = max(
      0.0f,
      rect.width - (borderWidth * 2.0f + padLeft + padRight)
    );
    const float availH = max(
      0.0f,
      rect.height - (borderWidth * 2.0f + padTop + padBottom)
    );

    return RectF(startX, startY, availW, availH);
  }

  /// Dumps the widget (and optionally its children) as a human-readable
  /// pretty-formatted JSON string for debugging layout and widget state.
  string dumpTree(bool withChildren) const {
    import std.json : toJSON, JSONOptions;
    const JSONValue jv = dumpToJsonValue(withChildren);
    return toJSON(jv, true, JSONOptions.specialFloatLiterals);
  }

  /// Converts the widget to a JSONValue, including or excluding children.
  JSONValue dumpToJsonValue(bool withChildren) const {
    JSONValue[string] root;
    root["type"] = JSONValue("Widget");

    JSONValue[string] fields;
    fields["uId"] = toJsonValue(uId);
    fields["name"] = toJsonValue(name);
    fields["rect"] = toJsonValue(rect);
    fields["contentOffset"] = toJsonValue(contentOffset);
    fields["components"] = toJsonValue(components);
    fields["handleInput"] = toJsonValue(handleInput);
    fields["clipContents"] = toJsonValue(clipContents);
    fields["clipChildren"] = toJsonValue(clipChildren);
    fields["visible"] = toJsonValue(visible);
    fields["inputEnabled"] = toJsonValue(inputEnabled);
    fields["dirty"] = toJsonValue(getDirty());
    fields["layoutDirty"] = toJsonValue(getLayoutDirty());
    fields["released"] = toJsonValue(fReleased);

    if (fParent !is null) {
      fields["parentUId"] = JSONValue(fParent.uId);
    } else {
      fields["parentUId"] = JSONValue(null);
    }

    if (fParentView !is null) {
      fields["parentViewUId"] = JSONValue(fParentView.uId);
    } else {
      fields["parentViewUId"] = JSONValue(null);
    }

    if (withChildren) {
      JSONValue[] childrenArr;
      foreach (child; fChildren) {
        childrenArr ~= child.dumpToJsonValue(true);
      }
      fields["children"] = JSONValue(childrenArr);
    }

    root["fields"] = JSONValue(fields);
    return JSONValue(root);
  }

  /// Dumps essential widget info (and optionally its children) as a
  /// concise, human-readable JSON string.
  string dumpSimpleTree(bool withChildren) const {
    import std.array : Appender;
    Appender!string app;
    appendSimpleJson(app, 0, withChildren);
    return app.data;
  }

  /// Checks if this or child Widget has the name.
  /// Returns null if none.
  inout(Widget) findByName(string nameToSearch) inout {
    if (name == nameToSearch) {
      return this;
    }
    foreach (c; getChildren()) {
      auto w = c.findByName(nameToSearch);
      if (w !is null) {
        return w;
      }
    }
    return null;
  }

  /// Checks if this or child Widget has the given `uId`.
  /// Returns null if none.
  inout(Widget) findByUId(uint idToSearch) inout {
    if (uId == idToSearch) {
      return this;
    }
    foreach (c; getChildren()) {
      auto w = c.findByUId(idToSearch);
      if (w !is null) {
        return w;
      }
    }
    return null;
  }

  const uint uId;
  RectF rect;
  /// Moves the drawn contents (text, icon, custom drawing) without affecting
  /// layout, children or hit tests. Call `update(WidgetUpdateScope.visuals)`
  /// after changing on a live widget.
  PointF contentOffset = PointF(0, 0);
  /// it is not allowed to change available components after initialization
  WidgetComponents components;
  /// marks Widget if it accepts touch/mouse input (e.g. mouse clicks):
  /// when true the widget takes part in pointer hit-tests and blocks
  /// click/hover-through to widgets behind it; when false it is transparent
  /// to the pointer. Covers pointer input only.
  bool handleInput = false;
  bool clipContents = true;
  bool clipChildren = false;
  /// Visibility flag (default true). Call `update(WidgetUpdateScope.layout)`
  /// after changing on a live widget.
  bool visible = true;
  /** Own enabled flag (default true). A widget is enabled only if this flag is
   * set on it and on all its ancestors (`isEffectivelyEnabled`). A disabled
   * widget shows disabled visuals, cannot be focused, and no mouse view
   * events, drag, cursor capture or key activation are produced for it; with
   * `handleInput` it still blocks the pointer.
   * Call `update(WidgetUpdateScope.visuals)` after changing on a live widget.
   */
  bool inputEnabled = true;

  /// points to parent widget in hierarchy
  inout(Widget) getParent() inout nothrow @safe @nogc {
    return fParent;
  }

  /// list of child widgets
  inout(Widget[]) getChildren() inout {
    return fChildren;
  }

  /// points to nearest parent widget with View component
  inout(Widget) getParentView() inout {
    return fParentView;
  }

  /// Releases this widget, detaching it from its parent, clearing child and
  /// component references, and marking it as released.
  ///
  /// Note: A released widget can no longer be reused or added to a parent.
  /// This method is non-recursive and clears only this widget's own fields.
  /// In an application, the proper way to release a widget hierarchy is via
  /// `UiSystem.releaseWidget(w)`, which releases child widgets bottom-up and
  /// purges the widget from `UiSystem` caches, registries, views, controllers,
  /// and window references.
  void release() {
    if (fReleased) {
      return;
    }
    if (fParent !is null) {
      fParent.removeChild(this);
    }
    fReleased = true;
    foreach (c; fChildren) {
      c.fParent = null;
      c.fParentView = null;
    }
    fChildren = null;
    fParentView = null;
    components.clear();
  }

  /// Returns true if this widget has been released and is no longer valid.
  ///
  /// Note: The proper way to release a widget hierarchy in an application is
  /// via `UiSystem.releaseWidget(w)`.
  bool getReleased() const nothrow @safe {
    return fReleased;
  }

  /// Returns `components.size`, creating and attaching a new `Size` when null.
  Size ensureSize() {
    if (components.size is null) {
      components.size = new Size();
    }
    return components.size;
  }

  /// non-unique name to show in serialized form and to find in the tree.
  string name;

package(yguilib):
  /// Returns true if this widget has auto sizing on width or height.
  bool hasAutoSizing() const {
    if (components.size !is null) {
      return components.size.width.mode == SizingMode.auto_ ||
        components.size.height.mode == SizingMode.auto_;
    }
    return false;
  }

  bool isParentFlexContainer() const {
    if (fParent is null)
      return false;

    return fParent.components.flexContainer !is null;
  }

  bool isFlexContainer() const {
    return components.flexContainer !is null;
  }

  /// Returns true if this widget or any visible descendant needs redrawing.
  bool isTreeDirty() const {
    if (!visible || !subtreeDirty) {
      return false;
    }
    if (fDirty) {
      return true;
    }
    foreach (child; fChildren) {
      if (child.isTreeDirty()) {
        return true;
      }
    }
    return false;
  }

  /// Returns true if this widget or any visible descendant needs layout.
  bool isTreeLayoutDirty() const {
    if (!visible || !subtreeLayoutDirty) {
      return false;
    }
    if (fLayoutDirty) {
      return true;
    }
    foreach (child; fChildren) {
      if (child.isTreeLayoutDirty()) {
        return true;
      }
    }
    return false;
  }

  Widget findParentView() {
    if (fParent is null)
      return null;
    if (fParent.components.view !is null)
      return fParent;
    return fParent.findParentView();
  }

  bool getDirty() const nothrow @safe @nogc {
    return fDirty;
  }

  void setDirty(bool val) nothrow @safe @nogc {
    fDirty = val;
    if (val) {
      markSubtreeDirty();
    }
  }

  bool getLayoutDirty() const nothrow @safe @nogc {
    return fLayoutDirty;
  }

  void setLayoutDirty(bool val) nothrow @safe @nogc {
    fLayoutDirty = val;
    if (val) {
      markSubtreeLayoutDirty();
    }
  }

  bool subtreeDirty = true;
  bool subtreeLayoutDirty = true;

private:
  void removeChildInternal(Widget w) {
    import std.algorithm.mutation : remove;

    fChildren = fChildren.remove!(c => c is w);
    w.fParent = null;
    markLayoutDirty();
  }

  void markSubtreeDirty() nothrow @safe @nogc {
    for (Widget cur = this; cur !is null && !cur.subtreeDirty;
         cur = cur.fParent) {
      cur.subtreeDirty = true;
    }
  }

  void markSubtreeLayoutDirty() nothrow @safe @nogc {
    for (Widget cur = this; cur !is null && !cur.subtreeLayoutDirty;
         cur = cur.fParent) {
      cur.subtreeLayoutDirty = true;
    }
  }

  /// Recomputes cached parentView for this widget and all its descendants.
  void updateParentViews() {
    fParentView = findParentView();
    foreach (child; fChildren) {
      child.updateParentViews();
    }
  }

  /// Marks this widget and its ancestors as layout dirty.
  void markLayoutDirty() {
    fLayoutDirty = true;
    fDirty = true;
    subtreeLayoutDirty = true;
    subtreeDirty = true;
    if (fParent !is null &&
        (!fParent.fLayoutDirty || !fParent.subtreeLayoutDirty ||
         !fParent.subtreeDirty)) {
      fParent.markLayoutDirty();
    }
  }

  /// Marks this widget and all its descendants as dirty and layout-dirty.
  void markTreeDirty() {
    fDirty = true;
    fLayoutDirty = true;
    subtreeDirty = true;
    subtreeLayoutDirty = true;
    foreach (child; fChildren) {
      child.markTreeDirty();
    }
  }

  /// Appends concise, deterministically ordered JSON for this widget.
  void appendSimpleJson(
    ref Appender!string app,
    size_t indent,
    bool withChildren
  ) const {
    import std.array : replicate;
    import std.format : formattedWrite;
    import std.json : JSONOptions, toJSON;

    const string pad = " ".replicate(indent + 1);
    const jName = JSONValue(name);
    const rectVals = [
      toJsonValue(rect.x),
      toJsonValue(rect.y),
      toJsonValue(rect.width),
      toJsonValue(rect.height),
    ];

    app.formattedWrite(
      "{\"name\": %s,\n%s\"uId\": %s,\n%s\"rect\": %s,\n" ~
      "%s\"visible\": %s,\n%s\"handleInput\": %s,\n%s\"inputEnabled\": %s",
      toJSON(jName),
      pad, uId,
      pad, formatSimpleArray(rectVals),
      pad, visible,
      pad, handleInput,
      pad, inputEnabled
    );

    const compNames = components.getNonNullComponentNames();
    if (compNames.length > 0) {
      JSONValue[] compVals;
      foreach (c; compNames) {
        compVals ~= JSONValue(c);
      }
      app.formattedWrite(",\n%s\"components\": %s",
        pad, formatSimpleArray(compVals));
    }

    if (withChildren && fChildren.length > 0) {
      app.formattedWrite(",\n%s\"children\": [\n", pad);
      const string childPad = " ".replicate(indent + 3);
      foreach (i, child; fChildren) {
        app.formattedWrite("%s", childPad);
        child.appendSimpleJson(app, indent + 3, true);
        if (i + 1 < fChildren.length) {
          app.put(",\n");
        }
      }
      app.formattedWrite("\n%s]", pad);
    }
    app.put("}");
  }

  static string formatSimpleArray(const JSONValue[] items) {
    import std.array : join;
    import std.json : JSONOptions, toJSON;

    string[] parts;
    parts.reserve(items.length);
    foreach (item; items) {
      parts ~= toJSON(item, false, JSONOptions.specialFloatLiterals);
    }
    return "[" ~ parts.join(", ") ~ "]";
  }

  bool fDirty = true;
  bool fLayoutDirty = true;
  @SerIgnore Widget fParent;
  @SerIgnore Widget[] fChildren;
  @SerIgnore Widget fParentView;
  bool fReleased = false;
}

unittest {
  auto w = new Widget(1);
  w.rect = RectF(10, 20, 100, 80);
  assert(w.getContentArea() == RectF(0, 0, 100, 80));

  w.components.border = Border.rect(ColorF(1, 0, 0, 1), 2.0f);
  w.components.border.width = 5.0f;
  assert(w.getContentArea() == RectF(5, 5, 90, 70));

  w.components.border.style = Border.Style.none;
  assert(w.getContentArea() == RectF(0, 0, 100, 80));
  w.components.border.style = Border.Style.rect;

  w.components.size = new Size();
  w.components.size.padding = Insets(2, 4, 6, 8);
  assert(w.ensureSize() is w.components.size);

  auto wNoSize = new Widget(99);
  assert(wNoSize.components.size is null);
  Size ensured = wNoSize.ensureSize();
  assert(ensured !is null && wNoSize.components.size is ensured);
  assert(wNoSize.ensureSize() is ensured);
  assert(w.getContentArea() == RectF(13, 7, 78, 62));

  w.rect = RectF(0, 0, 10, 10);
  assert(w.getContentArea() == RectF(13, 7, 0, 0));
}

unittest {
  auto root = new Widget(1);
  root.rect = RectF(0, 0, 200, 200);
  auto child = new Widget(2);
  child.rect = RectF(0, 0, 100, 100);
  root.addChild(child);

  assert(root.getDirty() && root.getLayoutDirty());
  assert(child.getDirty() && child.getLayoutDirty());
  assert(root.isTreeDirty());
  assert(root.isTreeLayoutDirty());

  // Clear flags manually
  root.setDirty(false);
  root.setLayoutDirty(false);
  child.setDirty(false);
  child.setLayoutDirty(false);

  assert(!root.isTreeDirty());
  assert(!root.isTreeLayoutDirty());

  // Visuals-only update on child
  child.update(WidgetUpdateScope.visuals);
  assert(child.getDirty());
  assert(!child.getLayoutDirty());
  assert(!root.getDirty());
  assert(!root.getLayoutDirty());
  assert(root.isTreeDirty());
  assert(!root.isTreeLayoutDirty());

  // Content update on child without auto sizing: only visual dirty
  child.setDirty(false);
  child.update(WidgetUpdateScope.content);
  assert(child.getDirty());
  assert(!child.getLayoutDirty());
  assert(!root.getDirty());
  assert(!root.getLayoutDirty());

  // Content update on child with auto sizing: upgrades to layout dirty
  child.setDirty(false);
  auto sz = new Size;
  sz.width = Dimension(0, SizingMode.auto_);
  child.components.size = sz;
  assert(child.hasAutoSizing());

  child.update(WidgetUpdateScope.content);
  assert(child.getDirty());
  assert(child.getLayoutDirty());
  assert(root.getDirty());
  assert(root.getLayoutDirty());
  assert(root.isTreeLayoutDirty());

  // Visuals update on auto-sized child does NOT trigger layout dirty
  root.setDirty(false);
  root.setLayoutDirty(false);
  child.setDirty(false);
  child.setLayoutDirty(false);
  child.update(WidgetUpdateScope.visuals);
  assert(child.getDirty());
  assert(!child.getLayoutDirty());
  assert(!root.getLayoutDirty());

  // Layout update marks widget and ancestors layout dirty
  child.setDirty(false);
  child.components.size = null;
  child.update(WidgetUpdateScope.layout);
  assert(child.getDirty() && child.getLayoutDirty());
  assert(root.getDirty() && root.getLayoutDirty());

  // Test WidgetUpdateScope.all (default update())
  root.setDirty(false);
  root.setLayoutDirty(false);
  child.setDirty(false);
  child.setLayoutDirty(false);
  root.components.view = new ViewComponent;
  assert(child.getParentView() is null);
  root.update(WidgetUpdateScope.all);
  assert(root.getDirty() && root.getLayoutDirty());
  assert(child.getDirty() && child.getLayoutDirty());
  assert(child.getParentView() is root);

  root.setDirty(false);
  child.setDirty(true);
  assert(root.isTreeDirty());
  child.visible = false;
  assert(!root.isTreeDirty());
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.builder : WidgetBuilder;

  auto ui = new UiSystemImpl(null);
  auto root = WidgetBuilder.make(ui)
    .rect(RectF(0, 0, 800, 600))
    .flexRow()
    .gap(10.0f)
    .bg(ColorF(0.1f, 0.1f, 0.1f, 1.0f))
    .build();

  auto item = WidgetBuilder.make(ui)
    .parent(root)
    .rect(RectF(0, 0, 100, 50))
    .fixedSize(100.0f, 50.0f)
    .paddingVh(4.0f, 8.0f)
    .marginAll(2.0f)
    .roundBg(ColorF(0.2f, 0.4f, 0.8f, 1.0f))
    .bgRadius(6.0f)
    .border(ColorF(1.0f, 1.0f, 1.0f, 1.0f))
    .borderWidth(1.5f)
    .text("Button")
    .onMouseDown(ui.getEvents().register("btnClick"))
    .clipContents(true)
    .clipChildren(false)
    .build();

  assert(item.components.size !is null);
  assert(item.components.size.width.value == 100.0f);
  assert(item.components.size.padding.top == 4.0f);
  assert(item.components.size.padding.right == 8.0f);
  assert(item.components.background !is null);
  assert(item.components.border !is null);
  assert(item.components.textLabel !is null);
  assert(item.components.textLabel.caption == "Button");
  assert(item.inputEnabled);
  assert(item.handleInput);
  assert(item.components.mouseEvent !is null);
  assert(item.components.mouseEvent.mouseDown
    == ui.getEvents().find("btnClick"));
  assert(item.clipContents);
  assert(!item.clipChildren);

  // Test update scopes after property changes
  root.setDirty(false);
  root.setLayoutDirty(false);
  item.setDirty(false);
  item.setLayoutDirty(false);

  // Caption + content: fixed size and single line -> layout is NOT dirty
  item.components.textLabel.caption = "New Title";
  item.update(WidgetUpdateScope.content);
  assert(item.components.textLabel.caption == "New Title");
  assert(item.getDirty());
  assert(!item.getLayoutDirty());
  assert(!root.getLayoutDirty());

  // Background color + visuals: marks only visual dirty
  root.setDirty(false);
  item.setDirty(false);
  item.components.background.color = ColorF(0.5f, 0.5f, 0.5f, 1.0f);
  item.update(WidgetUpdateScope.visuals);
  assert(item.getDirty());
  assert(!item.getLayoutDirty());
  assert(!root.getLayoutDirty());

  // Visible + layout: marks item and ancestors layout-dirty
  item.setDirty(false);
  item.setLayoutDirty(false);
  root.setLayoutDirty(false);
  item.visible = false;
  item.update(WidgetUpdateScope.layout);
  assert(!item.visible);
  assert(item.getDirty() && item.getLayoutDirty());
  assert(root.getLayoutDirty());

  // InputEnabled + visuals: marks only visual dirty
  item.setDirty(false);
  item.setLayoutDirty(false);
  item.inputEnabled = false;
  item.update(WidgetUpdateScope.visuals);
  assert(!item.inputEnabled);
  assert(item.getDirty() && !item.getLayoutDirty());
}

// Verifies custom user-defined WidgetComponent storage in WidgetComponents.
unittest {
  final class NoteComponent : WidgetComponent {
    string text;
    this(string text) {
      this.text = text;
    }
  }

  final class BadgeComponent : WidgetComponent {
    int count;
    this(int count) {
      this.count = count;
    }
  }

  auto w = new Widget(1);
  w.rect = RectF(0, 0, 100, 100);

  // Initial state: empty
  assert(!w.components.has!NoteComponent());
  assert(w.components.get!NoteComponent() is null);
  assert(!w.components.has!BadgeComponent());
  assert(w.components.get!BadgeComponent() is null);

  // Set first component
  auto note = new NoteComponent("Info");
  w.components.set(note);
  assert(w.components.has!NoteComponent());
  assert(w.components.get!NoteComponent() is note);
  assert(w.components.get!NoteComponent().text == "Info");

  // Read via const reference
  const(Widget) cw = w;
  assert(cw.components.has!NoteComponent());
  assert(cw.components.get!NoteComponent() is note);
  assert(cw.components.get!NoteComponent().text == "Info");

  // Set second component without overwriting first
  auto badge = new BadgeComponent(5);
  w.components.set(badge);
  assert(w.components.has!NoteComponent());
  assert(w.components.get!NoteComponent() is note);
  assert(w.components.has!BadgeComponent());
  assert(w.components.get!BadgeComponent() is badge);
  assert(w.components.get!BadgeComponent().count == 5);

  // Replace existing component
  auto newNote = new NoteComponent("Updated");
  w.components.set(newNote);
  assert(w.components.get!NoteComponent() is newNote);
  assert(w.components.get!NoteComponent().text == "Updated");
  assert(w.components.get!BadgeComponent() is badge);

  // Remove component with null
  w.components.set!NoteComponent(null);
  assert(!w.components.has!NoteComponent());
  assert(w.components.get!NoteComponent() is null);
  assert(w.components.has!BadgeComponent());
  assert(w.components.get!BadgeComponent() is badge);
}

// Verifies WidgetComponents.find for built-in and custom components.
unittest {
  import yguilib.widgets.dialog_layer_comp : DialogLayerComponent;

  final class NoteComponent : WidgetComponent {
  }

  auto w = new Widget(1);
  assert(w.components.find!DialogLayerComponent() is null);
  assert(w.components.find!DefaultButton() is null);
  assert(w.components.find!NoteComponent() is null);

  auto dialogLayer = new DialogLayerComponent();
  auto defaultButton = new DefaultButton();
  auto note = new NoteComponent();
  w.components.dialogLayer = dialogLayer;
  w.components.defaultButton = defaultButton;
  w.components.set(note);
  assert(w.components.find!DialogLayerComponent() is dialogLayer);
  assert(w.components.find!DefaultButton() is defaultButton);
  assert(w.components.find!NoteComponent() is note);

  // Read via const reference
  const(Widget) cw = w;
  assert(cw.components.find!DialogLayerComponent() is dialogLayer);
  assert(cw.components.find!NoteComponent() is note);
}

// Verifies Widget.uId uniqueness and findByUId lookup.
unittest {
  auto root = new Widget(10);
  root.rect = RectF(0, 0, 200, 200);
  auto child1 = new Widget(20);
  child1.rect = RectF(0, 0, 50, 50);
  root.addChild(child1);
  auto child2 = new Widget(30);
  child2.rect = RectF(50, 0, 50, 50);
  root.addChild(child2);
  auto grandChild = new Widget(40);
  grandChild.rect = RectF(0, 0, 20, 20);
  child1.addChild(grandChild);

  assert(root.uId == 10);
  assert(child1.uId == 20);
  assert(child2.uId == 30);
  assert(grandChild.uId == 40);

  assert(root.findByUId(10) is root);
  assert(root.findByUId(20) is child1);
  assert(root.findByUId(30) is child2);
  assert(root.findByUId(40) is grandChild);
  assert(root.findByUId(999) is null);
  assert(child1.findByUId(30) is null);
}

// Verifies addChild, reparenting, removeChild, and single-parent ownership.
unittest {
  auto p1 = new Widget(1);
  auto p2 = new Widget(2);
  auto c = new Widget(3);

  assert(c.getParent() is null);
  assert(p1.getChildren().length == 0);
  assert(p2.getChildren().length == 0);

  // Add child to p1
  p1.addChild(c);
  assert(c.getParent() is p1);
  assert(p1.getChildren().length == 1);
  assert(p1.getChildren()[0] is c);
  assert(p2.getChildren().length == 0);

  // Re-adding to same parent is a no-op
  p1.addChild(c);
  assert(p1.getChildren().length == 1);
  assert(c.getParent() is p1);

  // Adding to p2 automatically removes from p1 (single parent ownership)
  p2.addChild(c);
  assert(c.getParent() is p2);
  assert(p1.getChildren().length == 0);
  assert(p2.getChildren().length == 1);
  assert(p2.getChildren()[0] is c);

  // removeChild detaches c
  assert(p2.removeChild(c));
  assert(c.getParent() is null);
  assert(p2.getChildren().length == 0);

  // removeChild when not a child returns false
  assert(!p2.removeChild(c));
}

// Verifies Widget.dumpTree serialization.
unittest {
  import std.json : parseJSON;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.builder : WidgetBuilder;

  final class TestExtraComponent : WidgetComponent {
    string info;
    int count;
    this(string info, int count) {
      this.info = info;
      this.count = count;
    }
  }

  auto ui = new UiSystemImpl(null);
  auto root = WidgetBuilder.make(ui)
    .name("RootPanel")
    .rect(RectF(0, 0, 800, 600))
    .flexColumn()
    .gap(5.0f)
    .bg(ColorF(0.1f, 0.2f, 0.3f, 1.0f))
    .build();

  auto child = WidgetBuilder.make(ui)
    .parent(root)
    .name("Button1")
    .rect(RectF(10, 10, 120, 40))
    .fixedSize(120.0f, 40.0f)
    .text("DumpButton")
    .border(ColorF(1.0f, 1.0f, 1.0f, 1.0f))
    .borderWidth(2.0f)
    .component(new TestExtraComponent("extraData", 7))
    .build();

  // Dump without children
  string rootOnlyJson = root.dumpTree(false);
  auto parsedRootOnly = parseJSON(rootOnlyJson);
  assert(parsedRootOnly["type"].str == "Widget");
  assert(parsedRootOnly["fields"]["uId"].integer == root.uId);
  assert(parsedRootOnly["fields"]["name"].str == "RootPanel");
  assert("children" !in parsedRootOnly["fields"]);
  auto rootComps = parsedRootOnly["fields"]["components"]["fields"];
  assert(rootComps["flexContainer"]["type"].str == "FlexContainer");

  // Dump with children
  string fullTreeJson = root.dumpTree(true);
  auto parsedFull = parseJSON(fullTreeJson);
  assert(parsedFull["type"].str == "Widget");
  assert(parsedFull["fields"]["uId"].integer == root.uId);
  assert("children" in parsedFull["fields"]);
  auto childrenArray = parsedFull["fields"]["children"].array;
  assert(childrenArray.length == 1);

  auto parsedChild = childrenArray[0];
  assert(parsedChild["type"].str == "Widget");
  assert(parsedChild["fields"]["uId"].integer == child.uId);
  assert(parsedChild["fields"]["name"].str == "Button1");
  assert(parsedChild["fields"]["parentUId"].integer == root.uId);
  auto childComps = parsedChild["fields"]["components"]["fields"];
  assert(childComps["textLabel"]["fields"]["caption"].str == "DumpButton");

  // Check custom component serialized in child
  auto customMap = childComps["custom"].object;
  assert(TestExtraComponent.classinfo.name in customMap);
  auto parsedExtra = customMap[TestExtraComponent.classinfo.name];
  assert(parsedExtra["fields"]["info"].str == "extraData");
  assert(parsedExtra["fields"]["count"].integer == 7);
  assert(parsedChild["fields"]["released"].boolean == false);
}

// Verifies Widget.dumpSimpleTree serialization.
unittest {
  import std.algorithm : canFind;
  import std.json : JSONType, parseJSON;
  import std.string : indexOf;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.builder : WidgetBuilder;

  final class SimpleTestExtraComponent : WidgetComponent {
    int value = 42;
  }

  auto ui = new UiSystemImpl(null);
  auto root = WidgetBuilder.make(ui)
    .name("SimpleRoot")
    .rect(RectF(0, 0, 640, 480))
    .flexRow()
    .gap(4.0f)
    .bg(ColorF(0.2f, 0.3f, 0.4f, 1.0f))
    .visible(false)
    .handleInput(true)
    .inputEnabled(true)
    .build();

  auto child = WidgetBuilder.make(ui)
    .parent(root)
    .name("SimpleChild")
    .rect(RectF(5, 5, 100, 30))
    .text("ClickMe")
    .component(new SimpleTestExtraComponent())
    .build();

  auto emptyChild = ui.makeWidget();
  emptyChild.name = "EmptyChild";
  root.addChild(emptyChild);

  // Dump without children
  string rootOnlyJson = root.dumpSimpleTree(false);
  auto rf = parseJSON(rootOnlyJson);
  assert("type" !in rf);
  assert("fields" !in rf);
  assert(rf["uId"].integer == root.uId);
  assert(rf["name"].str == "SimpleRoot");
  assert(rf["rect"].type == JSONType.array);
  assert(rf["rect"].array.length == 4);
  assert(rf["rect"].array[0].floating == 0.0);
  assert(rf["rect"].array[1].floating == 0.0);
  assert(rf["rect"].array[2].floating == 640.0);
  assert(rf["rect"].array[3].floating == 480.0);
  assert(rf["visible"].boolean == false);
  assert(rf["handleInput"].boolean == true);
  assert(rf["inputEnabled"].boolean == true);
  assert("children" !in rf);
  assert("clipContents" !in rf);
  assert("clipChildren" !in rf);
  assert("dirty" !in rf);
  assert("layoutDirty" !in rf);
  assert("released" !in rf);
  assert("parentUId" !in rf);
  assert("parentViewUId" !in rf);

  assert(rf["components"].type == JSONType.array);
  string[] rootCompNames;
  foreach (elem; rf["components"].array) {
    assert(elem.type == JSONType.string);
    rootCompNames ~= elem.str;
  }
  assert(rootCompNames.length == 2);
  assert(rootCompNames.canFind("flexContainer"));
  assert(rootCompNames.canFind("background"));

  // Dump with children
  string fullJson = root.dumpSimpleTree(true);
  assert(fullJson.indexOf("\"name\"") < fullJson.indexOf("\"children\""));
  const rectStart = fullJson.indexOf("\"rect\": [");
  assert(rectStart >= 0);
  const rectEnd = fullJson.indexOf("]", rectStart);
  assert(rectEnd > rectStart);
  assert(fullJson[rectStart .. rectEnd].indexOf("\n") < 0);

  auto parsedFull = parseJSON(fullJson);
  auto childrenArr = parsedFull["children"].array;
  assert(childrenArr.length == 2);

  auto cf = childrenArr[0];
  assert(cf["uId"].integer == child.uId);
  assert(cf["name"].str == "SimpleChild");
  assert(cf["visible"].boolean == true);
  assert(cf["handleInput"].boolean == false);
  assert(cf["inputEnabled"].boolean == true);
  assert("parentUId" !in cf);
  assert("children" !in cf);

  string[] childCompNames;
  foreach (elem; cf["components"].array) {
    assert(elem.type == JSONType.string);
    childCompNames ~= elem.str;
  }
  assert(childCompNames.length == 2);
  assert(childCompNames.canFind("textLabel"));
  assert(childCompNames.canFind("SimpleTestExtraComponent"));

  // Empty widget omits components and children
  auto ef = childrenArr[1];
  assert(ef["name"].str == "EmptyChild");
  assert("components" !in ef);
  assert("children" !in ef);
}

// Verifies Widget.release and released property.
unittest {
  import core.exception : AssertError;

  auto parent = new Widget(1);
  auto child1 = new Widget(2);
  auto child2 = new Widget(3);
  parent.addChild(child1);
  parent.addChild(child2);

  assert(!parent.getReleased());
  assert(!child1.getReleased());
  assert(!child2.getReleased());
  assert(parent.getChildren().length == 2);
  assert(child1.getParent() is parent);

  child1.components.background = Background.rect(ColorF(1, 0, 0, 1));
  assert(child1.components.background !is null);

  // release child1 (clears child1's own fields, detaches from parent)
  child1.release();
  assert(child1.getReleased());
  assert(child1.getParent() is null);
  assert(child1.getChildren().length == 0);
  assert(child1.components.background is null);
  assert(parent.getChildren().length == 1);
  assert(parent.getChildren()[0] is child2);

  // Calling release again is safe no-op
  child1.release();
  assert(child1.getReleased());

  // Update calls on released widget are no-ops
  child1.setDirty(false);
  child1.setLayoutDirty(false);
  child1.update(WidgetUpdateScope.visuals);
  child1.update(WidgetUpdateScope.content);
  child1.update(WidgetUpdateScope.layout);
  child1.update(WidgetUpdateScope.all);
  assert(!child1.getDirty() && !child1.getLayoutDirty());

  // addChild with released widget fails assert
  bool caughtAssert1 = false;
  try {
    parent.addChild(child1);
  } catch (AssertError) {
    caughtAssert1 = true;
  }
  assert(caughtAssert1);

  // addChild on released parent fails assert
  parent.release();
  assert(parent.getReleased());
  auto child3 = new Widget(4);
  bool caughtAssert2 = false;
  try {
    parent.addChild(child3);
  } catch (AssertError) {
    caughtAssert2 = true;
  }
  assert(caughtAssert2);
}

/// Returns true if `w` and all of its ancestors have `inputEnabled == true`,
/// i.e. `w` may react to input and shows its normal (not disabled) look.
/// `w` is allowed to be null (returns false).
bool isEffectivelyEnabled(const Widget w) nothrow @safe @nogc {
  if (w is null || !w.inputEnabled) {
    return false;
  }
  return w.getParent() is null || isEffectivelyEnabled(w.getParent());
}

unittest {
  assert(!isEffectivelyEnabled(null));

  auto root = new Widget(1);
  auto mid = new Widget(2);
  auto leaf = new Widget(3);
  root.addChild(mid);
  mid.addChild(leaf);
  assert(isEffectivelyEnabled(leaf));

  leaf.inputEnabled = false;
  assert(!isEffectivelyEnabled(leaf));
  assert(isEffectivelyEnabled(mid));

  // Any disabled ancestor disables the subtree; own flags are untouched.
  leaf.inputEnabled = true;
  root.inputEnabled = false;
  assert(!isEffectivelyEnabled(mid));
  assert(!isEffectivelyEnabled(leaf));
  assert(leaf.inputEnabled);
}

/// Returns true if `w` and all of its ancestors have `visible == true`.
/// `w` is allowed to be null (returns false).
bool isEffectivelyVisible(const Widget w) nothrow @safe @nogc {
  if (w is null || !w.visible) {
    return false;
  }
  return w.getParent() is null || isEffectivelyVisible(w.getParent());
}

unittest {
  assert(!isEffectivelyVisible(null));

  auto root = new Widget(1);
  auto mid = new Widget(2);
  auto leaf = new Widget(3);
  root.addChild(mid);
  mid.addChild(leaf);

  assert(isEffectivelyVisible(root));
  assert(isEffectivelyVisible(mid));
  assert(isEffectivelyVisible(leaf));

  leaf.visible = false;
  assert(!isEffectivelyVisible(leaf));
  assert(isEffectivelyVisible(mid));

  leaf.visible = true;
  root.visible = false;
  assert(!isEffectivelyVisible(root));
  assert(!isEffectivelyVisible(mid));
  assert(!isEffectivelyVisible(leaf));
}

// Verifies debugDraw clearing, child detachment on release, cycle guard,
// and const/inout findByName.
unittest {
  import core.exception : AssertError;

  auto root = new Widget(1);
  root.name = "root";
  auto child = new Widget(2);
  child.name = "child";
  auto grandChild = new Widget(3);
  grandChild.name = "grand";
  root.addChild(child);
  child.addChild(grandChild);

  // inout findByName works on const Widget
  const(Widget) cRoot = root;
  assert(cRoot.findByName("grand") is grandChild);
  assert(cRoot.findByName("missing") is null);

  // addChild cycle guard throws AssertError in debug
  bool caughtSelf = false;
  try {
    root.addChild(root);
  } catch (AssertError) {
    caughtSelf = true;
  }
  assert(caughtSelf);

  bool caughtCycle = false;
  try {
    grandChild.addChild(root);
  } catch (AssertError) {
    caughtCycle = true;
  }
  assert(caughtCycle);

  // debugDraw is cleared by WidgetComponents.clear()
  root.components.debugDraw = new DebugDrawComponent();
  assert(root.components.debugDraw !is null);
  root.components.clear();
  assert(root.components.debugDraw is null);

  // release() detaches children so fParent/fParentView are not dangling
  root.release();
  assert(root.getReleased());
  assert(root.getChildren().length == 0);
  assert(child.getParent() is null);
  assert(child.getParentView() is null);
}
